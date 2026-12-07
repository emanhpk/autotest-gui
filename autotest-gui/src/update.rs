//! The only place where the state changes: `update(model, msg)` applies one message and returns what the outside
//! world must do (`Effect`s, carried out by `services`). No process, thread, file or egui call here, so every rule
//! of the app can be unit-tested.

use std::path::{Path, PathBuf};

use crate::config::{ADVANCED_EDITABLE, APPS};
use crate::events::{self, Event};
use crate::i18n::{self, tr, trf};
use crate::model::{ActiveRun, Model, RootMode, Status, Tc};
use crate::msg::{Effect, Msg, Pick};
use crate::runner;

pub fn update(m: &mut Model, msg: Msg) -> Vec<Effect> {
    let mut fx = Vec::new();
    match msg {
        // ------------------------------------------------------------ language
        Msg::PickLanguage(lang) => {
            // texts made by background work (computer check, adb errors) are made again in the new language
            i18n::set(lang);
            fx.push(Effect::SaveLanguage(lang));
            m.lang_pending = false;
            if !m.setup.busy {
                fx.push(detect_setup(m));
            }
            if !m.running() && !m.devices.refreshing {
                fx.push(list_devices(m));
            }
        }

        // ------------------------------------------------------------ devices
        Msg::RefreshDevices => {
            if !m.running() && !m.devices.refreshing {
                fx.push(list_devices(m));
            }
        }
        Msg::SelectDevice(serial) => {
            if !m.running() {
                fx.push(select_device(m, serial));
            }
        }
        Msg::DevicesListed(res) => {
            m.devices.refreshing = false;
            match res {
                Ok(list) => {
                    m.devices.error = None;
                    m.devices.list = list;
                    if m.devices.selected().is_none() {
                        m.devices.serial.clear();
                        m.devices.product = None;
                        // a single usable device is picked by itself
                        let usable: Vec<_> = m.devices.list.iter().filter(|d| d.state == "device").collect();
                        if usable.len() == 1 {
                            let serial = usable[0].serial.clone();
                            fx.push(select_device(m, serial));
                        }
                    }
                }
                Err(e) => {
                    m.devices.list.clear();
                    m.devices.error = Some(e);
                }
            }
        }
        Msg::ProductRead { serial, product } => {
            if serial == m.devices.serial {
                m.devices.reading_product = false;
                m.devices.product = product;
                // only the device's own test family is shown: drop the other family from the selection, and select
                // the whole family until the user picks test cases by hand
                if let (Some(fam), false) = (m.device_family(), m.running()) {
                    let auto = !m.selection_touched;
                    for tc in &mut m.tcs {
                        if tc.family != fam {
                            tc.selected = false;
                        } else if auto {
                            tc.selected = true;
                        }
                    }
                }
            }
        }

        // ------------------------------------------------------------ options
        Msg::SetVideo(v) => m.options.video = v,
        Msg::SetRootMode(r) => m.options.root_mode = r,
        Msg::SetOutDir(d) => m.options.out_dir = d,
        Msg::SetAppValue(i, v) => {
            if let Some(slot) = m.options.app_values.get_mut(i) {
                *slot = v;
            }
        }
        Msg::SetGuideApk(p) => m.options.guide_apk = p,
        Msg::SetMap3pApk(p) => m.options.map3p_apk = p,
        Msg::EditTcFile(p) => m.options.tc_file = p,
        Msg::ApplyTcFile(p) => {
            let picked = p.trim().to_owned();
            m.options.tc_file = picked.clone();
            fx.push(Effect::SaveTcFile(picked.clone()));
            if picked.is_empty() {
                let lists = m.assets.as_ref().map(|a| (a.tcs_w.clone(), a.tcs_sl.clone())).map_err(Clone::clone);
                set_tc_lists(m, lists);
            } else {
                fx.push(Effect::LoadTcList(PathBuf::from(picked)));
            }
        }
        Msg::TcListLoaded(lists) => set_tc_lists(m, lists),

        // ------------------------------------------------------------ test case selection
        Msg::ToggleTc(i) => {
            if let (Some(tc), false) = (m.tcs.get_mut(i), m.run.active.is_some()) {
                tc.selected = !tc.selected;
                m.selection_touched = true;
            }
        }
        Msg::PickTcs { family, pick } => {
            if !m.running() {
                for tc in m.tcs.iter_mut().filter(|t| t.family == family) {
                    tc.selected = match pick {
                        Pick::All => true,
                        Pick::None => false,
                        Pick::Failed => matches!(tc.status, Status::Fail | Status::Blocked),
                    };
                }
                m.selection_touched = true;
            }
        }

        // ------------------------------------------------------------ running the script
        Msg::Start { check_only } => fx.extend(start(m, check_only)),
        Msg::TogglePause => {
            if let Some(run) = &mut m.run.active {
                if !run.stopping {
                    run.paused = !run.paused;
                    fx.push(Effect::PauseScript(run.paused));
                    let line = if run.paused { tr("update.gui_paused") } else { tr("update.gui_resumed") };
                    m.run.push_line(line.into());
                }
            }
        }
        Msg::ForceStop => {
            if let Some(run) = &mut m.run.active {
                if !run.stopping {
                    run.stopping = true;
                    run.paused = false;
                    let (bash, script, args) = run.restore.clone();
                    fx.push(Effect::ForceStop { bash, script, args, cwd: run.cwd.clone() });
                    m.run.push_line(tr("update.gui_force_stop").into());
                }
            }
        }
        Msg::ScriptLine(line) => match events::parse(&line) {
            Some(ev) => handle_event(m, ev),
            // an event line the GUI does not know (another script version): not shown either
            None if events::is_event_line(&line) => {}
            None => m.run.push_line(line),
        },
        Msg::ScriptFailed(e) => {
            m.run.push_line(e);
            m.run.active = None;
            reset_pending(m);
        }
        Msg::ScriptFinished(code) => finish(m, code),

        // ------------------------------------------------------------ log
        Msg::SetAutoScroll(on) => m.run.auto_scroll = on,
        Msg::SetOnlyProblems(on) => m.run.only_problems = on,
        Msg::CopyLog => fx.push(Effect::CopyText(m.run.log.iter().map(|(l, _)| l.as_str()).collect::<Vec<_>>().join("\n"))),
        Msg::ClearLog => {
            if !m.running() {
                m.run.log.clear();
            }
        }
        Msg::OpenPath(p) => fx.push(Effect::Open(p)),

        // ------------------------------------------------------------ computer setup
        Msg::OpenSetup => {
            m.setup.open = true;
            if !m.setup.busy {
                fx.push(detect_setup(m));
            }
        }
        Msg::CloseSetup => {
            // closes only when nothing required is missing
            if !m.setup.blocking() && !m.setup.busy {
                m.setup.open = false;
            }
        }
        Msg::ToggleSetupTool(t) => {
            if !m.setup.busy {
                match m.setup.selected.iter().position(|s| *s == t) {
                    Some(i) => {
                        m.setup.selected.remove(i);
                    }
                    None => m.setup.selected.push(t),
                }
            }
        }
        Msg::InstallSetup => {
            if !m.setup.busy && !m.setup.selected.is_empty() {
                m.setup.busy = true;
                m.setup.done = false;
                m.setup.log.clear();
                fx.push(Effect::Install(m.setup.selected.clone()));
            }
        }
        Msg::SetupLog(l) => m.setup.log.push(l),
        Msg::SetupDetected(reqs) => setup_result(m, reqs, false, &mut fx),
        Msg::SetupInstalled(reqs) => setup_result(m, reqs, true, &mut fx),
        Msg::SetupGone => m.setup.busy = false,
        Msg::Quit => fx.push(Effect::CloseWindow),
    }
    fx
}

