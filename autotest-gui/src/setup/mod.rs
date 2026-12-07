//! First-run setup: find what this computer is missing to run auto-test.sh and install it, asking the OS for the
//! permissions it needs through the OS's own dialogs (Linux: pkexec password prompt, Windows: UAC, macOS: the Apple
//! Command Line Tools installer). Nothing has to be installed by hand.
//!
//! Tools that need no admin rights are put in the app's own folder (adb from Google's platform-tools) and every
//! program the app starts gets them on its PATH (see `extend_path`).
//!
//! Layout: detection and the install order here; `common` (installs that work on every OS without admin rights),
//! `linux`, `windows`, `macos` (what only that OS does). The OS-specific part is picked at compile time.

mod common;
mod linux;
#[cfg(target_os = "macos")]
mod macos;
#[cfg(windows)]
mod windows;

use std::path::PathBuf;
use std::process::{Command, Stdio};
use std::sync::mpsc::Sender;

use crate::i18n::{tr, trf};
use crate::runner::{command, find_bash, which};

/// The tool cannot be installed by the app on this OS.
fn not_installable() -> String {
    tr("không tự cài được trên hệ điều hành này", "cannot be installed automatically on this OS").into()
}

#[cfg(windows)]
use windows::install_tool as os_install;
#[cfg(target_os = "macos")]
use macos::install_tool as os_install;
/// Linux installs everything in `linux::install`; other OSes have no own installs.
#[cfg(not(any(windows, target_os = "macos")))]
fn os_install(_t: Tool, _tx: &Sender<SetupMsg>) -> Result<(), String> {
    Err(not_installable())
}

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum Tool {
    Bash,
    Adb,
    Python,
    Pillow,
    Ffmpeg,
    UsbAccess,
}

impl Tool {
    pub fn name(self) -> &'static str {
        match self {
            Tool::Bash if cfg!(windows) => "Git for Windows (bash)",
            Tool::Bash => "bash",
            Tool::Adb => "adb (Android Platform-Tools)",
            Tool::Python => "Python 3",
            Tool::Pillow => tr("Pillow (thư viện ảnh của Python)", "Pillow (Python imaging library)"),
            Tool::Ffmpeg => "ffmpeg",
            Tool::UsbAccess => tr("Quyền USB cho adb (udev)", "USB access for adb (udev)"),
        }
    }
    pub fn purpose(self) -> &'static str {
        match self {
            Tool::Bash => tr("chạy auto-test.sh", "runs auto-test.sh"),
            Tool::Adb => tr("điều khiển thiết bị", "controls the device"),
            Tool::Python => tr("tìm nút, đọc Toast, cử chỉ 3 ngón, viết report", "finds buttons, reads Toasts, 3-finger gestures, writes the report"),
            Tool::Pillow => tr("vẽ khung + lỗi lên ảnh FAIL", "draws boxes + errors on FAIL screenshots"),
            Tool::Ffmpeg => tr("ghép video TC dài hơn 180s", "joins videos of TCs longer than 180s"),
            Tool::UsbAccess => tr("adb mở được thiết bị USB mà không cần root", "lets adb open USB devices without root"),
        }
    }
    /// Required components: the app does not open until all of them are present. Optional ones (Pillow, ffmpeg for
    /// now: installing them takes long) are listed, never block the app and are installed only when ticked;
    /// auto-test.sh runs without them (no Pillow = FAIL screenshots without boxes / error text, no ffmpeg = videos
    /// over 180 s kept in parts).
    pub fn required(self) -> bool {
        !(PILLOW_FFMPEG_OPTIONAL && matches!(self, Tool::Pillow | Tool::Ffmpeg))
    }
}

/// Pillow and ffmpeg are optional in "Thành phần máy tính" (false: required again, like the other components).
const PILLOW_FFMPEG_OPTIONAL: bool = true;

