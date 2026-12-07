//! The outside world: carries out the `Effect`s of `update` (processes, threads, files, clipboard, window) and turns
//! everything that comes back from background work into `Msg`s. Holds the handles the model must not hold: the
//! running script and the channels of the workers.

use std::fs;
use std::path::{Path, PathBuf};
use std::process::Child;
use std::sync::mpsc::{channel, Receiver, Sender, TryRecvError};
use std::time::Duration;

use eframe::egui;

use crate::assets;
use crate::i18n::{self, trf};
use crate::msg::{Effect, Msg};
use crate::runner;
use crate::update;
use crate::setup;

/// Where the test case file picked in "Advanced" is remembered.
fn tc_file_setting() -> PathBuf {
    setup::data_dir().join("tc_file")
}

/// The test case file picked on an earlier start ("" = the default one).
pub fn saved_tc_file() -> String {
    fs::read_to_string(tc_file_setting()).map(|t| t.trim().to_owned()).unwrap_or_default()
}

pub fn home_dir() -> PathBuf {
    std::env::var_os("HOME").or_else(|| std::env::var_os("USERPROFILE")).map(PathBuf::from).unwrap_or_else(|| ".".into())
}

/// The running auto-test.sh.
struct Job {
    child: Child,
    stop_file: PathBuf,
    pause_file: PathBuf,
    lines: Option<Receiver<runner::Msg>>,
    exit: Option<Option<i32>>,
}

pub struct Services {
    ctx: egui::Context,
    /// results of the background workers
    tx: Sender<Msg>,
    rx: Receiver<Msg>,
    job: Option<Job>,
}

impl Services {
    pub fn new(ctx: &egui::Context) -> Self {
        let (tx, rx) = channel();
        Services { ctx: ctx.clone(), tx, rx, job: None }
    }

    /// Run `f` on a thread; its message wakes the UI.
    fn background(&self, f: impl FnOnce() -> Msg + Send + 'static) {
        let (tx, ctx) = (self.tx.clone(), self.ctx.clone());
        std::thread::spawn(move || {
            let _ = tx.send(f());
            ctx.request_repaint();
        });
    }

    /// Carry out one effect; what it gives back at once is returned as messages.
    pub fn run(&mut self, effect: Effect) -> Vec<Msg> {
        match effect {
            Effect::ListDevices => self.background(|| Msg::DevicesListed(runner::adb_devices())),
            Effect::ReadProduct(serial) => self.background(move || {
                let product = runner::adb_product(&serial);
                Msg::ProductRead { serial, product }
            }),
            Effect::LoadTcList(path) => return vec![Msg::TcListLoaded(assets::read_tc_list(&path))],
            Effect::SaveTcFile(picked) => {
                let _ = if picked.is_empty() {
                    fs::remove_file(tc_file_setting())
                } else {
                    fs::create_dir_all(setup::data_dir()).and_then(|_| fs::write(tc_file_setting(), &picked))
                };
            }
            Effect::SaveLanguage(lang) => i18n::save(lang),
            Effect::RunScript { bash, script, args, cwd, stop_file } => {
                if let Err(e) = fs::create_dir_all(&cwd) {
                    return vec![Msg::ScriptFailed(trf!("services.error_could_not_create_result", cwd = cwd.display(), e = e))];
                }
                let pause_file = update::pause_file(&stop_file);
                remove(&stop_file);
                remove(&pause_file);
                match runner::spawn(&bash, &script, &args, &cwd, &self.ctx) {
                    Ok((child, lines)) => self.job = Some(Job { child, stop_file, pause_file, lines: Some(lines), exit: None }),
                    Err(e) => return vec![Msg::ScriptFailed(trf!("services.error_could_not_run_bash", bash = bash.display(), e = e))],
                }
            }
            Effect::PauseScript(on) => {
                if let Some(job) = &self.job {
                    if on {
                        let _ = fs::write(&job.pause_file, b"pause");
                    } else {
                        remove(&job.pause_file);
                    }
                }
            }
            Effect::ForceStop { bash, script, args, cwd } => {
                if let Some(mut job) = self.job.take() {
                    // the stop file stays until the restore has ended: the killed run's screen recording loop ends on it
                    let _ = fs::write(&job.stop_file, b"stop");
                    remove(&job.pause_file);
                    let _ = job.child.kill();
                    let _ = job.child.wait();
                    match runner::spawn(&bash, &script, &args, &cwd, &self.ctx) {
                        Ok((child, lines)) => self.job = Some(Job { child, lines: Some(lines), exit: None, ..job }),
                        Err(e) => {
                            remove(&job.stop_file);
                            return vec![
                                Msg::ScriptFailed(trf!("services.error_could_not_run_bash", bash = bash.display(), e = e)),
                            ];
                        }
                    }
                }
            }
            Effect::DetectSetup => self.background(|| Msg::SetupDetected(setup::detect())),
            Effect::Install(tools) => {
                let (tx, ctx) = (self.tx.clone(), self.ctx.clone());
                std::thread::spawn(move || {
                    // forward the installer's messages and wake the UI for each of them
                    let (inner_tx, inner_rx) = channel();
                    let worker = std::thread::spawn(move || setup::install(tools, inner_tx));
                    for msg in inner_rx {
                        let _ = tx.send(match msg {
                            setup::SetupMsg::Log(l) => Msg::SetupLog(l),
                            setup::SetupMsg::Installed(r) => Msg::SetupInstalled(r),
                        });
                        ctx.request_repaint();
                    }
                    let _ = worker.join();
                    let _ = tx.send(Msg::SetupGone);
                    ctx.request_repaint();
                });
            }
            Effect::CopyText(text) => self.ctx.copy_text(text),
            Effect::Open(path) => {
                let _ = open::that(&path);
            }
            Effect::CloseWindow => self.ctx.send_viewport_cmd(egui::ViewportCommand::Close),
        }
        Vec::new()
    }

    /// Everything that arrived since the last frame: worker results, then the script's lines and its end.
    pub fn poll(&mut self) -> Vec<Msg> {
        let mut out: Vec<Msg> = self.rx.try_iter().collect();
        let Some(job) = &mut self.job else { return out };
        // lines first: they keep arriving for a moment after the process has exited
        if let Some(lines) = &job.lines {
            loop {
                match lines.try_recv() {
                    Ok(runner::Msg::Line(l)) => out.push(Msg::ScriptLine(l)),
                    Err(TryRecvError::Empty) => break,
                    Err(TryRecvError::Disconnected) => {
                        job.lines = None;
                        break;
                    }
                }
            }
        }
        if job.exit.is_none() {
            if let Ok(Some(st)) = job.child.try_wait() {
                job.exit = Some(st.code());
            }
        }
        if let (Some(code), None) = (job.exit, &job.lines) {
            remove(&job.stop_file);
            remove(&job.pause_file);
            self.job = None;
            out.push(Msg::ScriptFinished(code));
        }
        out
    }

    /// The window is closing during a run: ask the script to stop and give the vehicle state back (up to 20 s).
    pub fn shutdown(&mut self) {
        if let Some(job) = &mut self.job {
            let _ = fs::write(&job.stop_file, b"stop");
            for _ in 0..100 {
                if matches!(job.child.try_wait(), Ok(Some(_))) {
                    break;
                }
                std::thread::sleep(Duration::from_millis(200));
            }
            let _ = job.child.kill();
            remove(&job.stop_file);
            remove(&job.pause_file);
        }
    }
}

fn remove(p: &Path) {
    let _ = fs::remove_file(p);
}