fn list_devices(m: &mut Model) -> Effect {
    m.devices.refreshing = true;
    Effect::ListDevices
}

fn select_device(m: &mut Model, serial: String) -> Effect {
    m.devices.serial = serial.clone();
    m.devices.product = None;
    m.devices.reading_product = true;
    Effect::ReadProduct(serial)
}

/// (`busy` is for installs only: the dialog keeps its buttons while the computer is checked again)
fn detect_setup(_m: &mut Model) -> Effect {
    Effect::DetectSetup
}

/// New test case lists from the test case file (keeps the selection of the TCs still there).
fn set_tc_lists(m: &mut Model, lists: Result<(Vec<String>, Vec<String>), String>) {
    match lists {
        Ok((w, sl)) => {
            m.options.tc_file_error = None;
            let fam = m.device_family();
            let auto = !m.selection_touched;
            let old = std::mem::take(&mut m.tcs);
            for (family, ids) in [("W", w), ("SL", sl)] {
                for id in ids {
                    let selected = old.iter().find(|t| t.id == id).map_or(auto && fam == Some(family), |t| t.selected);
                    m.tcs.push(Tc::new(id, family, selected));
                }
            }
        }
        Err(e) => m.options.tc_file_error = Some(e),
    }
}

fn setup_result(m: &mut Model, reqs: Vec<crate::setup::Req>, after_install: bool, fx: &mut Vec<Effect>) {
    m.setup.busy = false;
    m.setup.reqs = reqs;
    // pre-ticked: missing required components; optional ones only when the user ticks them
    m.setup.selected = m.setup.reqs.iter().filter(|r| !r.ok && r.installable() && r.tool.required()).map(|r| r.tool).collect();
    // open by itself when something required is missing, or right after an install to show the outcome
    if after_install {
        m.setup.done = true;
        m.setup.open = true;
        m.bash = runner::find_bash();
        if !m.devices.refreshing {
            fx.push(list_devices(m));
        }
    } else if m.setup.missing_required() > 0 {
        m.setup.open = true;
    }
}

