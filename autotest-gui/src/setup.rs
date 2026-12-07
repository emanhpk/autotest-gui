//! First-run setup: find what this computer is missing to run auto-test.sh and install it, asking the OS for the
//! permissions it needs through the OS's own dialogs (Linux: pkexec password prompt, Windows: UAC, macOS: the Apple
//! Command Line Tools installer). Nothing has to be installed by hand.
//!
//! Tools that need no admin rights are put in the app's own folder (adb from Google's platform-tools) and every
//! program the app starts gets them on its PATH (see `extend_path`).

use std::io::{BufRead, BufReader};
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::sync::mpsc::Sender;

use crate::runner::{command, find_bash, which};
use crate::i18n::{tr, trf};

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
    Detected(Vec<Req>),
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

/// Linux package manager: (name, install command prefix run as root).
fn linux_pkg_manager() -> Option<(&'static str, &'static str)> {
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

fn linux_package(pm: &str, tool: Tool) -> Option<&'static str> {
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

const UDEV_RULE_FILE: &str = "/etc/udev/rules.d/51-autotest-adb.rules";
/// Any vendor's ADB interface (USB class ff / subclass 42 / protocol 01) is opened by the logged-in user.
const UDEV_RULE: &str = "SUBSYSTEM==\"usb\", ENV{ID_USB_INTERFACES}==\"*:ff4201:*\", TAG+=\"uaccess\"";

/// A udev rule that opens adb USB devices to the user: ours / android-sdk-platform-tools-common match the adb
/// interface (ff4201); android-udev-rules (51-android.rules) lists USB vendors. Judged by content, not by name:
/// systemd ships 61-persistent-storage-android.rules, which only names eMMC partitions.
fn udev_rules_present() -> bool {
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

fn winget() -> bool {
    cfg!(windows) && which("winget").is_some()
}

/// What this computer has and what the app can install. Slow (runs programs): call it from a thread.
pub fn detect() -> Vec<Req> {
    extend_path();
    let linux_root = cfg!(target_os = "linux") && which("pkexec").is_some() && linux_pkg_manager().is_some();
    let pm_label = linux_pkg_manager().map(|(pm, _)| pm).unwrap_or("");
    let via_pkg = |tool: Tool| {
        if linux_root {
            trf!("{} install {} (hỏi mật khẩu quản trị)", "{} install {} (asks for the admin password)", pm_label, linux_package(pm_label, tool).unwrap_or(""))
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
        let ok = udev_rules_present();
        reqs.push(Req {
            tool: Tool::UsbAccess,
            ok,
            found: if ok { tr("đã có udev rule cho adb", "udev rule for adb present").into() } else { String::new() },
            how: if which("pkexec").is_some() { trf!("ghi {UDEV_RULE_FILE} (hỏi mật khẩu quản trị)", "writes {UDEV_RULE_FILE} (asks for the admin password)") } else { String::new() },
            manual: format!("sudo sh -c 'echo {UDEV_RULE:?} > {UDEV_RULE_FILE} && udevadm control --reload-rules && udevadm trigger'"),
        });
    }
    reqs
}

// ---------------------------------------------------------------- install

/// Run a program, streaming its output to the log; Ok when it exits with 0.
fn run(cmd: &mut Command, tx: &Sender<SetupMsg>) -> Result<(), String> {
    let _ = tx.send(SetupMsg::Log(format!("$ {cmd:?}")));
    let mut child = cmd.stdin(Stdio::null()).stdout(Stdio::piped()).stderr(Stdio::piped()).spawn().map_err(|e| trf!("không chạy được: {e}", "could not run: {e}"))?;
    let err_thread = child.stderr.take().map(|err| {
        let tx = tx.clone();
        std::thread::spawn(move || {
            for line in BufReader::new(err).lines().map_while(Result::ok) {
                let _ = tx.send(SetupMsg::Log(format!("  {line}")));
            }
        })
    });
    if let Some(out) = child.stdout.take() {
        for line in BufReader::new(out).lines().map_while(Result::ok) {
            let _ = tx.send(SetupMsg::Log(format!("  {line}")));
        }
    }
    if let Some(t) = err_thread {
        let _ = t.join();
    }
    let status = child.wait().map_err(|e| e.to_string())?;
    if status.success() {
        Ok(())
    } else {
        Err(trf!("kết thúc với mã {}", "exited with code {}", status.code().map(|c| c.to_string()).unwrap_or_else(|| "-".into())))
    }
}

fn download(url: &str, dest: &Path, tx: &Sender<SetupMsg>) -> Result<(), String> {
    if let Some(parent) = dest.parent() {
        std::fs::create_dir_all(parent).map_err(|e| e.to_string())?;
    }
    let _ = tx.send(SetupMsg::Log(trf!("Tải {url}", "Downloading {url}")));
    if which("curl").is_some() {
        return run(command("curl").args(["-fsSL", "--retry", "2", "-o"]).arg(dest).arg(url), tx);
    }
    if cfg!(windows) {
        let ps = format!("$ProgressPreference='SilentlyContinue'; Invoke-WebRequest -UseBasicParsing -Uri '{url}' -OutFile '{}'", dest.display());
        return run(command("powershell").args(["-NoProfile", "-Command", &ps]), tx);
    }
    Err(tr("không có curl để tải file", "no curl to download the file").into())
}

fn unzip(zip: &Path, into: &Path, tx: &Sender<SetupMsg>) -> Result<(), String> {
    std::fs::create_dir_all(into).map_err(|e| e.to_string())?;
    if cfg!(target_os = "linux") {
        if which("unzip").is_some() {
            return run(command("unzip").args(["-o", "-q"]).arg(zip).arg("-d").arg(into), tx);
        }
        if let Some((py, _)) = find_python() {
            return run(command(py).args(["-m", "zipfile", "-e"]).arg(zip).arg(into), tx);
        }
        return Err(tr("không có unzip để giải nén", "no unzip to extract the archive").into());
    }
    // Windows 10+ and macOS ship bsdtar, which reads zip files
    run(command("tar").arg("-xf").arg(zip).arg("-C").arg(into), tx)
}

fn install_platform_tools(tx: &Sender<SetupMsg>) -> Result<(), String> {
    let os = if cfg!(windows) {
        "windows"
    } else if cfg!(target_os = "macos") {
        "darwin"
    } else {
        "linux"
    };
    let zip = data_dir().join("downloads").join("platform-tools.zip");
    download(&format!("https://dl.google.com/android/repository/platform-tools-latest-{os}.zip"), &zip, tx)?;
    let _ = std::fs::remove_dir_all(platform_tools_dir());
    unzip(&zip, &data_dir(), tx)?; // the zip holds a "platform-tools" folder
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt;
        let _ = std::fs::set_permissions(platform_tools_dir().join("adb"), std::fs::Permissions::from_mode(0o755));
    }
    let _ = std::fs::remove_file(&zip);
    extend_path();
    Ok(())
}

/// Windows: run an installer elevated (UAC prompt) and wait for it.
#[cfg(windows)]
fn run_elevated(exe: &Path, args: &[&str], tx: &Sender<SetupMsg>) -> Result<(), String> {
    let list = args.iter().map(|a| format!("'{a}'")).collect::<Vec<_>>().join(",");
    let ps = format!("$p = Start-Process -FilePath '{}' -ArgumentList {list} -Verb RunAs -Wait -PassThru; exit $p.ExitCode", exe.display());
    run(command("powershell").args(["-NoProfile", "-Command", &ps]), tx)
}

#[cfg(windows)]
fn winget_install(id: &str, extra: &[&str], tx: &Sender<SetupMsg>) -> Result<(), String> {
    let mut cmd = command("winget");
    cmd.args(["install", "-e", "--id", id, "--silent", "--accept-package-agreements", "--accept-source-agreements", "--disable-interactivity"]).args(extra);
    run(&mut cmd, tx)
}

#[cfg(windows)]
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

#[cfg(windows)]
fn install_python_windows(tx: &Sender<SetupMsg>) -> Result<(), String> {
    if winget() && winget_install("Python.Python.3.12", &["--scope", "user"], tx).is_ok() {
        return Ok(());
    }
    let exe = data_dir().join("downloads").join("python-installer.exe");
    download("https://www.python.org/ftp/python/3.12.8/python-3.12.8-amd64.exe", &exe, tx)?;
    run(command(&exe).args(["/quiet", "InstallAllUsers=0", "PrependPath=1", "Include_test=0"]), tx)
}

#[cfg(target_os = "macos")]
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

fn install_pillow_pip(tx: &Sender<SetupMsg>) -> Result<(), String> {
    let (py, _) = find_python().ok_or(tr("chưa có Python", "Python is missing"))?;
    let pip = ["-m", "pip", "install", "--user", "--disable-pip-version-check", "pillow"];
    run(command(&py).args(pip), tx).or_else(|e| {
        // Debian / Ubuntu Python (PEP 668) refuses pip unless told; --user keeps it out of the system's packages
        if cfg!(target_os = "linux") {
            run(command(&py).args(pip).arg("--break-system-packages"), tx)
        } else {
            Err(e)
        }
    })
}

/// ffmpeg from a static build, into the app's folder (no admin rights): BtbN builds for Linux / Windows,
/// martin-riedl.de builds for macOS.
fn install_ffmpeg_static(tx: &Sender<SetupMsg>) -> Result<(), String> {
    let arm = cfg!(target_arch = "aarch64");
    let btbn = "https://github.com/BtbN/FFmpeg-Builds/releases/download/latest/ffmpeg-master-latest";
    let (url, file) = if cfg!(windows) {
        (format!("{btbn}-{}-gpl.zip", if arm { "winarm64" } else { "win64" }), "ffmpeg.zip")
    } else if cfg!(target_os = "macos") {
        (format!("https://ffmpeg.martin-riedl.de/redirect/latest/macos/{}/release/ffmpeg.zip", if arm { "arm64" } else { "amd64" }), "ffmpeg.zip")
    } else {
        (format!("{btbn}-{}-gpl.tar.xz", if arm { "linuxarm64" } else { "linux64" }), "ffmpeg.tar.xz")
    };
    let downloads = data_dir().join("downloads");
    let archive = downloads.join(file);
    let tmp = downloads.join("ffmpeg-extract");
    download(&url, &archive, tx)?;
    let _ = std::fs::remove_dir_all(&tmp);
    let res = (|| {
        if file.ends_with(".zip") {
            unzip(&archive, &tmp, tx)?;
        } else {
            untar(&archive, &tmp, tx)?;
        }
        let exe = if cfg!(windows) { "ffmpeg.exe" } else { "ffmpeg" };
        let found = find_file(&tmp, exe).ok_or(tr("không thấy ffmpeg trong file tải về", "no ffmpeg in the downloaded file"))?;
        let _ = std::fs::remove_dir_all(ffmpeg_dir());
        std::fs::create_dir_all(ffmpeg_dir()).map_err(|e| e.to_string())?;
        std::fs::rename(&found, ffmpeg_dir().join(exe)).map_err(|e| e.to_string())?;
        #[cfg(unix)]
        {
            use std::os::unix::fs::PermissionsExt;
            let _ = std::fs::set_permissions(ffmpeg_dir().join(exe), std::fs::Permissions::from_mode(0o755));
        }
        Ok(())
    })();
    let _ = std::fs::remove_dir_all(&tmp);
    let _ = std::fs::remove_file(&archive);
    extend_path();
    res
}

/// .tar.xz: tar (GNU tar picks the compression itself), else Python's tarfile.
fn untar(archive: &Path, into: &Path, tx: &Sender<SetupMsg>) -> Result<(), String> {
    std::fs::create_dir_all(into).map_err(|e| e.to_string())?;
    if run(command("tar").arg("-xf").arg(archive).arg("-C").arg(into), tx).is_ok() {
        return Ok(());
    }
    let (py, _) = find_python().ok_or(tr("không có tar / Python để giải nén", "no tar / Python to extract the archive"))?;
    run(command(py).args(["-I", "-c", "import sys, tarfile; tarfile.open(sys.argv[1]).extractall(sys.argv[2])"]).arg(archive).arg(into), tx)
}

/// First file called `name` under `dir` (depth-first).
fn find_file(dir: &Path, name: &str) -> Option<PathBuf> {
    for entry in std::fs::read_dir(dir).ok()?.filter_map(|e| e.ok()) {
        let path = entry.path();
        if path.is_dir() {
            if let Some(found) = find_file(&path, name) {
                return Some(found);
            }
        } else if entry.file_name() == name {
            return Some(path);
        }
    }
    None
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
        let pkexec = which("pkexec").is_some();
        let pm = linux_pkg_manager().map(|(pm, _)| pm);
        // root (one pkexec prompt): packages when a package manager exists, the udev rule whenever pkexec exists
        let (root, user): (Vec<Tool>, Vec<Tool>) = tools.iter().partition(|t| {
            pkexec && (**t == Tool::UsbAccess || pm.is_some_and(|pm| linux_package(pm, **t).is_some()))
        });
        if !root.is_empty() {
            let res = install_linux(&root, &tx);
            extend_path();
            for t in &root {
                // the distribution's package failed: fall back to what needs no root
                if *t == Tool::Adb && which("adb").is_none() {
                    step(*t, install_platform_tools(&tx));
                } else if *t == Tool::Ffmpeg && which("ffmpeg").is_none() {
                    step(*t, install_ffmpeg_static(&tx));
                } else if *t == Tool::Pillow && res.is_err() {
                    step(*t, install_pillow_pip(&tx));
                } else {
                    step(*t, res.clone());
                }
            }
        }
        for t in user {
            let res = match t {
                Tool::Adb => install_platform_tools(&tx),
                Tool::Ffmpeg => install_ffmpeg_static(&tx),
                Tool::Pillow => install_pillow_pip(&tx),
                _ => Err(tr("cần pkexec để cài", "pkexec is needed to install").into()),
            };
            step(t, res);
        }
    } else {
        for &t in &[Tool::Bash, Tool::Adb, Tool::Python, Tool::Pillow, Tool::Ffmpeg] {
            if !tools.contains(&t) {
                continue;
            }
            let res = match t {
                Tool::Adb => install_platform_tools(&tx),
                Tool::Pillow => install_pillow_pip(&tx),
                #[cfg(windows)]
                Tool::Bash => install_git_windows(&tx),
                #[cfg(windows)]
                Tool::Python => install_python_windows(&tx),
                #[cfg(windows)]
                Tool::Ffmpeg => {
                    if winget() && winget_install("Gyan.FFmpeg", &[], &tx).is_ok() {
                        // winget's Links folder is added to PATH by extend_path
                        Ok(())
                    } else {
                        install_ffmpeg_static(&tx)
                    }
                }
                #[cfg(target_os = "macos")]
                Tool::Python => install_python_macos(&tx),
                #[cfg(target_os = "macos")]
                Tool::Ffmpeg => {
                    if which("brew").is_some() && run(command("brew").args(["install", "ffmpeg"]), &tx).is_ok() {
                        Ok(())
                    } else {
                        install_ffmpeg_static(&tx)
                    }
                }
                _ => Err(tr("không tự cài được trên hệ điều hành này", "cannot be installed automatically on this OS").into()),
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
