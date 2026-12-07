//! Windows: Git for Windows (bash), Python and ffmpeg through winget, else from their official installers / builds.

use std::path::Path;
use std::sync::mpsc::Sender;

use super::common::{download, install_ffmpeg_static, run};
use super::{data_dir, winget, SetupMsg, Tool};
use crate::i18n::tr;
use crate::runner::command;

/// Install one tool the Windows way (adb and Pillow are installed the same way on every OS).
pub(super) fn install_tool(t: Tool, tx: &Sender<SetupMsg>) -> Result<(), String> {
    match t {
        Tool::Bash => install_git_windows(tx),
        Tool::Python => install_python_windows(tx),
        Tool::Ffmpeg => {
            if winget() && winget_install("Gyan.FFmpeg", &[], tx).is_ok() {
                // winget's Links folder is added to PATH by extend_path
                Ok(())
            } else {
                install_ffmpeg_static(tx)
            }
        }
        _ => Err(super::not_installable()),
    }
}

/// Windows: run an installer elevated (UAC prompt) and wait for it.
fn run_elevated(exe: &Path, args: &[&str], tx: &Sender<SetupMsg>) -> Result<(), String> {
    let list = args.iter().map(|a| format!("'{a}'")).collect::<Vec<_>>().join(",");
    let ps = format!("$p = Start-Process -FilePath '{}' -ArgumentList {list} -Verb RunAs -Wait -PassThru; exit $p.ExitCode", exe.display());
    run(command("powershell").args(["-NoProfile", "-Command", &ps]), tx)
}

fn winget_install(id: &str, extra: &[&str], tx: &Sender<SetupMsg>) -> Result<(), String> {
    let mut cmd = command("winget");
    cmd.args(["install", "-e", "--id", id, "--silent", "--accept-package-agreements", "--accept-source-agreements", "--disable-interactivity"]).args(extra);
    run(&mut cmd, tx)
}

fn install_git_windows(tx: &Sender<SetupMsg>) -> Result<(), String> {
    if winget() {
        return winget_install("Git.Git", &[], tx);
    }
    // latest Git for Windows 64-bit installer from GitHub
    let json = data_dir().join("downloads").join("git-latest.json");
    download("https://api.github.com/repos/git-for-windows/git/releases/latest", &json, tx)?;
    let text = std::fs::read_to_string(&json).map_err(|e| e.to_string())?;
    let url = text
        .split("\"browser_download_url\":")
        .skip(1)
        .filter_map(|s| s.split('"').nth(1))
        .find(|u| u.ends_with("-64-bit.exe") && !u.contains("Portable"))
        .ok_or(tr("không tìm thấy bộ cài Git 64-bit", "64-bit Git installer not found"))?
        .to_owned();
    let exe = data_dir().join("downloads").join("git-installer.exe");
    download(&url, &exe, tx)?;
    run_elevated(&exe, &["/VERYSILENT", "/NORESTART", "/SUPPRESSMSGBOXES"], tx)
}

fn install_python_windows(tx: &Sender<SetupMsg>) -> Result<(), String> {
    if winget() && winget_install("Python.Python.3.12", &["--scope", "user"], tx).is_ok() {
        return Ok(());
    }
    let exe = data_dir().join("downloads").join("python-installer.exe");
    download("https://www.python.org/ftp/python/3.12.8/python-3.12.8-amd64.exe", &exe, tx)?;
    run(command(&exe).args(["/quiet", "InstallAllUsers=0", "PrependPath=1", "Include_test=0"]), tx)
}
