//! Messages (what happened: a click, a script event, a background result) and effects (what `update` asks the
//! outside world to do). The UI and `services` only produce `Msg`s; only `update` turns them into state changes and
//! `Effect`s; only `services` carries the effects out.

use std::path::PathBuf;

use crate::i18n::Lang;
use crate::model::RootMode;
use crate::runner::Device;
use crate::setup;

/// Which test cases of a family a selection button picks.
#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Pick {
    All,
    None,
    /// FAIL / BLOCKED of the last run
    Failed,
}

#[derive(Debug)]
pub enum Msg {
    // ---- user
    PickLanguage(Lang),
    RefreshDevices,
    SelectDevice(String),
    SetVideo(&'static str),
    SetRootMode(RootMode),
    SetOutDir(String),
    SetAppValue(usize, String),
    SetGuideApk(String),
    SetMap3pApk(String),
    /// the test case file box is being edited (applied with ApplyTcFile)
    EditTcFile(String),
    /// use this test case file now ("" = the default one)
    ApplyTcFile(String),
    ToggleTc(usize),
    PickTcs { family: &'static str, pick: Pick },
    Start { check_only: bool },
    /// pause the run after the action in progress / continue it
    TogglePause,
    /// end the run now and give the vehicle state back (auto-test.sh --restore)
    ForceStop,
    SetAutoScroll(bool),
    SetOnlyProblems(bool),
    CopyLog,
    ClearLog,
    OpenPath(PathBuf),
    OpenSetup,
    CloseSetup,
    ToggleSetupTool(setup::Tool),
    InstallSetup,
    Quit,
    // ---- background work (services)
    DevicesListed(Result<Vec<Device>, String>),
    ProductRead { serial: String, product: Option<String> },
    TcListLoaded(Result<(Vec<String>, Vec<String>), String>),
    /// a line of the script's output (log line or event line)
    ScriptLine(String),
    /// the script could not be started
    ScriptFailed(String),
    /// the script has exited and all of its output was read (None: killed)
    ScriptFinished(Option<i32>),
    SetupLog(String),
    SetupDetected(Vec<setup::Req>),
    SetupInstalled(Vec<setup::Req>),
    /// the setup worker ended without a result
    SetupGone,
}

#[derive(Debug, PartialEq)]
pub enum Effect {
    ListDevices,
    ReadProduct(String),
    /// read the test case ids of a test case file
    LoadTcList(PathBuf),
    /// remember the test case file for the next start ("" = the default one)
    SaveTcFile(String),
    SaveLanguage(Lang),
    RunScript { bash: PathBuf, script: PathBuf, args: Vec<String>, cwd: PathBuf, stop_file: PathBuf },
    /// create (true) / remove (false) the script's --pause-file
    PauseScript(bool),
    /// kill the running script, then run `bash script args` (its --restore) as the rest of the run
    ForceStop { bash: PathBuf, script: PathBuf, args: Vec<String>, cwd: PathBuf },
    DetectSetup,
    Install(Vec<setup::Tool>),
    CopyText(String),
    Open(PathBuf),
    CloseWindow,
}