#[derive(Clone, Debug)]
pub struct Req {
    pub tool: Tool,
    pub ok: bool,
    /// version / path when found
    pub found: String,
    /// how the app installs it, empty when it cannot on this computer
    pub how: String,
    /// what to do by hand when the app cannot install it
    pub manual: String,
}

impl Req {
    pub fn installable(&self) -> bool {
        !self.how.is_empty()
    }
}

pub enum SetupMsg {
    Log(String),
    Installed(Vec<Req>),
}

// ---------------------------------------------------------------- folders + PATH

/// The app's own data folder (holds platform-tools and downloads).
pub fn data_dir() -> PathBuf {
    let base = if cfg!(windows) {
        std::env::var_os("LOCALAPPDATA").map(PathBuf::from)
    } else if cfg!(target_os = "macos") {
        std::env::var_os("HOME").map(|h| PathBuf::from(h).join("Library").join("Application Support"))
    } else {
        std::env::var_os("XDG_DATA_HOME")
            .map(PathBuf::from)
            .or_else(|| std::env::var_os("HOME").map(|h| PathBuf::from(h).join(".local").join("share")))
    };
    base.unwrap_or_else(std::env::temp_dir).join("autotest-gui")
}

fn platform_tools_dir() -> PathBuf {
    data_dir().join("platform-tools")
}

/// Static ffmpeg build downloaded by the app (when no package manager / winget / Homebrew can install one).
fn ffmpeg_dir() -> PathBuf {
    data_dir().join("ffmpeg")
}

/// Put every place where the tools may live on this process's PATH, so the app and everything it starts (bash,
/// adb, python) find them - also right after an install, without restarting the app or logging in again.
/// GUI apps on macOS start with a minimal PATH (/usr/bin:/bin:...), so Homebrew folders are added too.
pub fn extend_path() {
    // put in front: real Python before Windows' Store stubs, Homebrew before the system's old tools
    let mut dirs: Vec<PathBuf> = Vec::new();
    let env_dir = |var: &str, rest: &[&str]| std::env::var_os(var).map(|b| rest.iter().fold(PathBuf::from(b), |p, r| p.join(r)));
    if cfg!(windows) {
        if let Some(programs) = env_dir("LOCALAPPDATA", &["Programs", "Python"]) {
            let mut pys: Vec<PathBuf> = std::fs::read_dir(&programs)
                .map(|rd| rd.filter_map(|e| e.ok().map(|e| e.path())).filter(|p| p.join("python.exe").is_file()).collect())
                .unwrap_or_default();
            pys.sort();
            for p in pys.into_iter().rev() {
                dirs.push(p.join("Scripts"));
                dirs.push(p);
            }
        }
        dirs.extend(env_dir("LOCALAPPDATA", &["Microsoft", "WinGet", "Links"]));
        dirs.extend(env_dir("ProgramFiles", &["Git", "cmd"]));
    } else {
        dirs.extend(["/opt/homebrew/bin", "/usr/local/bin"].map(PathBuf::from));
        dirs.extend(env_dir("HOME", &[".local", "bin"]));
    }
    let current: Vec<PathBuf> = std::env::var_os("PATH").map(|p| std::env::split_paths(&p).collect()).unwrap_or_default();
    let mut new: Vec<PathBuf> = dirs.into_iter().filter(|d| d.is_dir() && !current.contains(d)).collect();
    let n_front = new.len();
    new.extend(current.iter().cloned());
    // at the end: the app's own adb / ffmpeg are only a fallback - ones already installed keep being used
    // (two adb versions on one computer restart each other's server)
    let mut changed = n_front > 0;
    for own in [platform_tools_dir(), ffmpeg_dir()] {
        if own.is_dir() && !current.contains(&own) {
            new.push(own);
            changed = true;
        }
    }
    if !changed {
        return;
    }
    if let Ok(joined) = std::env::join_paths(new) {
        std::env::set_var("PATH", joined);
    }
}

// ---------------------------------------------------------------- detection