/// Arguments of auto-test.sh for a run (check_only: --check) with the current options.
pub fn script_args(m: &Model, check_only: bool, tc_file: &Path, stop_file: &Path) -> Vec<String> {
    let mut args: Vec<String> = Vec::new();
    if check_only {
        args.push("--check".into());
    } else {
        args.extend(m.selected_tcs().map(|t| t.id.clone()));
    }
    if !m.devices.serial.is_empty() {
        args.extend(["-s".into(), m.devices.serial.clone()]);
    }
    args.extend(["--video".into(), m.options.video.into()]);
    match m.options.root_mode {
        RootMode::Auto => {}
        RootMode::Always => args.push("--adb-root".into()),
        RootMode::Never => args.push("--no-adb-root".into()),
    }
    // "Advanced" is locked for now: the script uses its defaults / what it finds on the device
    if ADVANCED_EDITABLE {
        for (app, value) in APPS.iter().zip(&m.options.app_values) {
            if !value.trim().is_empty() {
                args.extend([app.flag.to_owned(), value.trim().to_owned()]);
            }
        }
        for (flag, apk) in [("--apk", &m.options.guide_apk), ("--map3p-apk", &m.options.map3p_apk)] {
            if !apk.trim().is_empty() {
                args.extend([flag.to_owned(), runner::bash_path(Path::new(apk.trim()))]);
            }
        }
    }
    args.extend(["--tc-file".into(), runner::bash_path(tc_file)]);
    args.extend(["--stop-file".into(), runner::bash_path(stop_file)]);
    args.extend(["--pause-file".into(), runner::bash_path(&pause_file(stop_file))]);
    // the log and the step results in the app's language
    args.extend(["--lang".into(), crate::i18n::current().code().into()]);
    args.push("--events".into());
    args
}

/// The script's --pause-file: next to its --stop-file.
pub fn pause_file(stop_file: &Path) -> PathBuf {
    let mut name = stop_file.as_os_str().to_owned();
    name.push("-pause");
    PathBuf::from(name)
}

/// Arguments of `auto-test.sh --restore` (Force stop): the same device, language and stop file (its saved settings).
pub fn restore_args(m: &Model, stop_file: &Path) -> Vec<String> {
    let mut args: Vec<String> = vec!["--restore".into()];
    if !m.devices.serial.is_empty() {
        args.extend(["-s".into(), m.devices.serial.clone()]);
    }
    args.extend(["--lang".into(), crate::i18n::current().code().into()]);
    args.extend(["--stop-file".into(), runner::bash_path(stop_file)]);
    args
}

