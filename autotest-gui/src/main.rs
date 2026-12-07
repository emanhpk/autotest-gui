//! HomeScreen AutoTest - GUI for auto-test.sh (Linux, macOS, Windows).
//! The test logic stays in auto-test.sh; this app picks the device and test cases, runs the script through bash,
//! shows its log live, the result of every test case, and opens the report.

#![cfg_attr(windows, windows_subsystem = "windows")]

mod assets;
mod i18n;
mod instance;
mod runner;
mod setup;

use std::fs;
use std::path::{Path, PathBuf};
use std::process::Child;
use std::sync::mpsc::{channel, Receiver, TryRecvError};
use std::time::Duration;

use eframe::egui::{self, Color32, RichText};

use assets::Assets;
use i18n::{tr, trf, Lang};
use runner::{Device, Event, Msg};

fn main() -> eframe::Result {
    // one app at a time: a second start focuses the running window and exits
    // (the AUTOTEST_SCREENSHOT self-check runs alongside a normal window)
    let mut single = None;
    if std::env::var_os("AUTOTEST_SCREENSHOT").is_none() {
        match instance::acquire() {
            Some(i) => single = Some(i),
            None => return Ok(()),
        }
    }
    // the desktop's launch token: used by our own window once it shows (ends the launcher's busy cursor),
    // and not passed on to bash / adb
    let startup_token = instance::take_startup_token();
    // the language picked on an earlier start (None: ask before the main screen)
    let language = i18n::load();
    if let Some(lang) = language {
        i18n::set(lang);
    }
    let options = eframe::NativeOptions {
        viewport: egui::ViewportBuilder::default()
            .with_title("HomeScreen AutoTest")
            // = autotest-gui.desktop: the dock groups the window with its launcher and the launch token applies
            .with_app_id("autotest-gui")
            .with_inner_size([1440.0, 900.0])
            .with_min_inner_size([1100.0, 680.0]),
        ..Default::default()
    };
    eframe::run_native(
        "HomeScreen AutoTest",
        options,
        Box::new(|cc| {
            let mut app = App::new(cc, language.is_none());
            app.wake = single.as_mut().map(|s| s.listen(&cc.egui_ctx, startup_token));
            Ok(Box::new(app))
        }),
    )
}

// ---------------------------------------------------------------- model

#[derive(Clone, Copy, PartialEq, Debug)]
enum Status {
    Idle,
    Pending,
    Running,
    Pass,
    Fail,
    Blocked,
    NotApplicable,
    Stopped,
}

impl Status {
    fn from_script(s: &str) -> Self {
        match s {
            "PASS" => Status::Pass,
            "FAIL" => Status::Fail,
            "BLOCKED" => Status::Blocked,
            _ => Status::NotApplicable,
        }
    }
    fn label(self) -> &'static str {
        match self {
            Status::Idle => "",
            Status::Pending => tr("chờ", "waiting"),
            Status::Running => tr("đang chạy", "running"),
            Status::Pass => "PASS",
            Status::Fail => "FAIL",
            Status::Blocked => "BLOCKED",
            Status::NotApplicable => "N/A",
            Status::Stopped => tr("đã dừng", "stopped"),
        }
    }
    fn color(self) -> Color32 {
        match self {
            Status::Pass => Color32::from_rgb(60, 180, 90),
            Status::Fail => Color32::from_rgb(230, 70, 60),
            Status::Blocked => Color32::from_rgb(230, 150, 40),
            Status::Running => Color32::from_rgb(80, 160, 255),
            Status::NotApplicable | Status::Stopped | Status::Pending => Color32::GRAY,
            Status::Idle => Color32::LIGHT_GRAY,
        }
    }
}

struct Tc {
    id: String,
    family: &'static str,
    selected: bool,
    status: Status,
    /// status of each step run so far (the TC's result is derived from them)
    steps: Vec<Status>,
}

impl Tc {
    /// Overall status from the steps, same rule as auto-test.sh (FAIL > BLOCKED > N/A > PASS).
    fn status_from_steps(&self) -> Status {
        let has = |s| self.steps.contains(&s);
        if has(Status::Fail) {
            Status::Fail
        } else if has(Status::Blocked) {
            Status::Blocked
        } else if has(Status::NotApplicable) || self.steps.is_empty() {
            Status::NotApplicable
        } else {
            Status::Pass
        }
    }
}

#[derive(Clone, Copy, PartialEq)]
enum RootMode {
    Auto,
    Always,
    Never,
}

/// One run of auto-test.sh.
struct Job {
    child: Child,
    stop_file: PathBuf,
    cwd: PathBuf,
    check_only: bool,
    stopping: bool,
    exit: Option<Option<i32>>,
    current: Option<usize>,
}

struct App {
    /// first start: the language is asked before anything else is shown
    lang_pending: bool,
    /// a second start of the app asked this window to come to the front
    wake: Option<instance::Wake>,
    /// frames drawn, for the AUTOTEST_SCREENSHOT self-check
    frames: u32,
    screenshot_requested: bool,
    assets: Result<Assets, String>,
    bash: Option<PathBuf>,
    tcs: Vec<Tc>,
    // device
    devices: Vec<Device>,
    device_error: Option<String>,
    serial: String,
    product: Option<String>,
    devices_rx: Option<Receiver<Result<Vec<Device>, String>>>,
    product_rx: Option<Receiver<(String, Option<String>)>>,
    selection_touched: bool,
    // options
    video: &'static str,
    root_mode: RootMode,
    out_dir: String,
    /// "Nâng cao": app overrides, one per row of APPS (empty = found on the device)
    app_values: Vec<String>,
    guide_apk: String,
    map3p_apk: String,
    /// "Nâng cao": test case file passed with --tc-file (empty = the built-in / next-to-the-app auto-test.yaml).
    /// Always editable, saved between starts.
    tc_file: String,
    tc_file_error: Option<String>,
    // run
    job: Option<Job>,
    lines_rx: Option<Receiver<Msg>>,
    log: Vec<(String, Color32)>,
    auto_scroll: bool,
    only_problems: bool,
    result_dir: Option<PathBuf>,
    result: Option<(String, Color32)>,
    // computer setup (missing tools, installed by the app)
    reqs: Vec<setup::Req>,
    setup_rx: Option<Receiver<setup::SetupMsg>>,
    setup_open: bool,
    setup_busy: bool,
    setup_done: bool,
    setup_selected: Vec<setup::Tool>,
    setup_log: Vec<String>,
}

/// Where the test case file picked in "Nâng cao" is remembered.
fn tc_file_setting() -> PathBuf {
    setup::data_dir().join("tc_file")
}

fn home_dir() -> PathBuf {
    std::env::var_os("HOME").or_else(|| std::env::var_os("USERPROFILE")).map(PathBuf::from).unwrap_or_else(|| ".".into())
}

impl App {
    fn new(cc: &eframe::CreationContext<'_>, lang_pending: bool) -> Self {
        add_fallback_fonts(&cc.egui_ctx);
        set_text_sizes(&cc.egui_ctx);
        setup::extend_path(); // tools installed by the app (adb, Python on Windows...) are found by everything it starts
        let assets = assets::prepare();
        let mut tcs = Vec::new();
        if let Ok(a) = &assets {
            for (family, ids) in [("W", &a.tcs_w), ("SL", &a.tcs_sl)] {
                tcs.extend(ids.iter().map(|id| Tc { id: id.clone(), family, selected: false, status: Status::Idle, steps: Vec::new() }));
            }
        }
        let mut app = Self {
            lang_pending,
            frames: 0,
            screenshot_requested: false,
            assets,
            bash: runner::find_bash(),
            tcs,
            devices: Vec::new(),
            device_error: None,
            serial: String::new(),
            product: None,
            devices_rx: None,
            product_rx: None,
            selection_touched: false,
            video: "fail",
            root_mode: RootMode::Auto,
            out_dir: home_dir().join("AutoTest-results").to_string_lossy().into_owned(),
            app_values: vec![String::new(); APPS.len()],
            guide_apk: String::new(),
            map3p_apk: String::new(),
            tc_file: fs::read_to_string(tc_file_setting()).map(|t| t.trim().to_owned()).unwrap_or_default(),
            tc_file_error: None,
            job: None,
            lines_rx: None,
            log: Vec::new(),
            auto_scroll: true,
            only_problems: false,
            result_dir: None,
            result: None,
            reqs: Vec::new(),
            setup_rx: None,
            setup_open: false,
            wake: None,
            setup_busy: false,
            setup_done: false,
            setup_selected: Vec::new(),
            setup_log: Vec::new(),
        };
        // test case file picked on an earlier start
        if !app.tc_file.is_empty() {
            app.apply_tc_file();
        }
        // the computer check writes its texts in the UI language: on the first start it waits for the choice
        if !lang_pending {
            app.detect_setup(&cc.egui_ctx);
        }
        app.refresh_devices(&cc.egui_ctx);
        app
    }

    /// Switch the UI language and remember it; texts made by background work (computer check, adb errors) are made
    /// again in the new language.
    fn set_language(&mut self, lang: Lang, ctx: &egui::Context) {
        i18n::set(lang);
        i18n::save(lang);
        self.lang_pending = false;
        if !self.setup_busy {
            self.detect_setup(ctx);
        }
        if !self.running() && self.devices_rx.is_none() {
            self.refresh_devices(ctx);
        }
    }

    fn running(&self) -> bool {
        self.job.is_some()
    }

    // ------------------------------------------------------------ devices