/// Python 3.6+ as auto-test.sh will run it ("python3", else "python"); Windows' Store alias stub does not count.
pub fn find_python() -> Option<(PathBuf, String)> {
    for name in ["python3", "python"] {
        let Some(path) = which(name) else { continue };
        let Ok(out) = command(&path).arg("--version").stdin(Stdio::null()).output() else { continue };
        let text = format!("{}{}", String::from_utf8_lossy(&out.stdout), String::from_utf8_lossy(&out.stderr));
        let version = text.trim().to_owned();
        let minor = version.strip_prefix("Python 3.").and_then(|r| r.split('.').next()).and_then(|m| m.parse::<u32>().ok());
        if minor.is_some_and(|m| m >= 6) {
            return Some((path, version));
        }
    }
    None
}

fn first_line(cmd: &mut Command) -> Option<String> {
    let out = cmd.stdin(Stdio::null()).output().ok()?;
    let text = String::from_utf8_lossy(&out.stdout).into_owned() + &String::from_utf8_lossy(&out.stderr);
    text.lines().next().map(|l| l.trim().to_owned())
}

fn winget() -> bool {
    cfg!(windows) && which("winget").is_some()
}

/// What this computer has and what the app can install. Slow (runs programs): call it from a thread.
pub fn detect() -> Vec<Req> {
    extend_path();
    let linux_root = cfg!(target_os = "linux") && which("pkexec").is_some() && linux::linux_pkg_manager().is_some();
    let pm_label = linux::linux_pkg_manager().map(|(pm, _)| pm).unwrap_or("");
    let via_pkg = |tool: Tool| {
        if linux_root {
            trf!("{} install {} (hỏi mật khẩu quản trị)", "{} install {} (asks for the admin password)", pm_label, linux::linux_package(pm_label, tool).unwrap_or(""))
        } else {
            String::new()
        }
    };
    let python = find_python();
    let mut reqs = Vec::new();

    // bash
    let bash = find_bash();
    reqs.push(Req {
        tool: Tool::Bash,
        ok: bash.is_some(),
        found: bash.map(|b| b.display().to_string()).unwrap_or_default(),
        how: if cfg!(windows) {
            if winget() {
                tr("winget Git.Git (Windows hỏi quyền quản trị)", "winget Git.Git (Windows asks for admin rights)").into()
            } else {
                tr("tải bộ cài từ GitHub git-for-windows (Windows hỏi quyền quản trị)", "downloads the installer from GitHub git-for-windows (Windows asks for admin rights)").into()
            }
        } else {
            via_pkg(Tool::Bash)
        },
        manual: tr("cài Git for Windows: https://git-scm.com/download/win", "install Git for Windows: https://git-scm.com/download/win").into(),
    });

    // adb: platform-tools from Google into the app folder works everywhere without admin rights
    let adb = which("adb");
    reqs.push(Req {
        tool: Tool::Adb,
        ok: adb.is_some(),
        found: adb.as_ref().and_then(|a| first_line(command(a).arg("version"))).unwrap_or_default(),
        how: if linux_root { via_pkg(Tool::Adb) } else { tr("tải Platform-Tools chính thức của Google vào thư mục của ứng dụng", "downloads Google's official Platform-Tools into the app folder").into() },
        manual: "https://developer.android.com/tools/releases/platform-tools".into(),
    });

    // python
    reqs.push(Req {
        tool: Tool::Python,
        ok: python.is_some(),
        found: python.as_ref().map(|(p, v)| format!("{v} ({})", p.display())).unwrap_or_default(),
        how: if cfg!(windows) {
            if winget() {
                tr("winget Python 3.12 (cho người dùng hiện tại)", "winget Python 3.12 (for the current user)").into()
            } else {
                tr("tải bộ cài python.org (cho người dùng hiện tại)", "downloads the python.org installer (for the current user)").into()
            }
        } else if cfg!(target_os = "macos") {
            tr("Command Line Tools của Apple (macOS hiện hộp thoại, bấm Cài đặt)", "Apple Command Line Tools (macOS shows a dialog, click Install)").into()
        } else {
            via_pkg(Tool::Python)
        },
        manual: "https://www.python.org/downloads/".into(),
    });

    // Pillow
    let pillow = python.as_ref().is_some_and(|(p, _)| command(p).args(["-c", "import PIL"]).stdin(Stdio::null()).output().is_ok_and(|o| o.status.success()));
    reqs.push(Req {
        tool: Tool::Pillow,
        ok: pillow,
        found: if pillow { tr("có", "installed").into() } else { String::new() },
        how: if cfg!(target_os = "linux") && linux_root { via_pkg(Tool::Pillow) } else { "pip install --user pillow".into() },
        manual: "python -m pip install --user pillow".into(),
    });

    // ffmpeg
    let ffmpeg = which("ffmpeg");
    reqs.push(Req {
        tool: Tool::Ffmpeg,
        ok: ffmpeg.is_some(),
        found: ffmpeg.map(|f| f.display().to_string()).unwrap_or_default(),
        how: if cfg!(windows) && winget() {
            "winget Gyan.FFmpeg".into()
        } else if cfg!(target_os = "macos") && which("brew").is_some() {
            "brew install ffmpeg".into()
        } else if cfg!(target_os = "linux") && linux_root {
            via_pkg(Tool::Ffmpeg)
        } else {
            trf!("tải bản dựng sẵn vào {}", "downloads a prebuilt build into {}", ffmpeg_dir().display())
        },
        manual: "https://ffmpeg.org/download.html".into(),
    });

    // Linux: USB access for adb without root
    if cfg!(target_os = "linux") {
        let ok = linux::udev_rules_present();
        reqs.push(Req {
            tool: Tool::UsbAccess,
            ok,
            found: if ok { tr("đã có udev rule cho adb", "udev rule for adb present").into() } else { String::new() },
            how: if which("pkexec").is_some() { trf!("ghi {} (hỏi mật khẩu quản trị)", "writes {} (asks for the admin password)", linux::UDEV_RULE_FILE) } else { String::new() },
            manual: format!("sudo sh -c 'echo {:?} > {} && udevadm control --reload-rules && udevadm trigger'", linux::UDEV_RULE, linux::UDEV_RULE_FILE),
        });
    }
    reqs
}

