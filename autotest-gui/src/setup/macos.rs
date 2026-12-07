//! macOS: Python from Apple's Command Line Tools (macOS shows its own install dialog), ffmpeg through Homebrew or a
//! static build.

use std::process::Stdio;
use std::sync::mpsc::Sender;

use super::common::{install_ffmpeg_static, run};
use super::{find_python, SetupMsg, Tool};
use crate::i18n::{tr, trf};
use crate::runner::{command, which};

/// Install one tool the macOS way (adb and Pillow are installed the same way on every OS).
pub(super) fn install_tool(t: Tool, tx: &Sender<SetupMsg>) -> Result<(), String> {
    match t {
        Tool::Python => install_python_macos(tx),
        Tool::Ffmpeg => {
            if which("brew").is_some() && run(command("brew").args(["install", "ffmpeg"]), tx).is_ok() {
                Ok(())
            } else {
                install_ffmpeg_static(tx)
            }
        }
        _ => Err(super::not_installable()),
    }
}

fn install_python_macos(tx: &Sender<SetupMsg>) -> Result<(), String> {
    let _ = run(command("xcode-select").arg("--install"), tx);
    let _ = tx.send(SetupMsg::Log(tr("Đang chờ cài Command Line Tools (bấm 'Cài đặt' trong hộp thoại của macOS)...", "Waiting for the Command Line Tools install (click 'Install' in the macOS dialog)...").into()));
    for i in 0..360 {
        // up to 30 minutes
        if command("xcode-select").arg("-p").stdin(Stdio::null()).output().is_ok_and(|o| o.status.success()) && find_python().is_some() {
            return Ok(());
        }
        if i % 12 == 11 {
            let _ = tx.send(SetupMsg::Log(trf!("  vẫn đang chờ ({} phút)...", "  still waiting ({} min)...", (i + 1) / 12)));
        }
        std::thread::sleep(std::time::Duration::from_secs(5));
    }
    Err(tr("hết thời gian chờ Command Line Tools", "timed out waiting for the Command Line Tools").into())
}