    fn refresh_devices(&mut self, ctx: &egui::Context) {
        let (tx, rx) = channel();
        let ctx = ctx.clone();
        std::thread::spawn(move || {
            let _ = tx.send(runner::adb_devices());
            ctx.request_repaint();
        });
        self.devices_rx = Some(rx);
    }

    fn select_device(&mut self, serial: String, ctx: &egui::Context) {
        self.serial = serial.clone();
        self.product = None;
        let (tx, rx) = channel();
        let ctx = ctx.clone();
        std::thread::spawn(move || {
            let product = runner::adb_product(&serial);
            let _ = tx.send((serial, product));
            ctx.request_repaint();
        });
        self.product_rx = Some(rx);
    }

    fn poll_devices(&mut self, ctx: &egui::Context) {
        if let Some(rx) = &self.devices_rx {
            if let Ok(res) = rx.try_recv() {
                self.devices_rx = None;
                match res {
                    Ok(list) => {
                        self.device_error = None;
                        self.devices = list;
                        let still_there = self.devices.iter().any(|d| d.serial == self.serial);
                        if !still_there {
                            self.serial.clear();
                            self.product = None;
                            // a single usable device is picked by itself
                            let usable: Vec<_> = self.devices.iter().filter(|d| d.state == "device").collect();
                            if usable.len() == 1 {
                                let s = usable[0].serial.clone();
                                self.select_device(s, ctx);
                            }
                        }
                    }
                    Err(e) => {
                        self.devices.clear();
                        self.device_error = Some(e);
                    }
                }
            }
        }
        if let Some(rx) = &self.product_rx {
            if let Ok((serial, product)) = rx.try_recv() {
                self.product_rx = None;
                if serial == self.serial {
                    self.product = product;
                    // only the device's own test family is shown: drop the other family from the selection, and select
                    // the whole family until the user picks test cases by hand
                    if let Some(fam) = self.device_family() {
                        if !self.running() {
                            let auto = !self.selection_touched;
                            for tc in &mut self.tcs {
                                if tc.family != fam {
                                    tc.selected = false;
                                } else if auto {
                                    tc.selected = true;
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    /// The test case file the script gets: the one picked in "Nâng cao", else the default one.
    fn tc_file_path(&self) -> Option<PathBuf> {
        let picked = self.tc_file.trim();
        if picked.is_empty() { self.assets.as_ref().ok().map(|a| a.tc_file.clone()) } else { Some(PathBuf::from(picked)) }
    }

    /// Reload the test case list from the current test case file (keeps the selection of the TCs still there) and
    /// remember the choice.
    fn apply_tc_file(&mut self) {
        let picked = self.tc_file.trim().to_owned();
        let _ = if picked.is_empty() {
            fs::remove_file(tc_file_setting())
        } else {
            fs::create_dir_all(setup::data_dir()).and_then(|_| fs::write(tc_file_setting(), &picked))
        };
        let lists = match (picked.is_empty(), &self.assets) {
            (true, Ok(a)) => Ok((a.tcs_w.clone(), a.tcs_sl.clone())),
            (true, Err(e)) => Err(e.clone()),
            (false, _) => assets::read_tc_list(Path::new(&picked)),
        };
        match lists {
            Ok((w, sl)) => {
                self.tc_file_error = None;
                let fam = self.device_family();
                let auto = !self.selection_touched;
                let old = std::mem::take(&mut self.tcs);
                for (family, ids) in [("W", w), ("SL", sl)] {
                    for id in ids {
                        let selected = old.iter().find(|t| t.id == id).map_or(auto && fam == Some(family), |t| t.selected);
                        self.tcs.push(Tc { id, family, selected, status: Status::Idle, steps: Vec::new() });
                    }
                }
            }
            Err(e) => self.tc_file_error = Some(e),
        }
    }

    /// Test family ("W" / "SL") of the selected device; None when unknown (no device yet, or not a Connect W/S/L).
    fn device_family(&self) -> Option<&'static str> {
        self.product.as_deref().and_then(runner::family_of)
    }

    /// Test cases listed (and run): the device's family, or every family while it is unknown.
    fn tc_shown(&self, tc: &Tc) -> bool {
        self.device_family().is_none_or(|f| f == tc.family)
    }

    // ------------------------------------------------------------ running

    fn start(&mut self, ctx: &egui::Context, check_only: bool) {
        let (Some(bash), Ok(assets)) = (self.bash.clone(), &self.assets) else { return };
        let script = assets.script.clone();
        let Some(tc_file) = self.tc_file_path() else { return };
        let cwd = PathBuf::from(self.out_dir.trim());
        if let Err(e) = fs::create_dir_all(&cwd) {
            self.push_line(trf!("[LỖI] Không tạo được thư mục kết quả {}: {e}", "[ERROR] Could not create the result folder {}: {e}", cwd.display()));
            return;
        }
        let stop_file = std::env::temp_dir().join(format!("autotest-gui-stop-{}", std::process::id()));
        let _ = fs::remove_file(&stop_file);

        let mut args: Vec<String> = Vec::new();
        if check_only {
            args.push("--check".into());
        } else {
            args.extend(self.tcs.iter().filter(|t| t.selected && self.tc_shown(t)).map(|t| t.id.clone()));
        }
        if !self.serial.is_empty() {
            args.extend(["-s".into(), self.serial.clone()]);
        }
        args.extend(["--video".into(), self.video.into()]);
        match self.root_mode {
            RootMode::Auto => {}
            RootMode::Always => args.push("--adb-root".into()),
            RootMode::Never => args.push("--no-adb-root".into()),
        }
        // "Nâng cao" is locked for now: the script uses its defaults / what it finds on the device
        for (app, value) in APPS.iter().zip(&self.app_values).filter(|_| ADVANCED_EDITABLE) {
            if !value.trim().is_empty() {
                args.extend([app.flag.to_owned(), value.trim().to_owned()]);
            }
        }
        for (flag, apk) in [("--apk", &self.guide_apk), ("--map3p-apk", &self.map3p_apk)].into_iter().filter(|_| ADVANCED_EDITABLE) {
            if !apk.trim().is_empty() {
                args.extend([flag.to_owned(), runner::bash_path(Path::new(apk.trim()))]);
            }
        }
        args.extend(["--tc-file".into(), runner::bash_path(&tc_file)]);
        args.extend(["--stop-file".into(), runner::bash_path(&stop_file)]);

        self.log.clear();
        self.result = None;
        self.result_dir = None;
        for tc in &mut self.tcs {
            tc.steps.clear();
            tc.status = if !check_only && tc.selected { Status::Pending } else { Status::Idle };
        }
        self.push_line(format!(
            "$ {} {} {}",
            bash.display(),
            script.display(),
            args.iter().map(|a| if a.contains(' ') { format!("'{a}'") } else { a.clone() }).collect::<Vec<_>>().join(" ")
        ));
        match runner::spawn(&bash, &script, &args, &cwd, ctx) {
            Ok((child, rx)) => {
                self.lines_rx = Some(rx);
                self.job = Some(Job { child, stop_file, cwd, check_only, stopping: false, exit: None, current: None });
            }
            Err(e) => self.push_line(trf!("[LỖI] Không chạy được bash ({}): {e}", "[ERROR] Could not run bash ({}): {e}", bash.display())),
        }
    }

    fn stop(&mut self) {
        if let Some(job) = &mut self.job {
            if fs::write(&job.stop_file, b"stop").is_ok() {
                job.stopping = true;
                self.push_line(tr("[GUI] Đang dừng: script trả lại trạng thái xe sau bước hiện tại...", "[GUI] Stopping: the script restores the vehicle state after the current step...").into());
            }
        }
    }

    fn force_stop(&mut self) {
        if let Some(job) = &mut self.job {
            let _ = job.child.kill();
            self.push_line(tr("[GUI] Đã buộc dừng tiến trình (trạng thái xe có thể chưa được trả lại)", "[GUI] Process killed (the vehicle state may not have been restored)").into());
        }
    }

    fn push_line(&mut self, line: String) {
        let color = line_color(&line);
        self.log.push((line, color));
        if self.log.len() > 50_000 {
            self.log.drain(..10_000);
        }
    }

    fn poll_job(&mut self) {
        // lines first: they keep arriving for a moment after the process has exited
        let mut disconnected = false;
        if let Some(rx) = &self.lines_rx {
            let mut batch = Vec::new();
            loop {
                match rx.try_recv() {
                    Ok(Msg::Line(l)) => batch.push(l),
                    Err(TryRecvError::Empty) => break,
                    Err(TryRecvError::Disconnected) => {
                        disconnected = true;
                        break;
                    }
                }
            }
            for line in batch {
                self.handle_line(&line);
                self.push_line(line);
            }
        }
        if disconnected {
            self.lines_rx = None;
        }
        let Some(job) = &mut self.job else { return };
        if job.exit.is_none() {
            if let Ok(Some(st)) = job.child.try_wait() {
                job.exit = Some(st.code());
            }
        }
        if let (Some(code), None) = (job.exit, &self.lines_rx) {
            let job = self.job.take().expect("job");
            let _ = fs::remove_file(&job.stop_file);
            self.finish(job, code);
        }
    }

    fn handle_line(&mut self, line: &str) {
        let Some(job) = &mut self.job else { return };
        match runner::parse(line) {
            Event::TcStart(id) => {
                if let Some(prev) = job.current.take() {
                    let s = self.tcs[prev].status_from_steps();
                    self.tcs[prev].status = s;
                }
                if let Some(i) = self.tcs.iter().position(|t| t.id == id) {
                    self.tcs[i].status = Status::Running;
                    job.current = Some(i);
                }
            }
            Event::Step { status, .. } => {
                if let Some(i) = job.current {
                    self.tcs[i].steps.push(Status::from_script(&status));
                }
            }
            Event::TcFinal { tc, status } => {
                if let Some(prev) = job.current.take() {
                    let s = self.tcs[prev].status_from_steps();
                    self.tcs[prev].status = s;
                }
                if let Some(t) = self.tcs.iter_mut().find(|t| t.id == tc) {
                    t.status = Status::from_script(&status);
                }
            }
            Event::ResultDir(dir) => self.result_dir = Some(job.cwd.join(dir)),
            Event::Result(r) => {
                let color = line_color(&format!("RESULT: {r}"));
                self.result = Some((trf!("Kết quả: {r}", "Result: {r}"), color));
            }
            Event::EnvSummary(s) => {
                let ok = s.starts_with("0 lỗi");
                let color = if ok { Status::Pass.color() } else { Status::Fail.color() };
                self.result = Some((trf!("Kiểm tra môi trường: {s}", "Environment check: {s}"), color));
            }
            Event::Image(_) | Event::None => {}
        }
    }

    fn finish(&mut self, job: Job, code: Option<i32>) {
        if let Some(i) = job.current {
            self.tcs[i].status = if job.stopping || code == Some(130) || code.is_none() { Status::Stopped } else { self.tcs[i].status_from_steps() };
        }
        for tc in &mut self.tcs {
            if tc.status == Status::Pending {
                tc.status = Status::Idle;
            }
        }
        let (text, color) = match (job.check_only, code) {
            (_, Some(130)) => (tr("Đã dừng theo yêu cầu - trạng thái xe đã được trả lại", "Stopped on request - the vehicle state was restored").to_owned(), Status::Stopped.color()),
            (_, None) => (tr("Tiến trình bị buộc dừng", "The process was killed").to_owned(), Status::Blocked.color()),
            (true, Some(0)) => (tr("Môi trường đạt: có thể chạy test", "Environment OK: ready to run tests").to_owned(), Status::Pass.color()),
            (true, Some(_)) => (tr("Môi trường chưa đạt: sửa các dòng [LỖI] trong log", "Environment not ready: fix the [LỖI] (error) lines in the log").to_owned(), Status::Fail.color()),
            (false, Some(2)) => (tr("Tham số không hợp lệ (xem log)", "Invalid arguments (see the log)").to_owned(), Status::Fail.color()),
            (false, Some(3)) => (tr("Không đọc được bố cục HomeScreen (xem log)", "Could not read the HomeScreen layout (see the log)").to_owned(), Status::Fail.color()),
            (false, Some(4)) => (tr("Môi trường chưa đạt: sửa các dòng [LỖI] trong log rồi chạy lại", "Environment not ready: fix the [LỖI] (error) lines in the log and run again").to_owned(), Status::Fail.color()),
            (false, Some(c)) => match self.result.take() {
                Some(r) => r,
                None => (trf!("Script kết thúc với mã {c}", "The script exited with code {c}"), if c == 0 { Status::Pass.color() } else { Status::Fail.color() }),
            },
        };
        // keep the script's own summary line (RESULT / environment counts) next to the outcome
        let detail = self.result.take().map(|(t, _)| format!("\n{t}")).unwrap_or_default();
        self.result = Some((format!("{text}{detail}"), color));
        self.push_line(trf!("[GUI] Kết thúc (mã thoát {})", "[GUI] Finished (exit code {})", code.map(|c| c.to_string()).unwrap_or_else(|| "-".into())));
    }

    // ------------------------------------------------------------ UI

    fn top_bar(&mut self, ui: &mut egui::Ui, ctx: &egui::Context) {
        ui.horizontal(|ui| {
            ui.spacing_mut().item_spacing.x = 14.0;
            ui.label(bold("HomeScreen AutoTest").size(22.0));
            ui.separator();
            let missing = self.reqs.iter().filter(|r| !r.ok && r.tool.required()).count();
            // the label does not change while the computer is being checked: the button keeps its size
            let text = if missing > 0 {
                RichText::new(trf!("⚠ Thiếu {missing} thành phần - bấm để cài", "⚠ {missing} components missing - click to install")).color(Status::Fail.color()).strong()
            } else {
                RichText::new(tr("Thành phần máy tính", "Computer components"))
            };
            if ui.button(text).on_hover_text(tr("Kiểm tra / tự cài bash, adb, Python... cho máy tính này", "Check / install bash, adb, Python... on this computer")).clicked() {
                self.setup_open = true;
                if !self.setup_busy {
                    self.detect_setup(ctx);
                }
            }
            ui.separator();
            match &self.bash {
                Some(b) => {
                    ui.label(RichText::new(format!("bash: {}", b.display())).small());
                }
                None => {
                    let hint = if cfg!(windows) {
                        tr(
                            "Không tìm thấy Git Bash - cài Git for Windows (https://git-scm.com/download/win) rồi mở lại ứng dụng",
                            "Git Bash not found - install Git for Windows (https://git-scm.com/download/win) and reopen the app",
                        )
                    } else {
                        tr("Không tìm thấy bash", "bash not found")
                    };
                    ui.label(RichText::new(hint).color(Status::Fail.color()));
                }
            }
            // only worth a word when it is not the built-in script
            match &self.assets {
                Ok(a) if a.embedded && a.tc_file_embedded => {}
                Ok(a) => {
                    if !a.embedded {
                        ui.separator();
                        ui.label(RichText::new(format!("script: {}", a.script.display())).small());
                    }
                    if !a.tc_file_embedded {
                        ui.separator();
                        ui.label(RichText::new(format!("test case: {}", a.tc_file.display())).small());
                    }
                }
                Err(e) => {
                    ui.separator();
                    ui.label(RichText::new(e).color(Status::Fail.color()));
                }
            }
            ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
                let current = i18n::current();
                let mut picked = current;
                egui::ComboBox::from_id_salt("language").selected_text(current.native_name()).show_ui(ui, |ui| {
                    for lang in Lang::ALL {
                        ui.selectable_value(&mut picked, lang, lang.native_name());
                    }
                });
                ui.label(tr("Ngôn ngữ", "Language"));
                if picked != current {
                    self.set_language(picked, ctx);
                }
            });
        });
    }

    fn side_panel(&mut self, ui: &mut egui::Ui, ctx: &egui::Context) {
        let running = self.running();
        // roomy panel: more air between rows and between sections
        ui.spacing_mut().item_spacing = egui::vec2(10.0, 10.0);
        ui.add_space(4.0);
        ui.label(bold(tr("Thiết bị", "Device")));
        ui.horizontal(|ui| {
            let selected_text = self
                .devices
                .iter()
                .find(|d| d.serial == self.serial)
                .map(device_label)
                .unwrap_or_else(|| if self.devices.is_empty() { tr("(không có thiết bị)", "(no device)").into() } else { tr("(chọn thiết bị)", "(pick a device)").into() });
            let mut picked: Option<String> = None;
            ui.add_enabled_ui(!running, |ui| {
                egui::ComboBox::from_id_salt("device").width(230.0).selected_text(selected_text).show_ui(ui, |ui| {
                    for d in &self.devices {
                        if ui.selectable_label(d.serial == self.serial, device_label(d)).clicked() {
                            picked = Some(d.serial.clone());
                        }
                    }
                });
            });
            if let Some(s) = picked {
                self.select_device(s, ctx);
            }
            let refreshing = self.devices_rx.is_some();
            if ui.add_enabled(!running && !refreshing, egui::Button::new(tr("Tải lại", "Reload"))).on_hover_text(tr("Tải lại danh sách thiết bị adb", "Reload the list of adb devices")).clicked() {
                self.refresh_devices(ctx);
            }
        });
        if let Some(e) = &self.device_error {
            ui.label(RichText::new(e).color(Status::Fail.color()));
        }
        if let Some(d) = self.devices.iter().find(|d| d.serial == self.serial) {
            match d.state.as_str() {
                "device" => {}
                "unauthorized" => {
                    ui.label(RichText::new(tr(
                        "Thiết bị chưa cho phép: bấm 'Allow USB debugging' trên màn hình thiết bị rồi tải lại",
                        "Device not authorized: tap 'Allow USB debugging' on the device screen, then reload",
                    )).color(Status::Blocked.color()));
                }
                "no permissions" => {
                    ui.label(RichText::new(tr(
                        "Linux chưa có quyền USB: cần udev rule (bấm 'Kiểm tra môi trường' để xem hướng dẫn)",
                        "No USB access on Linux: a udev rule is needed (click 'Check environment' for instructions)",
                    )).color(Status::Blocked.color()));
                }
                s => {
                    ui.label(RichText::new(trf!("Trạng thái: {s}", "State: {s}")).color(Status::Blocked.color()));
                }
            }
        }
        match (&self.product, self.product_rx.is_some()) {
            (_, true) => {
                ui.label(RichText::new(tr("Đang đọc thông tin thiết bị...", "Reading device info...")).small());
            }
            (Some(p), _) => {
                let fam = match runner::family_of(p) {
                    Some("W") => tr("Connect Wide → bộ TC_W", "Connect Wide → TC_W set"),
                    Some(_) => tr("Connect Standard/Lite → bộ TC_SL", "Connect Standard/Lite → TC_SL set"),
                    None => tr("không phải Connect W/S/L", "not a Connect W/S/L"),
                };
                ui.label(RichText::new(format!("{p}: {fam}")).small());
            }
            _ => {}
        }

        section_break(ui);
        ui.label(bold(tr("Tùy chọn", "Options")));
        ui.add_enabled_ui(!running, |ui| {
            egui::Grid::new("options").num_columns(2).spacing([12.0, 12.0]).show(ui, |ui| {
                ui.spacing_mut().interact_size.y = row_height(ui);
                row_label(ui, "Video");
                egui::ComboBox::from_id_salt("video")
                    .selected_text(match self.video {
                        "all" => tr("giữ tất cả", "keep all"),
                        "none" => tr("không quay", "don't record"),
                        _ => tr("chỉ TC lỗi", "failed TCs only"),
                    })
                    .show_ui(ui, |ui| {
                        ui.selectable_value(&mut self.video, "fail", tr("chỉ TC lỗi", "failed TCs only"));
                        ui.selectable_value(&mut self.video, "all", tr("giữ tất cả", "keep all"));
                        ui.selectable_value(&mut self.video, "none", tr("không quay", "don't record"));
                    });
                ui.end_row();
                row_label(ui, "adb root");
                egui::ComboBox::from_id_salt("root")
                    .selected_text(match self.root_mode {
                        RootMode::Auto => tr("tự động khi cần", "automatic when needed"),
                        RootMode::Always => tr("luôn bật", "always on"),
                        RootMode::Never => tr("không dùng", "never"),
                    })
                    .show_ui(ui, |ui| {
                        ui.selectable_value(&mut self.root_mode, RootMode::Auto, tr("tự động khi cần", "automatic when needed"));
                        ui.selectable_value(&mut self.root_mode, RootMode::Always, tr("luôn bật", "always on"));
                        ui.selectable_value(&mut self.root_mode, RootMode::Never, tr("không dùng", "never"));
                    });
                ui.end_row();
            });
            ui.label(tr("Thư mục lưu kết quả", "Result folder"));
            ui.horizontal(|ui| {
                ui.add(text_field(ui, &mut self.out_dir).desired_width(220.0));
                if ui.button(tr("Chọn...", "Browse...")).clicked() {
                    if let Some(d) = rfd::FileDialog::new().set_directory(&self.out_dir).pick_folder() {
                        self.out_dir = d.to_string_lossy().into_owned();
                    }
                }
            });
            // AUTOTEST_SELFTEST=advanced: open, for the screenshot self-check
            let open = std::env::var("AUTOTEST_SELFTEST").is_ok_and(|v| v == "advanced");
            egui::CollapsingHeader::new(tr("Nâng cao", "Advanced")).id_salt("advanced").default_open(open).show(ui, |ui| {
                // test case file: always editable (not part of the locked app overrides below)
                ui.label(tr("File test case (YAML)", "Test case file (YAML)"))
                    .on_hover_text(tr("Danh sách TC và các bước lấy từ file này (--tc-file). Để trống: auto-test.yaml mặc định.",
                        "Test cases and their steps come from this file (--tc-file). Empty: the default auto-test.yaml."));
                ui.horizontal(|ui| {
                    let hint = tr("auto-test.yaml (mặc định)", "auto-test.yaml (default)");
                    let mut changed = ui
                        .add_enabled(TC_FILE_EDITABLE, text_field(ui, &mut self.tc_file).hint_text(hint).desired_width(205.0))
                        .on_disabled_hover_text(tr("Tạm thời khóa: dùng auto-test.yaml mặc định", "Locked for now: the default auto-test.yaml is used"))
                        .lost_focus();
                    if ui
                        .add_enabled(TC_FILE_EDITABLE, egui::Button::new("..."))
                        .on_hover_text(tr("Chọn file test case", "Pick the test case file"))
                        .on_disabled_hover_text(tr("Tạm thời khóa: dùng auto-test.yaml mặc định", "Locked for now: the default auto-test.yaml is used"))
                        .clicked()
                    {
                        if let Some(f) = rfd::FileDialog::new().add_filter("YAML", &["yaml", "yml"]).pick_file() {
                            self.tc_file = f.to_string_lossy().into_owned();
                            changed = true;
                        }
                    }
                    if !self.tc_file.trim().is_empty()
                        && ui.button(tr("Mặc định", "Default")).on_hover_text(tr("Dùng lại auto-test.yaml mặc định", "Back to the default auto-test.yaml")).clicked()
                    {
                        self.tc_file.clear();
                        changed = true;
                    }
                    if changed {
                        self.apply_tc_file();
                    }
                });
                match &self.tc_file_error {
                    Some(e) => {
                        ui.label(RichText::new(e).small().color(Status::Fail.color()));
                    }
                    None => {
                        let (w, sl) = (self.tcs.iter().filter(|t| t.family == "W").count(), self.tcs.iter().filter(|t| t.family == "SL").count());
                        ui.label(RichText::new(trf!("{w} TC_W + {sl} TC_SL", "{w} TC_W + {sl} TC_SL")).small());
                    }
                }
                ui.add_space(8.0);
                let note = if ADVANCED_EDITABLE {
                    tr("App: để trống thì ứng dụng tự dò trên thiết bị.", "Apps: empty = the app finds it on the device.")
                } else {
                    tr("App đang khóa: dùng app mặc định / tự dò trên thiết bị.", "Apps locked: default apps / found on the device.")
                };
                ui.label(RichText::new(note).small());
                ui.add_space(4.0);
                let family = self.device_family();
                ui.add_enabled_ui(ADVANCED_EDITABLE, |ui| {
                    egui::Grid::new("advanced").num_columns(2).spacing([12.0, 12.0]).show(ui, |ui| {
                        ui.spacing_mut().interact_size.y = row_height(ui);
                        for (app, value) in APPS.iter().zip(self.app_values.iter_mut()) {
                            // apps of the other test family are not needed on this device
                            if family.is_some_and(|f| app.family.is_some_and(|af| af != f)) {
                                continue;
                            }
                            row_label(ui, tr(app.label.0, app.label.1)).on_hover_text(trf!("{}\nDùng ở: {}", "{}\nUsed by: {}", app.flag, tr(app.used_by.0, app.used_by.1)));
                            ui.add(text_field(ui, value).hint_text(app.default).desired_width(190.0))
                                .on_hover_text(trf!("Mặc định: {}", "Default: {}", app.default));
                            ui.end_row();
                        }
                        // the two test apps shipped as APKs: installed on the device when missing
                        for (label, apk, hint) in [
                            (tr("HomeScreen Guide\n(Test Fullscreen)", "HomeScreen Guide\n(Test Fullscreen)"), &mut self.guide_apk, "TestFullscreen.apk"),
                            (tr("Map bên thứ 3\n(Fake Navi)", "3rd party map\n(Fake Navi)"), &mut self.map3p_apk, "FakeMap.apk"),
                        ] {
                            row_label(ui, label);
                            ui.horizontal(|ui| {
                                ui.add(text_field(ui, apk).hint_text(hint).desired_width(145.0));
                                if ui.button("...").on_hover_text(tr("Chọn file APK", "Pick the APK file")).clicked() {
                                    if let Some(f) = rfd::FileDialog::new().add_filter("APK", &["apk"]).pick_file() {
                                        *apk = f.to_string_lossy().into_owned();
                                    }
                                }
                            });
                            ui.end_row();
                        }
                    });
                });
            });
        });

        section_break(ui);
        let ready = self.bash.is_some() && self.assets.is_ok() && self.tc_file_error.is_none();
        let device_ok = self.devices.iter().any(|d| d.serial == self.serial && d.state == "device");
        let n_selected = self.tcs.iter().filter(|t| t.selected && self.tc_shown(t)).count();
        ui.horizontal(|ui| {
            if ui
                .add_enabled(ready && !running, egui::Button::new(tr("Kiểm tra môi trường", "Check environment")))
                .on_hover_text(tr("Chỉ kiểm tra máy tính + thiết bị, không thay đổi gì trên xe", "Only checks the computer + device, changes nothing on the vehicle"))
                .clicked()
            {
                self.start(ctx, true);
            }
            let run = egui::Button::new(RichText::new(trf!("▶ Chạy {n_selected} TC", "▶ Run {n_selected} TC")).strong());
            let why_not = if self.tc_file_error.is_some() {
                tr("File test case không đọc được (xem mục Nâng cao)", "The test case file cannot be read (see Advanced)")
            } else if !ready {
                tr("Thiếu bash hoặc script", "bash or the script is missing")
            } else if !device_ok {
                tr("Chọn một thiết bị đang ở trạng thái 'device'", "Pick a device in the 'device' state")
            } else if n_selected == 0 {
                tr("Chọn ít nhất một test case", "Select at least one test case")
            } else {
                tr("Chạy các test case đã chọn", "Run the selected test cases")
            };
            if ui.add_enabled(ready && device_ok && n_selected > 0 && !running, run).on_hover_text(why_not).on_disabled_hover_text(why_not).clicked() {
                self.start(ctx, false);
            }
        });
        if let Some((stopping, check_only)) = self.job.as_ref().map(|j| (j.stopping, j.check_only)) {
            ui.horizontal(|ui| {
                ui.spinner();
                ui.label(if stopping {
                    tr("Đang dừng...", "Stopping...")
                } else if check_only {
                    tr("Đang kiểm tra...", "Checking...")
                } else {
                    tr("Đang chạy...", "Running...")
                });
            });
            ui.horizontal(|ui| {
                if ui.add_enabled(!stopping, egui::Button::new(tr("■ Dừng", "■ Stop")))
                    .on_hover_text(tr("Dừng sau bước hiện tại, trả lại gear/safety mode/dev mode", "Stop after the current step, restore gear/safety mode/dev mode"))
                    .clicked() {
                    self.stop();
                }
                if stopping && ui.button(tr("Buộc dừng", "Force stop")).on_hover_text(tr("Kết thúc ngay tiến trình (không trả lại trạng thái xe)", "Kill the process now (the vehicle state is not restored)")).clicked() {
                    self.force_stop();
                }
            });
        }

        // progress + result
        let total = self.tcs.iter().filter(|t| t.status != Status::Idle).count();
        let done = self.tcs.iter().filter(|t| !matches!(t.status, Status::Idle | Status::Pending | Status::Running)).count();
        if total > 0 {
            ui.add_space(6.0);
            ui.add(egui::ProgressBar::new(done as f32 / total as f32).text(format!("{done}/{total} TC")));
            ui.horizontal_wrapped(|ui| {
                for s in [Status::Pass, Status::Fail, Status::Blocked, Status::NotApplicable] {
                    let n = self.tcs.iter().filter(|t| t.status == s).count();
                    ui.label(RichText::new(format!("{} {n}", s.label())).color(s.color()));
                }
            });
        }
        if let Some((text, color)) = &self.result {
            ui.add_space(6.0);
            ui.label(RichText::new(text).color(*color).strong());
        }
        if let Some(dir) = self.result_dir.clone() {
            ui.horizontal(|ui| {
                let report = dir.join("report.html");
                if ui.add_enabled(report.is_file(), egui::Button::new(tr("Mở report.html", "Open report.html"))).clicked() {
                    let _ = open::that(&report);
                }
                if ui.button(tr("Mở thư mục kết quả", "Open result folder")).clicked() {
                    let _ = open::that(&dir);
                }
            });
        }
    }

    fn tc_panel(&mut self, ui: &mut egui::Ui) {
        let running = self.running();
        let scroll = ui.spacing().scroll;
        let gutter = (scroll.bar_width + scroll.bar_inner_margin + scroll.bar_outer_margin).ceil() as i8;
        egui::ScrollArea::vertical().id_salt("tcs").auto_shrink([false, false]).show(ui, |ui| {
          // keep the last column clear of the floating scroll bar
          egui::Frame::new().inner_margin(egui::Margin { right: gutter, ..Default::default() }).show(ui, |ui| {
            let device_family = self.device_family();
            for (family, title) in [("W", "Connect Wide (TC_W)"), ("SL", "Connect Standard / Lite (TC_SL)")] {
                let n = self.tcs.iter().filter(|t| t.family == family).count();
                // a Connect device: only its own family
                if n == 0 || device_family.is_some_and(|f| f != family) {
                    continue;
                }
                let n_sel = self.tcs.iter().filter(|t| t.family == family && t.selected).count();
                ui.horizontal(|ui| {
                    ui.spacing_mut().item_spacing.x = 10.0;
                    ui.label(bold(trf!("{title} - đã chọn {n_sel}/{n}", "{title} - {n_sel}/{n} selected")));
                    ui.add_enabled_ui(!running, |ui| {
                        let set = |pred: &dyn Fn(&Tc) -> bool, tcs: &mut Vec<Tc>| {
                            for tc in tcs.iter_mut().filter(|t| t.family == family) {
                                tc.selected = pred(tc);
                            }
                        };
                        if ui.small_button(bold(tr("Tất cả", "All"))).clicked() {
                            set(&|_| true, &mut self.tcs);
                            self.selection_touched = true;
                        }
                        if ui.small_button(bold(tr("Bỏ chọn", "None"))).clicked() {
                            set(&|_| false, &mut self.tcs);
                            self.selection_touched = true;
                        }
                        if ui.small_button(bold(tr("Chỉ TC lỗi", "Failed only")))
                            .on_hover_text(tr("Chọn lại các TC FAIL/BLOCKED của lần chạy trước", "Select the FAIL/BLOCKED TCs of the last run again"))
                            .clicked() {
                            set(&|t| matches!(t.status, Status::Fail | Status::Blocked), &mut self.tcs);
                            self.selection_touched = true;
                        }
                    });
                });
                // as many columns as fit with cells at least MIN_CELL_W wide, then the cells share the full row width
                const MIN_CELL_W: f32 = 200.0;
                const CELL_FRAME: f32 = 14.0; // inner margin (2 x 6) + stroke
                // space between the title row and the cells, and between the cells
                ui.add_space(12.0);
                let gap = 12.0;
                let avail = ui.available_width();
                let cols = (((avail + gap) / (MIN_CELL_W + CELL_FRAME + gap)).floor() as usize).max(1);
                let cell_w = ((avail - gap * (cols as f32 - 1.0)) / cols as f32 - CELL_FRAME).floor().max(MIN_CELL_W);
                let indices: Vec<usize> = (0..self.tcs.len()).filter(|&i| self.tcs[i].family == family).collect();
                egui::Grid::new(format!("grid_{family}")).spacing([gap, gap]).show(ui, |ui| {
                  for row in indices.chunks(cols) {
                    for &i in row {
                        let tc = &mut self.tcs[i];
                        let status = tc.status;
                        let frame = egui::Frame::new()
                            .inner_margin(egui::Margin::symmetric(6, 4))
                            .corner_radius(4)
                            .stroke(egui::Stroke::new(if status == Status::Running { 2.0_f32 } else { 1.0 }, status.color().gamma_multiply(0.6)));
                        let cell = frame.show(ui, |ui| {
                            ui.set_min_width(cell_w);
                            ui.set_max_width(cell_w);
                            ui.horizontal(|ui| {
                                let mut shown = tc.selected;
                                ui.add_enabled(!running, egui::Checkbox::without_text(&mut shown));
                                ui.label(RichText::new(&tc.id).monospace());
                                if !status.label().is_empty() {
                                    ui.label(RichText::new(status.label()).small().color(status.color()).strong());
                                }
                            });
                        });
                        // the whole cell is the checkbox: it lies on top of the drawn box, so a click toggles once
                        let sense = if running { egui::Sense::hover() } else { egui::Sense::click() };
                        let toggle = ui.interact(cell.response.rect, ui.id().with(("tc", i)), sense);
                        toggle.widget_info(|| egui::WidgetInfo::selected(egui::WidgetType::Checkbox, !running, tc.selected, &tc.id));
                        if toggle.hovered() && !running {
                            ui.painter().rect_filled(cell.response.rect, 4, ui.visuals().widgets.hovered.weak_bg_fill.gamma_multiply(0.35));
                            ui.ctx().set_cursor_icon(egui::CursorIcon::PointingHand);
                        }
                        if toggle.clicked() {
                            tc.selected = !tc.selected;
                            self.selection_touched = true;
                        }
                    }
                    ui.end_row();
                  }
                });
                ui.add_space(24.0);
            }
          });
        });
    }

    fn log_panel(&mut self, ui: &mut egui::Ui, ctx: &egui::Context) {
        // header bar: taller, everything centred vertically
        let bar = egui::vec2(ui.available_width(), 48.0);
        ui.allocate_ui_with_layout(bar, egui::Layout::left_to_right(egui::Align::Center), |ui| {
            ui.set_min_height(bar.y);
            ui.spacing_mut().item_spacing.x = 12.0;
            ui.label(bold("Log"));
            ui.checkbox(&mut self.auto_scroll, regular(tr("Tự cuộn", "Auto-scroll")));
            ui.checkbox(&mut self.only_problems, regular(tr("Chỉ lỗi / cảnh báo", "Errors / warnings only")));
            if ui.button(tr("Sao chép", "Copy")).clicked() {
                ctx.copy_text(self.log.iter().map(|(l, _)| l.as_str()).collect::<Vec<_>>().join("\n"));
            }
            if ui.add_enabled(!self.running(), egui::Button::new(tr("Xóa", "Clear"))).clicked() {
                self.log.clear();
            }
        });
        ui.add_space(4.0);
        let rows: Vec<usize> = if self.only_problems {
            (0..self.log.len()).filter(|&i| is_problem(self.log[i].1)).collect()
        } else {
            (0..self.log.len()).collect()
        };
        let row_h = ui.text_style_height(&egui::TextStyle::Monospace);
        // one axis at a time: a diagonal wheel / touchpad scroll over the log moves only along its main direction
        let over_log = ui.ctx().pointer_hover_pos().is_some_and(|p| ui.max_rect().contains(p));
        if over_log {
            ui.ctx().input_mut(|i| {
                let d = i.smooth_scroll_delta;
                if d.x.abs() > d.y.abs() {
                    i.smooth_scroll_delta.y = 0.0;
                } else {
                    i.smooth_scroll_delta.x = 0.0;
                }
            });
        }
        egui::ScrollArea::both()
            .id_salt("log")
            .auto_shrink([false, false])
            // no drag-to-scroll: holding the mouse button selects text instead of moving the log
            .drag_to_scroll(false)
            .stick_to_bottom(self.auto_scroll)
            .show_rows(ui, row_h, rows.len(), |ui, range| {
                for &i in &rows[range] {
                    let (line, color) = &self.log[i];
                    ui.add(egui::Label::new(RichText::new(line).monospace().color(*color)).extend());
                }
            });
    }

}

impl eframe::App for App {
    fn update(&mut self, ctx: &egui::Context, frame: &mut eframe::Frame) {
        if let Some(wake) = &self.wake {
            instance::apply(wake, ctx, frame);
        }
        self.self_screenshot(ctx);
        // first start: only the language question, before the main screen and the computer check
        if self.lang_pending {
            egui::CentralPanel::default().show(ctx, |_| {});
            self.language_window(ctx);
            return;
        }
        self.poll_setup(ctx);
        self.poll_devices(ctx);
        self.poll_job();
        if self.running() {
            ctx.request_repaint_after(Duration::from_millis(250));
        }
        let top_frame = egui::Frame::side_top_panel(&ctx.style()).inner_margin(egui::Margin::symmetric(16, 12));
        egui::TopBottomPanel::top("top").frame(top_frame).show(ctx, |ui| self.top_bar(ui, ctx));
        let side_frame = egui::Frame::side_top_panel(&ctx.style()).inner_margin(egui::Margin::symmetric(16, 12));
        egui::SidePanel::left("side").frame(side_frame).resizable(true).default_width(470.0).min_width(450.0).show(ctx, |ui| {
            // same floating scroll bar as everywhere else; the content keeps clear of the strip it appears in
            let scroll = ui.spacing().scroll;
            let gutter = (scroll.bar_width + scroll.bar_inner_margin + scroll.bar_outer_margin).ceil() as i8;
            egui::ScrollArea::vertical().id_salt("side_scroll").show(ui, |ui| {
                egui::Frame::new().inner_margin(egui::Margin { right: gutter, ..Default::default() }).show(ui, |ui| self.side_panel(ui, ctx));
            });
        });
        egui::TopBottomPanel::bottom("log").resizable(true).default_height(300.0).min_height(120.0).show(ctx, |ui| self.log_panel(ui, ctx));
        egui::CentralPanel::default().show(ctx, |ui| self.tc_panel(ui));
        self.setup_window(ctx);
    }

    fn on_exit(&mut self, _gl: Option<&eframe::glow::Context>) {
        // closing the window during a run: ask the script to stop and give the vehicle state back
        if let Some(job) = &mut self.job {
            let _ = fs::write(&job.stop_file, b"stop");
            for _ in 0..100 {
                if matches!(job.child.try_wait(), Ok(Some(_))) {
                    break;
                }
                std::thread::sleep(Duration::from_millis(200));
            }
            let _ = job.child.kill();
            let _ = fs::remove_file(&job.stop_file);
        }
    }
}

// ---------------------------------------------------------------- helpers

fn device_label(d: &Device) -> String {
    let model = if d.model.is_empty() { String::new() } else { format!(" - {}", d.model) };
    if d.state == "device" {
        format!("{}{model}", d.serial)
    } else {
        format!("{}{model} ({})", d.serial, d.state)
    }
}

const RED: Color32 = Color32::from_rgb(235, 90, 80);
const ORANGE: Color32 = Color32::from_rgb(235, 160, 60);
const GREEN: Color32 = Color32::from_rgb(90, 190, 110);
const BLUE: Color32 = Color32::from_rgb(110, 170, 255);

fn line_color(line: &str) -> Color32 {
    let body = runner::strip_time(line);
    let t = body.trim_start();
    if t.contains("[LỖI]") || t.starts_with("=> FAIL") || t.starts_with("RESULT: FAIL") || t.ends_with(": FAIL") {
        RED
    } else if t.contains("[CẢNH BÁO]") || t.starts_with("WARNING") || t.starts_with("=> BLOCKED") || t.ends_with(": BLOCKED") || t.starts_with("RESULT: BLOCKED") {
        ORANGE
    } else if t.contains("[OK]") || t.starts_with("=> PASS") || t.starts_with("RESULT: PASS") || t.ends_with(": PASS") {
        GREEN
    } else if t.starts_with("====") || t.starts_with("[GUI]") || t.starts_with("$ ") {
        BLUE
    } else if t.starts_with("=> N/A") {
        Color32::GRAY
    } else {
        Color32::from_gray(200)
    }
}

impl App {
    // ------------------------------------------------------------ computer setup

    fn detect_setup(&mut self, ctx: &egui::Context) {
        let (tx, rx) = channel();
        let ctx = ctx.clone();
        std::thread::spawn(move || {
            let _ = tx.send(setup::SetupMsg::Detected(setup::detect()));
            ctx.request_repaint();
        });
        self.setup_rx = Some(rx);
    }

    fn install_setup(&mut self, ctx: &egui::Context) {
        let tools = self.setup_selected.clone();
        let (tx, rx) = channel();
        let ctx2 = ctx.clone();
        std::thread::spawn(move || {
            // forward the installer's messages and wake the UI for each of them
            let (inner_tx, inner_rx) = channel();
            let worker = std::thread::spawn(move || setup::install(tools, inner_tx));
            for msg in inner_rx {
                let _ = tx.send(msg);
                ctx2.request_repaint();
            }
            let _ = worker.join();
        });
        self.setup_rx = Some(rx);
        self.setup_busy = true;
        self.setup_done = false;
        self.setup_log.clear();
    }

    fn poll_setup(&mut self, ctx: &egui::Context) {
        let Some(rx) = &self.setup_rx else { return };
        let mut finished = None;
        loop {
            match rx.try_recv() {
                Ok(setup::SetupMsg::Log(l)) => self.setup_log.push(l),
                Ok(setup::SetupMsg::Detected(reqs)) => finished = Some((reqs, false)),
                Ok(setup::SetupMsg::Installed(reqs)) => finished = Some((reqs, true)),
                Err(TryRecvError::Empty) => break,
                Err(TryRecvError::Disconnected) => {
                    self.setup_rx = None;
                    self.setup_busy = false;
                    break;
                }
            }
        }
        let Some((reqs, after_install)) = finished else { return };
        self.setup_rx = None;
        self.setup_busy = false;
        self.reqs = reqs;
        // pre-ticked: missing required components; optional ones only when the user ticks them
        self.setup_selected = self.reqs.iter().filter(|r| !r.ok && r.installable() && r.tool.required()).map(|r| r.tool).collect();
        // open by itself when something required is missing, or right after an install to show the outcome
        if after_install {
            self.setup_done = true;
            self.setup_open = true;
            self.bash = runner::find_bash();
            self.refresh_devices(ctx);
        } else if self.reqs.iter().any(|r| !r.ok && r.tool.required()) {
            self.setup_open = true;
        }
    }

    /// The app cannot be used until every required component is present: while detecting, or while something
    /// required is missing, the setup dialog is modal and cannot be dismissed.
    fn setup_blocking(&self) -> bool {
        self.reqs.is_empty() || self.reqs.iter().any(|r| !r.ok && r.tool.required())
    }

    fn setup_window(&mut self, ctx: &egui::Context) {
        let blocking = self.setup_blocking();
        if !self.setup_open && !blocking {
            return;
        }
        let mut install = false;
        let mut close = false;
        let mut quit = false;
        let frame = egui::Frame::popup(&ctx.style()).inner_margin(egui::Margin::same(28)).corner_radius(10);
        let modal = egui::Modal::new(egui::Id::new("setup_modal"))
            .frame(frame)
            .backdrop_color(Color32::from_black_alpha(if blocking { 200 } else { 140 }))
            .show(ctx, |ui| {
                const NAME_W: f32 = 340.0;
                const COL_GAP: f32 = 24.0;
                ui.set_width(820.0_f32.min(ctx.screen_rect().width() - 100.0));
                ui.label(bold(tr("Thành phần cần thiết trên máy tính này", "Components needed on this computer")).size(22.0));
                ui.add_space(18.0);
                if self.reqs.is_empty() {
                    ui.horizontal(|ui| {
                        ui.spinner();
                        ui.label(tr("Đang kiểm tra máy tính...", "Checking the computer..."));
                    });
                    return;
                }
                if self.reqs.iter().all(|r| r.ok || !r.tool.required()) {
                    ui.label(RichText::new(tr("✓ Máy tính đã có đủ thành phần để chạy test.", "✓ This computer has everything needed to run the tests.")).color(Status::Pass.color()).strong());
                    if self.reqs.iter().any(|r| !r.ok) {
                        ui.label(RichText::new(tr("Thành phần không bắt buộc: tick vào ô \"cài\" nếu muốn cài.", "Optional components: tick \"install\" to install them.")).small());
                    }
                    ui.add_space(14.0);
                }
                // one padded, rounded card per row (striped), the status column takes the remaining width
                let row_frame = |fill: Color32| egui::Frame::new().fill(fill).inner_margin(egui::Margin::symmetric(16, 12)).corner_radius(6);
                ui.spacing_mut().item_spacing.y = 6.0;
                row_frame(Color32::TRANSPARENT).show(ui, |ui| {
                    ui.horizontal_top(|ui| {
                        ui.spacing_mut().item_spacing.x = COL_GAP;
                        ui.vertical(|ui| {
                            ui.set_width(NAME_W);
                            ui.label(bold(tr("Thành phần", "Component")));
                        });
                        ui.label(bold(tr("Trạng thái", "Status")));
                    });
                });
                let mut toggled: Option<setup::Tool> = None;
                for (i, r) in self.reqs.iter().enumerate() {
                    let fill = if i % 2 == 0 { ui.visuals().faint_bg_color } else { Color32::TRANSPARENT };
                    row_frame(fill).show(ui, |ui| {
                        ui.set_width(ui.available_width());
                        ui.horizontal_top(|ui| {
                            ui.spacing_mut().item_spacing.x = COL_GAP;
                            ui.vertical(|ui| {
                                ui.set_width(NAME_W);
                                if r.tool.required() {
                                    ui.label(bold(r.tool.name()));
                                } else {
                                    ui.label(bold(format!("{} {}", r.tool.name(), tr("(không bắt buộc)", "(optional)"))));
                                }
                                ui.label(RichText::new(r.tool.purpose()).small());
                            });
                            ui.vertical(|ui| {
                                ui.set_width(ui.available_width());
                                if r.ok {
                                    ui.add(egui::Label::new(RichText::new(format!("✓ {}", r.found)).color(Status::Pass.color())).wrap());
                                } else if !r.tool.required() {
                                    // optional: never blocks the app, installed only when ticked
                                    ui.horizontal(|ui| {
                                        ui.label(RichText::new(tr("chưa có - bỏ qua được", "not installed - can be skipped")).color(Status::Blocked.color()).strong());
                                        if r.installable() {
                                            let mut on = self.setup_selected.contains(&r.tool);
                                            if ui.add_enabled(!self.setup_busy, egui::Checkbox::new(&mut on, tr("cài", "install"))).changed() {
                                                toggled = Some(r.tool);
                                            }
                                        }
                                    });
                                    if !r.installable() {
                                        ui.add(egui::Label::new(RichText::new(trf!("cài tay: {}", "install by hand: {}", r.manual)).small().color(Status::Blocked.color())).wrap());
                                    }
                                } else {
                                    ui.label(RichText::new(tr("thiếu", "missing")).color(Status::Fail.color()).strong());
                                    if !r.installable() {
                                        // the app cannot install it on this computer: say how to do it by hand
                                        ui.add(egui::Label::new(RichText::new(trf!("cài tay: {}", "install by hand: {}", r.manual)).small().color(Status::Blocked.color())).wrap());
                                    }
                                }
                            });
                        });
                    });
                }
                if let Some(t) = toggled {
                    if let Some(i) = self.setup_selected.iter().position(|s| *s == t) {
                        self.setup_selected.remove(i);
                    } else {
                        self.setup_selected.push(t);
                    }
                }
                ui.add_space(24.0);
                ui.horizontal(|ui| {
                    ui.spacing_mut().item_spacing.x = 12.0;
                    let n = self.setup_selected.len();
                    if dialog_button(ui, &trf!("Cài đặt ({n})", "Install ({n})"), true, n > 0 && !self.setup_busy).clicked() {
                        install = true;
                    }
                    if blocking {
                        if dialog_button(ui, tr("Thoát ứng dụng", "Quit app"), false, !self.setup_busy).clicked() {
                            quit = true;
                        }
                    } else if dialog_button(ui, tr("Đóng", "Close"), false, !self.setup_busy).clicked() {
                        close = true;
                    }
                    if self.setup_busy {
                        ui.spinner();
                        ui.label(tr("Đang cài... (đừng đóng ứng dụng)", "Installing... (don't close the app)"));
                    }
                });
                if !self.setup_log.is_empty() {
                    ui.add_space(14.0);
                    ui.separator();
                    egui::ScrollArea::vertical().max_height(220.0).stick_to_bottom(true).auto_shrink([false, true]).show(ui, |ui| {
                        for l in &self.setup_log {
                            let color = if l.starts_with('✓') {
                                Status::Pass.color()
                            } else if l.starts_with('✗') {
                                Status::Fail.color()
                            } else {
                                Color32::from_gray(190)
                            };
                            ui.label(RichText::new(l).monospace().small().color(color));
                        }
                    });
                }
            });
        if install {
            self.install_setup(ctx);
        }
        if quit {
            ctx.send_viewport_cmd(egui::ViewportCommand::Close);
        }
        // Esc / click outside closes only when nothing required is missing
        if !blocking && !self.setup_busy && (close || modal.should_close()) {
            self.setup_open = false;
        }
    }

    /// First start: which language the app speaks. Cannot be dismissed without a choice; asked in both languages.
    fn language_window(&mut self, ctx: &egui::Context) {
        let mut picked = None;
        let frame = egui::Frame::popup(&ctx.style()).inner_margin(egui::Margin::same(28)).corner_radius(10);
        egui::Modal::new(egui::Id::new("language_modal"))
            .frame(frame)
            .backdrop_color(Color32::from_black_alpha(200))
            .show(ctx, |ui| {
                ui.set_width(520.0_f32.min(ctx.screen_rect().width() - 100.0));
                ui.label(bold("Chọn ngôn ngữ / Choose language").size(22.0));
                ui.add_space(10.0);
                ui.label("Ngôn ngữ của ứng dụng, đổi lại được ở góc trên bên phải.");
                ui.label("The app's language, can be changed later in the top-right corner.");
                ui.add_space(24.0);
                ui.horizontal(|ui| {
                    ui.spacing_mut().item_spacing.x = 12.0;
                    let w = (ui.available_width() - 12.0) / 2.0;
                    for lang in Lang::ALL {
                        let button = egui::Button::new(bold(lang.native_name()).size(18.0)).min_size(egui::vec2(w, 56.0)).corner_radius(6);
                        if ui.add(button).clicked() {
                            picked = Some(lang);
                        }
                    }
                });
            });
        if let Some(lang) = picked {
            self.set_language(lang, ctx);
        }
    }

    /// Developer self-check: AUTOTEST_SCREENSHOT=<file.ppm> saves the window after start-up (devices loaded) and exits.
    fn self_screenshot(&mut self, ctx: &egui::Context) {
        let Some(path) = std::env::var_os("AUTOTEST_SCREENSHOT") else { return };
        self.frames += 1;
        // AUTOTEST_SELFTEST=check also presses "Kiểm tra môi trường" and waits for it to finish
        let selftest = std::env::var("AUTOTEST_SELFTEST").ok();
        if selftest.as_deref() == Some("check") && self.frames == 30 {
            self.start(ctx, true);
        }
        // AUTOTEST_SELFTEST=setup opens "Thành phần máy tính" once the computer check is done
        if selftest.as_deref() == Some("setup") && !self.reqs.is_empty() && !self.setup_busy {
            self.setup_open = true;
        }
        // AUTOTEST_SELFTEST=install presses "Cài đặt" in the setup window and waits for the installer
        if selftest.as_deref() == Some("install") && self.setup_open && !self.setup_busy && !self.setup_done && !self.setup_selected.is_empty() && self.frames > 30 {
            self.install_setup(ctx);
        }
        let ready = match selftest.as_deref() {
            Some("check") => self.frames > 30 && !self.running() && self.result.is_some(),
            Some("install") => self.setup_done && !self.setup_busy,
            _ => self.frames >= 60,
        };
        if ready && !self.screenshot_requested {
            self.screenshot_requested = true;
            ctx.send_viewport_cmd(egui::ViewportCommand::Screenshot(Default::default()));
        }
        let shot = ctx.input(|i| {
            i.raw.events.iter().find_map(|e| match e {
                egui::Event::Screenshot { image, .. } => Some(image.clone()),
                _ => None,
            })
        });
        if let Some(img) = shot {
            let mut ppm = format!("P6 {} {} 255\n", img.size[0], img.size[1]).into_bytes();
            ppm.extend(img.pixels.iter().flat_map(|c| [c.r(), c.g(), c.b()]));
            let _ = fs::write(&path, ppm);
            std::process::exit(0);
        }
        ctx.request_repaint();
    }
}

fn is_problem(c: Color32) -> bool {
    c == RED || c == ORANGE
}

/// System fonts as fallback so Vietnamese text renders on every OS (egui's built-in fonts miss some glyphs).
fn add_fallback_fonts(ctx: &egui::Context) {
    let proportional: &[&str] = &[
        "/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf",
        "/usr/share/fonts/TTF/DejaVuSans.ttf",
        "/usr/share/fonts/dejavu/DejaVuSans.ttf",
        "/usr/share/fonts/truetype/noto/NotoSans-Regular.ttf",
        "/usr/share/fonts/noto/NotoSans-Regular.ttf",
        "C:\\Windows\\Fonts\\segoeui.ttf",
        "C:\\Windows\\Fonts\\arial.ttf",
        "/System/Library/Fonts/Supplemental/Arial.ttf",
        "/Library/Fonts/Arial Unicode.ttf",
    ];
    let monospace: &[&str] = &[
        "/usr/share/fonts/truetype/dejavu/DejaVuSansMono.ttf",
        "/usr/share/fonts/TTF/DejaVuSansMono.ttf",
        "/usr/share/fonts/dejavu/DejaVuSansMono.ttf",
        "C:\\Windows\\Fonts\\consola.ttf",
        "/System/Library/Fonts/Supplemental/Courier New.ttf",
    ];
    let load = |paths: &[&str]| paths.iter().find_map(|p| fs::read(p).ok());
    let mut fonts = egui::FontDefinitions::default();
    if let Some(bytes) = load(proportional) {
        fonts.font_data.insert("sys-sans".into(), egui::FontData::from_owned(bytes).into());
        for fam in [egui::FontFamily::Proportional, egui::FontFamily::Monospace] {
            fonts.families.entry(fam).or_default().push("sys-sans".into());
        }
    }
    if let Some(bytes) = load(monospace) {
        fonts.font_data.insert("sys-mono".into(), egui::FontData::from_owned(bytes).into());
        let mono = fonts.families.entry(egui::FontFamily::Monospace).or_default();
        // before the proportional fallback, so missing glyphs keep a fixed width
        let pos = mono.iter().position(|f| f == "sys-sans").unwrap_or(mono.len());
        mono.insert(pos, "sys-mono".into());
    }
    // a real bold face (egui's .strong() only brightens the text): titles and buttons
    let bold: &[&str] = &[
        "/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf",
        "/usr/share/fonts/TTF/DejaVuSans-Bold.ttf",
        "/usr/share/fonts/dejavu/DejaVuSans-Bold.ttf",
        "/usr/share/fonts/truetype/noto/NotoSans-Bold.ttf",
        "/usr/share/fonts/noto/NotoSans-Bold.ttf",
        "C:\\Windows\\Fonts\\segoeuib.ttf",
        "C:\\Windows\\Fonts\\arialbd.ttf",
        "/System/Library/Fonts/Supplemental/Arial Bold.ttf",
    ];
    let mut bold_family = Vec::new();
    if let Some(bytes) = load(bold) {
        fonts.font_data.insert("sys-bold".into(), egui::FontData::from_owned(bytes).into());
        bold_family.push("sys-bold".to_owned());
    }
    // no bold font on this computer: same text, regular weight
    bold_family.extend(fonts.families.get(&egui::FontFamily::Proportional).cloned().unwrap_or_default());
    fonts.families.insert(egui::FontFamily::Name(BOLD.into()), bold_family);
    ctx.set_fonts(fonts);
}

const BOLD: &str = "bold";

/// Regular-weight text for widgets that use the (bold) button text style, e.g. a checkbox label.
fn regular(text: impl Into<String>) -> RichText {
    RichText::new(text).family(egui::FontFamily::Proportional)
}

/// Text in the bold face loaded by `add_fallback_fonts`.
fn bold(text: impl Into<String>) -> RichText {
    RichText::new(text).family(egui::FontFamily::Name(BOLD.into()))
}

/// Text sizes (16 for body / buttons / log, small and heading scaled with it), bold buttons, roomier buttons.
fn set_text_sizes(ctx: &egui::Context) {
    use egui::{FontFamily, FontId, TextStyle};
    ctx.style_mut(|style| {
        style.text_styles = [
            (TextStyle::Heading, FontId::new(22.0, FontFamily::Proportional)),
            (TextStyle::Body, FontId::new(16.0, FontFamily::Proportional)),
            (TextStyle::Button, FontId::new(16.0, FontFamily::Name(BOLD.into()))),
            (TextStyle::Monospace, FontId::new(16.0, FontFamily::Monospace)),
            (TextStyle::Small, FontId::new(13.0, FontFamily::Proportional)),
        ]
        .into();
        style.spacing.button_padding = egui::vec2(10.0, 5.0);
    });
}

/// "Nâng cao" can be edited (app / APK overrides passed to the script). Locked for now: run with the defaults only.
const ADVANCED_EDITABLE: bool = false;
/// The test case file can be changed in "Nâng cao" (path box + "..." file dialog). Locked for now: the default
/// auto-test.yaml is used; "Mặc định" stays usable to drop a file picked on an earlier start.
const TC_FILE_EDITABLE: bool = false;

/// Text in both languages: (Vietnamese, English).
type Text2 = (&'static str, &'static str);

/// An app the test cases use, overridable in "Nâng cao" (auto-test.sh flag; package or package/activity).
struct AppOverride {
    flag: &'static str,
    label: Text2,
    /// what auto-test.sh uses when the field is empty
    default: &'static str,
    /// test family that needs it (None: both)
    family: Option<&'static str>,
    used_by: Text2,
}

/// The same text in both languages (TC ids, names).
const fn same(t: &'static str) -> Text2 {
    (t, t)
}

const APPS: &[AppOverride] = &[
    AppOverride {
        flag: "--map-pkg",
        label: same("Map / Navi"),
        default: "com.autoever.navi",
        family: None,
        used_by: ("hầu hết TC (app phía tài xế)", "most TCs (driver-side app)"),
    },
    AppOverride {
        flag: "--app1",
        label: same("App 1 (media)"),
        default: "W: com.android.car.media, SL: radio / BT music",
        family: None,
        used_by: ("TC bố cục, Window bar, full screen", "layout, Window bar, full screen TCs"),
    },
    AppOverride {
        flag: "--app1-close",
        label: ("App 1 (mở / đóng app)", "App 1 (open / close app)"),
        default: "ai.umos.appmarket/.MainActivity",
        family: None,
        used_by: same("W_1.0.28-31, 34-36, 41-44"),
    },
    AppOverride {
        flag: "--app2",
        label: same("App 2 (radio)"),
        default: "ai.umos.radioapp/ai.umos.mediaapp.main.screen.AutoPlayMediaAppActivity",
        family: None,
        used_by: same("W_1.0.28, 29, 32-36, 39-43, 46-48; SL_1.0.29, 30, 35, 39, 41, 45, 50-52, 55-58"),
    },
    AppOverride {
        flag: "--landscape-app",
        label: ("App chỉ chạy ngang", "Landscape-only app"),
        default: "com.mobis.app.manual / ai.umos.vehiclecontrol",
        family: None,
        used_by: same("W_1.0.1, 12, 17, 18, 21, 24, 25, 32-36, 38, 46, 47; SL_1.0.15, 20, 27, 33-37, 46, 55, 56"),
    },
    AppOverride {
        flag: "--camera",
        label: same("Camera"),
        default: "com.lge.app.car.camerahmi/.CameraAppActivity",
        family: None,
        used_by: same("W_1.0.41-43, SL_1.0.38-43"),
    },
    AppOverride { flag: "--phone", label: same("Phone"), default: "com.mobis.app.phone", family: Some("SL"), used_by: same("SL_1.0.59") },
    AppOverride {
        flag: "--vehicle-control",
        label: same("Vehicle control"),
        default: "ai.umos.vehiclecontrol",
        family: Some("SL"),
        used_by: same("SL_1.0.59"),
    },
    AppOverride {
        flag: "--bt-music",
        label: same("Bluetooth music"),
        default: "com.hmg.app.car.btaudio/.MainActivity",
        family: Some("W"),
        used_by: same("W_1.0.46"),
    },
    AppOverride {
        flag: "--call",
        label: same("Call"),
        default: "com.hmg.app.car.btphonehmi/.MainActivity",
        family: Some("W"),
        used_by: same("W_1.0.46, W_1.0.47"),
    },
    AppOverride {
        flag: "--manual",
        label: same("Manual"),
        default: "com.lge.app.car.manualhmi/.presentation.activities.MainActivity",
        family: Some("W"),
        used_by: same("W_1.0.46"),
    },
    AppOverride {
        flag: "--gleo",
        label: same("Gleo"),
        default: "ai.umos.ambientai/.GenesisLauncherAlias",
        family: Some("W"),
        used_by: same("W_1.0.47"),
    },
];

/// Height of a button / combo box. Set it as `interact_size.y` of a grid that has `row_label`s: a grid cell is that
/// tall, and a combo box centers itself in the cell, so label and combo box then share one center line.
fn row_height(ui: &egui::Ui) -> f32 {
    (ui.text_style_height(&egui::TextStyle::Button) + 2.0 * ui.spacing().button_padding.y).max(ui.spacing().interact_size.y)
}

/// Label for a grid row next to a button / combo box / text field: the text sits in the middle of a box as tall as
/// those (a plain label stays at the top of its row).
fn row_label(ui: &mut egui::Ui, text: &str) -> egui::Response {
    let h = row_height(ui);
    let galley = egui::WidgetText::from(text).into_galley(
        ui,
        Some(egui::TextWrapMode::Extend),
        f32::INFINITY,
        egui::TextStyle::Body,
    );
    let (rect, response) = ui.allocate_exact_size(egui::vec2(galley.size().x, h), egui::Sense::hover());
    response.widget_info(|| egui::WidgetInfo::labeled(egui::WidgetType::Label, ui.is_enabled(), text));
    let pos = egui::pos2(rect.left(), rect.center().y - galley.size().y / 2.0);
    ui.painter().galley(pos, galley, ui.visuals().text_color());
    response
}

/// Single-line text field as tall as a button, so a field and the button next to it line up.
fn text_field<'t>(ui: &egui::Ui, text: &'t mut String) -> egui::TextEdit<'t> {
    let button_h = ui.text_style_height(&egui::TextStyle::Button) + 2.0 * ui.spacing().button_padding.y;
    egui::TextEdit::singleline(text)
        .margin(egui::Margin::symmetric(8, 0))
        .min_size(egui::vec2(0.0, button_h))
        .vertical_align(egui::Align::Center)
}

/// Line between two sections of the side panel, with space around it.
fn section_break(ui: &mut egui::Ui) {
    ui.add_space(12.0);
    ui.separator();
    ui.add_space(12.0);
}

const ACCENT: Color32 = Color32::from_rgb(45, 110, 200);

/// Button of a dialog: generous padding and a minimum size; the primary one is filled with the accent colour.
fn dialog_button(ui: &mut egui::Ui, text: &str, primary: bool, enabled: bool) -> egui::Response {
    let label = if primary { bold(text).color(Color32::WHITE) } else { bold(text) };
    let mut button = egui::Button::new(label).min_size(egui::vec2(150.0, 42.0)).corner_radius(6);
    if primary {
        button = button.fill(ACCENT);
    }
    ui.scope(|ui| {
        ui.spacing_mut().button_padding = egui::vec2(22.0, 10.0);
        ui.add_enabled(enabled, button)
    })
    .inner
}