fn start(m: &mut Model, check_only: bool) -> Vec<Effect> {
    if m.running() {
        return Vec::new();
    }
    let (Some(bash), Ok(assets)) = (m.bash.clone(), &m.assets) else { return Vec::new() };
    let script = assets.script.clone();
    let Some(tc_file) = m.tc_file_path() else { return Vec::new() };
    let cwd = PathBuf::from(m.options.out_dir.trim());
    let stop_file = std::env::temp_dir().join(format!("autotest-gui-stop-{}", std::process::id()));
    let args = script_args(m, check_only, &tc_file, &stop_file);

    m.run.log.clear();
    m.run.result = None;
    m.run.result_dir = None;
    for tc in &mut m.tcs {
        tc.steps.clear();
        tc.status = if !check_only && tc.selected { Status::Pending } else { Status::Idle };
    }
    m.run.push_line(format!(
        "$ {} {} {}",
        bash.display(),
        script.display(),
        args.iter().map(|a| if a.contains(' ') { format!("'{a}'") } else { a.clone() }).collect::<Vec<_>>().join(" ")
    ));
    let restore = (bash.clone(), script.clone(), restore_args(m, &stop_file));
    m.run.active = Some(ActiveRun { cwd: cwd.clone(), check_only, stopping: false, paused: false, restore, current: None });
    vec![Effect::RunScript { bash, script, args, cwd, stop_file }]
}

/// The status of the test case that was running, from its steps.
fn close_current(m: &mut Model) {
    if let Some(prev) = m.run.active.as_mut().and_then(|r| r.current.take()) {
        let s = m.tcs[prev].status_from_steps();
        m.tcs[prev].status = s;
    }
}

fn handle_event(m: &mut Model, ev: Event) {
    let Some(run) = &m.run.active else { return };
    let cwd = run.cwd.clone();
    match ev {
        Event::TcStart { tc } => {
            close_current(m);
            if let Some(i) = m.tcs.iter().position(|t| t.id == tc) {
                m.tcs[i].status = Status::Running;
                if let Some(run) = &mut m.run.active {
                    run.current = Some(i);
                }
            }
        }
        Event::Step { status, .. } => {
            if let Some(i) = m.run.active.as_ref().and_then(|r| r.current) {
                m.tcs[i].steps.push(Status::from_verdict(status));
            }
        }
        Event::TcEnd { tc, status } => {
            close_current(m);
            if let Some(t) = m.tcs.iter_mut().find(|t| t.id == tc) {
                t.status = Status::from_verdict(status);
            }
        }
        Event::ResultDir { path } => m.run.result_dir = Some(cwd.join(path)),
        Event::RunResult { status, pass, fail, blocked, na, .. } => {
            let text = trf!("update.result_pass_fail_blocked_n", status = status.as_str(), pass = pass, fail = fail, blocked = blocked, na = na);
            m.run.result = Some((text, Status::from_verdict(status)));
        }
        Event::EnvSummary { errors, warnings } => {
            let tone = if errors == 0 { Status::Pass } else { Status::Fail };
            let text = trf!("update.environment_check_errors_warnings", errors = errors, warnings = warnings);
            m.run.result = Some((text, tone));
        }
        Event::Image { .. } => {}
    }
}

fn reset_pending(m: &mut Model) {
    for tc in &mut m.tcs {
        if tc.status == Status::Pending {
            tc.status = Status::Idle;
        }
    }
}