/// Install the selected tools, then report the new state. Runs in a background thread.
pub fn install(tools: Vec<Tool>, tx: Sender<SetupMsg>) {
    let log = |s: String| {
        let _ = tx.send(SetupMsg::Log(s));
    };
    let step = |tool: Tool, res: Result<(), String>| match res {
        Ok(()) => log(format!("✓ {}", tool.name())),
        Err(e) => log(format!("✗ {}: {e}", tool.name())),
    };
    if cfg!(target_os = "linux") {
        linux::install(&tools, &tx, &step);
    } else {
        for &t in &[Tool::Bash, Tool::Adb, Tool::Python, Tool::Pillow, Tool::Ffmpeg] {
            if !tools.contains(&t) {
                continue;
            }
            let res = match t {
                Tool::Adb => common::install_platform_tools(&tx),
                Tool::Pillow => common::install_pillow_pip(&tx),
                _ => os_install(t, &tx),
            };
            extend_path();
            step(t, res);
        }
    }
    let after = detect();
    let _ = tx.send(SetupMsg::Installed(after));
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn pillow_and_ffmpeg_listed_but_optional() {
        let tools: Vec<Tool> = detect().iter().map(|r| r.tool).collect();
        for t in [Tool::Python, Tool::Adb, Tool::Pillow, Tool::Ffmpeg] {
            assert!(tools.contains(&t), "{t:?} not listed");
        }
        assert!(Tool::Python.required() && Tool::Adb.required() && Tool::Bash.required());
        assert_eq!(Tool::Pillow.required(), !PILLOW_FFMPEG_OPTIONAL);
        assert_eq!(Tool::Ffmpeg.required(), !PILLOW_FFMPEG_OPTIONAL);
    }
}
