//! Linux: packages from the distribution's package manager and the udev rule that lets adb open USB devices, all
//! in one pkexec call (one password prompt); adb / ffmpeg / Pillow fall back to installs that need no root.

use std::process::Stdio;
use std::sync::mpsc::Sender;

use super::common::{install_ffmpeg_static, install_pillow_pip, install_platform_tools, run};
use super::{extend_path, SetupMsg, Tool};
use crate::i18n::tr;
use crate::runner::{command, which};

/// Linux package manager: (name, install command prefix run as root).
pub(super) fn linux_pkg_manager() -> Option<(&'static str, &'static str)> {
    [
        ("apt-get", "DEBIAN_FRONTEND=noninteractive apt-get install -y"),
        ("dnf", "dnf install -y"),
        ("yum", "yum install -y"),
        ("pacman", "pacman -S --noconfirm --needed"),
        ("zypper", "zypper --non-interactive install"),
    ]
    .into_iter()
    .find(|(pm, _)| which(pm).is_some())
}

pub(super) fn linux_package(pm: &str, tool: Tool) -> Option<&'static str> {
    Some(match (tool, pm) {
        (Tool::Bash, _) => "bash",
        (Tool::Adb, "apt-get") => "adb",
        (Tool::Adb, _) => "android-tools",
        (Tool::Python, "pacman") => "python",
        (Tool::Python, _) => "python3",
        (Tool::Pillow, "apt-get") => "python3-pil",
        (Tool::Pillow, "pacman") => "python-pillow",
        (Tool::Pillow, "zypper") => "python3-Pillow",
        (Tool::Pillow, _) => "python3-pillow",
        (Tool::Ffmpeg, "dnf") | (Tool::Ffmpeg, "yum") => "ffmpeg-free",
        (Tool::Ffmpeg, _) => "ffmpeg",
        (Tool::UsbAccess, _) => return None,
    })
}

pub(super) const UDEV_RULE_FILE: &str = "/etc/udev/rules.d/51-autotest-adb.rules";
/// Any vendor's ADB interface (USB class ff / subclass 42 / protocol 01) is opened by the logged-in user.
pub(super) const UDEV_RULE: &str = "SUBSYSTEM==\"usb\", ENV{ID_USB_INTERFACES}==\"*:ff4201:*\", TAG+=\"uaccess\"";

/// A udev rule that opens adb USB devices to the user: ours / android-sdk-platform-tools-common match the adb
/// interface (ff4201); android-udev-rules (51-android.rules) lists USB vendors. Judged by content, not by name:
/// systemd ships 61-persistent-storage-android.rules, which only names eMMC partitions.
pub(super) fn udev_rules_present() -> bool {
    ["/etc/udev/rules.d", "/usr/lib/udev/rules.d", "/lib/udev/rules.d"].iter().any(|d| {
        std::fs::read_dir(d)
            .map(|rd| {
                rd.filter_map(|e| e.ok()).any(|e| {
                    let name = e.file_name().to_string_lossy().to_lowercase();
                    if !name.ends_with(".rules") {
                        return false;
                    }
                    let Ok(text) = std::fs::read_to_string(e.path()) else { return false };
                    let text = text.to_lowercase();
                    text.contains("ff4201")
                        || ((name.contains("android") || name.contains("adb"))
                            && text.contains("usb")
                            && (text.contains("uaccess") || text.contains("mode=")))
                })
            })
            .unwrap_or(false)
    })
}

/// Linux: everything that needs root in ONE pkexec call (one password prompt).
fn install_linux(tools: &[Tool], tx: &Sender<SetupMsg>) -> Result<(), String> {
    let (pm, install) = linux_pkg_manager().ok_or(tr("không nhận ra trình quản lý gói", "unknown package manager"))?;
    let pkgs: Vec<&str> = tools.iter().filter_map(|t| linux_package(pm, *t)).collect();
    let mut script = String::from("set -e\n");
    if !pkgs.is_empty() {
        if pm == "apt-get" {
            script.push_str("apt-get update -q || true\n");
        }
        script.push_str(&format!("{install} {}\n", pkgs.join(" ")));
    }
    if tools.contains(&Tool::UsbAccess) {
        script.push_str(&format!("printf '%s\\n' '{UDEV_RULE}' > {UDEV_RULE_FILE}\n"));
        script.push_str("udevadm control --reload-rules || true\nudevadm trigger || true\n");
    }
    let _ = tx.send(SetupMsg::Log(tr("Linux sẽ hỏi mật khẩu quản trị một lần cho tất cả các bước dưới đây", "Linux asks for the admin password once for all the steps below").into()));
    run(command("pkexec").args(["/bin/sh", "-c", &script]), tx)?;
    if tools.contains(&Tool::UsbAccess) {
        // adb keeps the old (no permission) handle until its server restarts
        let _ = command("adb").arg("kill-server").stdin(Stdio::null()).output();
    }
    Ok(())
}

/// Install on Linux. Root (one pkexec prompt): packages when a package manager exists, the udev rule whenever pkexec
/// exists; the rest (or what the distribution's package could not provide) without root.
pub(super) fn install(tools: &[Tool], tx: &Sender<SetupMsg>, step: &dyn Fn(Tool, Result<(), String>)) {
    let pkexec = which("pkexec").is_some();
    let pm = linux_pkg_manager().map(|(pm, _)| pm);
    // root (one pkexec prompt): packages when a package manager exists, the udev rule whenever pkexec exists
    let (root, user): (Vec<Tool>, Vec<Tool>) = tools.iter().partition(|t| {
        pkexec && (**t == Tool::UsbAccess || pm.is_some_and(|pm| linux_package(pm, **t).is_some()))
    });
    if !root.is_empty() {
        let res = install_linux(&root, tx);
        extend_path();
        for t in &root {
            // the distribution's package failed: fall back to what needs no root
            if *t == Tool::Adb && which("adb").is_none() {
                step(*t, install_platform_tools(tx));
            } else if *t == Tool::Ffmpeg && which("ffmpeg").is_none() {
                step(*t, install_ffmpeg_static(tx));
            } else if *t == Tool::Pillow && res.is_err() {
                step(*t, install_pillow_pip(tx));
            } else {
                step(*t, res.clone());
            }
        }
    }
    for t in user {
        let res = match t {
            Tool::Adb => install_platform_tools(tx),
            Tool::Ffmpeg => install_ffmpeg_static(tx),
            Tool::Pillow => install_pillow_pip(tx),
            _ => Err(tr("cần pkexec để cài", "pkexec is needed to install").into()),
        };
        step(t, res);
    }
}
