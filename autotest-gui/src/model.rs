//! The state of the app (the "Model" of Model - Message - Update - View).
//!
//! Plain data and read-only queries. It is changed only by `update::update`, drawn by `ui`, and holds no process,
//! channel or egui handle (those live in `services`), so it can be built and checked in unit tests.

use std::path::PathBuf;

use crate::assets::Assets;
use crate::config::APPS;
use crate::events::Verdict;
use crate::runner::{self, Device};
use crate::setup;

#[derive(Clone, Copy, PartialEq, Debug)]
pub enum Status {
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
    pub fn from_verdict(v: Verdict) -> Self {
        match v {
            Verdict::Pass => Status::Pass,
            Verdict::Fail => Status::Fail,
            Verdict::Blocked => Status::Blocked,
            Verdict::NotApplicable => Status::NotApplicable,
        }
    }
}

pub struct Tc {
    pub id: String,
    pub family: &'static str,
    pub selected: bool,
    pub status: Status,
    /// status of each step run so far (the TC's result is derived from them)
    pub steps: Vec<Status>,
}

impl Tc {
    pub fn new(id: String, family: &'static str, selected: bool) -> Self {
        Tc { id, family, selected, status: Status::Idle, steps: Vec::new() }
    }

    /// Overall status from the steps, same rule as auto-test.sh (FAIL > BLOCKED > N/A > PASS).
    pub fn status_from_steps(&self) -> Status {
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

#[derive(Clone, Copy, PartialEq, Debug)]
pub enum RootMode {
    Auto,
    Always,
    Never,
}

/// adb devices and the one picked.
#[derive(Default)]
pub struct Devices {
    pub list: Vec<Device>,
    pub error: Option<String>,
    pub serial: String,
    /// ro.product.name of the picked device
    pub product: Option<String>,
    /// `adb devices` is running
    pub refreshing: bool,
    /// the picked device's product name is being read
    pub reading_product: bool,
}

impl Devices {
    pub fn selected(&self) -> Option<&Device> {
        self.list.iter().find(|d| d.serial == self.serial)
    }
}

/// What the user set for the next run.
pub struct Options {
    pub video: &'static str,
    pub root_mode: RootMode,
    pub out_dir: String,
    /// "Advanced": app overrides, one per row of APPS (empty = found on the device)
    pub app_values: Vec<String>,
    pub guide_apk: String,
    pub map3p_apk: String,
    /// "Advanced": test case file passed with --tc-file (empty = the built-in / next-to-the-app auto-test.yaml)
    pub tc_file: String,
    pub tc_file_error: Option<String>,
}

/// How a log line is shown (classified once, when it arrives).
#[derive(Clone, Copy, PartialEq, Debug)]
pub enum LineKind {
    Error,
    Warning,
    Ok,
    /// section titles, the command line and the GUI's own lines
    Heading,
    NotApplicable,
    Plain,
}

impl LineKind {
    /// From the text of a log line of auto-test.sh (or of the GUI).
    pub fn of(line: &str) -> Self {
        let t = runner::strip_time(line).trim_start();
        // the environment check's tags in both languages of the script (lib/strings/*.strings: env.tag_err / env.tag_warn)
        if t.contains("[LỖI]") || t.contains("[ERROR]") || t.starts_with("=> FAIL") || t.starts_with("RESULT: FAIL") || t.ends_with(": FAIL") {
            LineKind::Error
        } else if t.contains("[CẢNH BÁO]") || t.contains("[WARNING]") || t.starts_with("WARNING") || t.starts_with("=> BLOCKED") || t.ends_with(": BLOCKED") || t.starts_with("RESULT: BLOCKED") {
            LineKind::Warning
        } else if t.contains("[OK]") || t.starts_with("=> PASS") || t.starts_with("RESULT: PASS") || t.ends_with(": PASS") {
            LineKind::Ok
        } else if t.starts_with("====") || t.starts_with("[GUI]") || t.starts_with("$ ") {
            LineKind::Heading
        } else if t.starts_with("=> N/A") {
            LineKind::NotApplicable
        } else {
            LineKind::Plain
        }
    }

    pub fn is_problem(self) -> bool {
        matches!(self, LineKind::Error | LineKind::Warning)
    }
}

/// The script run in progress (its process is held by `services`).
pub struct ActiveRun {
    pub cwd: PathBuf,
    pub check_only: bool,
    /// Force stop pressed: the run was killed and the vehicle state is being given back
    pub stopping: bool,
    /// waiting at the script's next log line (--pause-file)
    pub paused: bool,
    /// how to give the vehicle state back after a force stop: bash, script, its --restore arguments
    pub restore: (PathBuf, PathBuf, Vec<String>),
    /// index in `Model::tcs` of the test case being run
    pub current: Option<usize>,
}

/// The current / last run: log, progress and outcome.
pub struct Run {
    pub active: Option<ActiveRun>,
    pub log: Vec<(String, LineKind)>,
    pub auto_scroll: bool,
    pub only_problems: bool,
    pub result_dir: Option<PathBuf>,
    /// outcome line(s), coloured like a status
    pub result: Option<(String, Status)>,
}

pub const LOG_MAX: usize = 50_000;

impl Run {
    pub fn push_line(&mut self, line: String) {
        let kind = LineKind::of(&line);
        self.log.push((line, kind));
        if self.log.len() > LOG_MAX {
            self.log.drain(..10_000);
        }
    }
}

/// "Computer components": bash, adb, Python... found / missing / being installed.
#[derive(Default)]
pub struct Setup {
    pub reqs: Vec<setup::Req>,
    pub open: bool,
    /// detecting or installing
    pub busy: bool,
    /// an install has finished (its outcome is shown)
    pub done: bool,
    /// components ticked for install
    pub selected: Vec<setup::Tool>,
    pub log: Vec<String>,
}

impl Setup {
    /// The app cannot be used until every required component is present: while detecting, or while something
    /// required is missing, the setup dialog is modal and cannot be dismissed.
    pub fn blocking(&self) -> bool {
        self.reqs.is_empty() || self.reqs.iter().any(|r| !r.ok && r.tool.required())
    }

    pub fn missing_required(&self) -> usize {
        self.reqs.iter().filter(|r| !r.ok && r.tool.required()).count()
    }
}

pub struct Model {
    /// first start: the language is asked before anything else is shown
    pub lang_pending: bool,
    pub assets: Result<Assets, String>,
    pub bash: Option<PathBuf>,
    pub tcs: Vec<Tc>,
    /// the user picked test cases by hand: the selection is no longer changed by itself
    pub selection_touched: bool,
    pub devices: Devices,
    pub options: Options,
    pub run: Run,
    pub setup: Setup,
}

impl Model {
    /// `tc_file`: the test case file remembered from an earlier start (empty: the default one).
    pub fn new(assets: Result<Assets, String>, bash: Option<PathBuf>, lang_pending: bool, out_dir: String, tc_file: String) -> Self {
        let mut tcs = Vec::new();
        if let Ok(a) = &assets {
            for (family, ids) in [("W", &a.tcs_w), ("SL", &a.tcs_sl)] {
                tcs.extend(ids.iter().map(|id| Tc::new(id.clone(), family, false)));
            }
        }
        Model {
            lang_pending,
            assets,
            bash,
            tcs,
            selection_touched: false,
            devices: Devices::default(),
            options: Options {
                video: "fail",
                root_mode: RootMode::Auto,
                out_dir,
                app_values: vec![String::new(); APPS.len()],
                guide_apk: String::new(),
                map3p_apk: String::new(),
                tc_file,
                tc_file_error: None,
            },
            run: Run { active: None, log: Vec::new(), auto_scroll: true, only_problems: false, result_dir: None, result: None },
            setup: Setup::default(),
        }
    }

    pub fn running(&self) -> bool {
        self.run.active.is_some()
    }

    /// Test family ("W" / "SL") of the selected device; None when unknown (no device yet, or not a Connect W/S/L).
    pub fn device_family(&self) -> Option<&'static str> {
        self.devices.product.as_deref().and_then(runner::family_of)
    }

    /// Test cases listed (and run): the device's family, or every family while it is unknown.
    pub fn tc_shown(&self, tc: &Tc) -> bool {
        self.device_family().is_none_or(|f| f == tc.family)
    }

    /// Test cases that "Run" would run.
    pub fn selected_tcs(&self) -> impl Iterator<Item = &Tc> {
        self.tcs.iter().filter(|t| t.selected && self.tc_shown(t))
    }

    /// The test case file the script gets: the one picked in "Advanced", else the default one.
    pub fn tc_file_path(&self) -> Option<PathBuf> {
        let picked = self.options.tc_file.trim();
        if picked.is_empty() {
            self.assets.as_ref().ok().map(|a| a.tc_file.clone())
        } else {
            Some(PathBuf::from(picked))
        }
    }

    /// bash, the script and a readable test case file are there.
    pub fn ready(&self) -> bool {
        self.bash.is_some() && self.assets.is_ok() && self.options.tc_file_error.is_none()
    }

    /// The picked device is connected and usable.
    pub fn device_ok(&self) -> bool {
        self.devices.selected().is_some_and(|d| d.state == "device")
    }
}