fn finish(m: &mut Model, code: Option<i32>) {
    let Some(run) = m.run.active.take() else { return };
    if let Some(i) = run.current {
        m.tcs[i].status = if run.stopping || code == Some(130) || code.is_none() { Status::Stopped } else { m.tcs[i].status_from_steps() };
    }
    reset_pending(m);
    let (text, tone) = match (run.check_only, code) {
        // Force stop: the code is the one of auto-test.sh --restore
        _ if run.stopping && code == Some(0) => (tr("update.force_stopped_restored").to_owned(), Status::Stopped),
        _ if run.stopping => (tr("update.force_stopped_not_restored").to_owned(), Status::Blocked),
        (_, Some(130)) => (tr("update.stopped_request_vehicle_state_was").to_owned(), Status::Stopped),
        (_, None) => (tr("update.process_was_killed").to_owned(), Status::Blocked),
        (true, Some(0)) => (tr("update.environment_ok_ready_run_tests").to_owned(), Status::Pass),
        (true, Some(_)) => (tr("update.environment_not_ready_fix_l").to_owned(), Status::Fail),
        (false, Some(2)) => (tr("update.invalid_arguments_see_log").to_owned(), Status::Fail),
        (false, Some(3)) => (tr("update.could_not_read_homescreen_layout").to_owned(), Status::Fail),
        (false, Some(4)) => (tr("update.environment_not_ready_fix_l_2").to_owned(), Status::Fail),
        (false, Some(c)) => match m.run.result.take() {
            Some(r) => r,
            None => (trf!("update.script_exited_with_code", c = c), if c == 0 { Status::Pass } else { Status::Fail }),
        },
    };
    // keep the script's own summary line (RESULT / environment counts) next to the outcome
    let detail = m.run.result.take().map(|(t, _)| format!("\n{t}")).unwrap_or_default();
    m.run.result = Some((format!("{text}{detail}"), tone));
    m.run.push_line(trf!("update.gui_finished_exit_code", code = code.map(|c| c.to_string()).unwrap_or_else(|| "-".into())));
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::assets::Assets;
    use crate::runner::Device;

    fn model() -> Model {
        let assets = Assets {
            script: "/s/auto-test.sh".into(),
            embedded: true,
            tc_file: "/s/auto-test.yaml".into(),
            tc_file_embedded: true,
            tcs_w: vec!["W_1.0.1".into(), "W_1.0.2".into()],
            tcs_sl: vec!["SL_1.0.1".into()],
        };
        Model::new(Ok(assets), Some("/bin/bash".into()), false, "/out".into(), String::new())
    }

    fn device(serial: &str, state: &str) -> Device {
        Device { serial: serial.into(), state: state.into(), model: String::new() }
    }

    fn ev(m: &mut Model, json: &str) {
        update(m, Msg::ScriptLine(format!("@event {json}")));
    }

    #[test]
    fn a_single_device_is_picked_and_its_family_selected() {
        let mut m = model();
        assert_eq!(update(&mut m, Msg::RefreshDevices), vec![Effect::ListDevices]);
        let fx = update(&mut m, Msg::DevicesListed(Ok(vec![device("A", "device"), device("B", "unauthorized")])));
        assert_eq!(fx, vec![Effect::ReadProduct("A".into())]);
        update(&mut m, Msg::ProductRead { serial: "A".into(), product: Some("connect_s".into()) });
        assert_eq!(m.device_family(), Some("SL"));
        let selected: Vec<_> = m.selected_tcs().map(|t| t.id.as_str()).collect();
        assert_eq!(selected, vec!["SL_1.0.1"]);
        // a late answer for another device is ignored
        update(&mut m, Msg::ProductRead { serial: "B".into(), product: Some("connect_w".into()) });
        assert_eq!(m.device_family(), Some("SL"));
    }

    #[test]
    fn hand_picked_selection_is_kept() {
        let mut m = model();
        update(&mut m, Msg::ToggleTc(1));
        update(&mut m, Msg::DevicesListed(Ok(vec![device("A", "device")])));
        update(&mut m, Msg::ProductRead { serial: "A".into(), product: Some("connect_w".into()) });
        let selected: Vec<_> = m.selected_tcs().map(|t| t.id.as_str()).collect();
        assert_eq!(selected, vec!["W_1.0.2"]);
    }

    #[test]
    fn log_tags_of_both_languages() {
        use crate::model::LineKind;
        for line in ["[10:00:00]   [LỖI]      x", "[10:00:00]   [ERROR]    x"] {
            assert_eq!(LineKind::of(line), LineKind::Error, "{line}");
        }
        for line in ["[10:00:00]   [CẢNH BÁO] x", "[10:00:00]   [WARNING]  x"] {
            assert_eq!(LineKind::of(line), LineKind::Warning, "{line}");
        }
    }

    #[test]
    fn run_follows_the_script_events() {
        let mut m = model();
        update(&mut m, Msg::DevicesListed(Ok(vec![device("A", "device")])));
        update(&mut m, Msg::ProductRead { serial: "A".into(), product: Some("connect_w".into()) });
        let fx = update(&mut m, Msg::Start { check_only: false });
        let Some(Effect::RunScript { args, cwd, .. }) = fx.first() else { panic!("{fx:?}") };
        assert_eq!(cwd, &PathBuf::from("/out"));
        assert_eq!(&args[..5], ["W_1.0.1", "W_1.0.2", "-s", "A", "--video"]);
        assert_eq!(args.last().map(String::as_str), Some("--events"));
        assert!(args.windows(2).any(|w| w[0] == "--tc-file" && w[1] == "/s/auto-test.yaml"));
        // the script writes the log in the app's language
        assert!(args.windows(2).any(|w| w[0] == "--lang" && w[1] == crate::i18n::current().code()));
        assert_eq!(m.tcs[0].status, Status::Pending);

        update(&mut m, Msg::ScriptLine("[10:00:00] some log".into()));
        ev(&mut m, r#"{"ev":"result_dir","path":"TC_fullscreen_1"}"#);
        ev(&mut m, r#"{"ev":"tc_start","tc":"W_1.0.1"}"#);
        assert_eq!(m.tcs[0].status, Status::Running);
        ev(&mut m, r#"{"ev":"step","tc":"W_1.0.1","step":"Step1","status":"PASS","msg":""}"#);
        ev(&mut m, r#"{"ev":"tc_start","tc":"W_1.0.2"}"#);
        assert_eq!(m.tcs[0].status, Status::Pass);
        ev(&mut m, r#"{"ev":"step","tc":"W_1.0.2","step":"Step1","status":"FAIL","msg":"x"}"#);
        ev(&mut m, r#"{"ev":"tc_end","tc":"W_1.0.1","status":"PASS"}"#);
        ev(&mut m, r#"{"ev":"tc_end","tc":"W_1.0.2","status":"FAIL"}"#);
        ev(&mut m, r#"{"ev":"result","status":"FAIL","pass":"1","fail":"1","blocked":"0","na":"0","report":"r"}"#);
        update(&mut m, Msg::ScriptFinished(Some(1)));

        assert!(!m.running());
        assert_eq!((m.tcs[0].status, m.tcs[1].status), (Status::Pass, Status::Fail));
        assert_eq!(m.run.result_dir, Some(PathBuf::from("/out/TC_fullscreen_1")));
        let (text, tone) = m.run.result.clone().unwrap();
        assert!(text.contains("FAIL=1"), "{text}");
        assert_eq!(tone, Status::Fail);
        // event lines are not shown in the log
        assert!(m.run.log.iter().all(|(l, _)| !l.starts_with("@event")));
        assert!(m.run.log.iter().any(|(l, _)| l == "[10:00:00] some log"));
        // "Failed only" picks the failed one again
        update(&mut m, Msg::PickTcs { family: "W", pick: Pick::Failed });
        assert_eq!(m.selected_tcs().map(|t| t.id.as_str()).collect::<Vec<_>>(), vec!["W_1.0.2"]);
    }

    #[test]
    fn pause_toggles_and_continues() {
        let mut m = model();
        update(&mut m, Msg::ToggleTc(0));
        let fx = update(&mut m, Msg::Start { check_only: false });
        let Some(Effect::RunScript { args, stop_file, .. }) = fx.first() else { panic!("{fx:?}") };
        let pause = runner::bash_path(&pause_file(stop_file));
        assert!(args.windows(2).any(|w| w[0] == "--pause-file" && w[1] == pause));
        assert_eq!(update(&mut m, Msg::TogglePause), vec![Effect::PauseScript(true)]);
        assert!(m.run.active.as_ref().unwrap().paused);
        assert_eq!(update(&mut m, Msg::TogglePause), vec![Effect::PauseScript(false)]);
        assert!(!m.run.active.as_ref().unwrap().paused);
    }

    #[test]
    fn force_stop_kills_then_restores() {
        let mut m = model();
        update(&mut m, Msg::DevicesListed(Ok(vec![device("A", "device")])));
        update(&mut m, Msg::ToggleTc(0));
        update(&mut m, Msg::Start { check_only: false });
        ev(&mut m, r#"{"ev":"tc_start","tc":"W_1.0.1"}"#);
        update(&mut m, Msg::TogglePause);
        let fx = update(&mut m, Msg::ForceStop);
        let [Effect::ForceStop { args, .. }] = &fx[..] else { panic!("{fx:?}") };
        assert_eq!(&args[..3], ["--restore", "-s", "A"]);
        assert!(args.iter().any(|a| a == "--stop-file"));
        assert_eq!(update(&mut m, Msg::ForceStop), vec![], "asked once");
        assert_eq!(update(&mut m, Msg::TogglePause), vec![], "no pause while stopping");
        update(&mut m, Msg::ScriptFinished(Some(0)));
        assert_eq!(m.tcs[0].status, Status::Stopped);
        let (text, tone) = m.run.result.clone().unwrap();
        assert!(text.starts_with(tr("update.force_stopped_restored")), "{text}");
        assert_eq!(tone, Status::Stopped);
    }

    #[test]
    fn force_stop_that_could_not_restore() {
        let mut m = model();
        update(&mut m, Msg::Start { check_only: false });
        update(&mut m, Msg::ForceStop);
        update(&mut m, Msg::ScriptFinished(Some(4)));
        assert_eq!(m.run.result.as_ref().map(|r| r.1), Some(Status::Blocked));
    }

    #[test]
    fn environment_check_outcome() {
        let mut m = model();
        update(&mut m, Msg::Start { check_only: true });
        ev(&mut m, r#"{"ev":"env_summary","errors":"0","warnings":"2"}"#);
        update(&mut m, Msg::ScriptFinished(Some(0)));
        let (text, tone) = m.run.result.clone().unwrap();
        assert_eq!(tone, Status::Pass);
        assert!(text.contains('2'), "{text}");
        assert!(m.tcs.iter().all(|t| t.status == Status::Idle));
    }

    #[test]
    fn a_broken_test_case_file_blocks_the_run() {
        let mut m = model();
        assert_eq!(update(&mut m, Msg::ApplyTcFile(" /x.yaml ".into())), vec![Effect::SaveTcFile("/x.yaml".into()), Effect::LoadTcList("/x.yaml".into())]);
        update(&mut m, Msg::TcListLoaded(Err("bad".into())));
        assert!(!m.ready());
        update(&mut m, Msg::ApplyTcFile(String::new()));
        assert!(m.ready());
        assert_eq!(m.tcs.len(), 3);
    }

    #[test]
    fn setup_dialog_rules() {
        use crate::setup::{Req, Tool};
        let req = |tool, ok| Req { tool, ok, found: String::new(), how: "x".into(), manual: String::new() };
        let mut m = model();
        assert!(m.setup.blocking(), "blocking while not checked yet");
        update(&mut m, Msg::SetupDetected(vec![req(Tool::Bash, true), req(Tool::Pillow, false)]));
        assert!(!m.setup.blocking() && !m.setup.open, "optional components do not open the dialog");
        assert!(m.setup.selected.is_empty(), "optional components are not pre-ticked");
        update(&mut m, Msg::ToggleSetupTool(Tool::Pillow));
        assert_eq!(update(&mut m, Msg::InstallSetup), vec![Effect::Install(vec![Tool::Pillow])]);
        update(&mut m, Msg::SetupDetected(vec![req(Tool::Adb, false)]));
        assert!(m.setup.blocking() && m.setup.open);
        update(&mut m, Msg::CloseSetup);
        assert!(m.setup.open, "cannot be closed while a required component is missing");
    }
}
