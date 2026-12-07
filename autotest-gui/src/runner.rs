//! Everything that talks to the outside: finding bash, running auto-test.sh, querying adb, and turning the
//! script's log lines into events for the UI.

use std::io::{BufRead, BufReader, Read};
use std::path::{Path, PathBuf};
use std::process::{Child, Command, Stdio};
use std::sync::mpsc::{channel, Receiver, Sender};
use std::thread;

use crate::i18n::trf;

/// Windows: start child processes without flashing a console window.
pub fn command(program: impl AsRef<std::ffi::OsStr>) -> Command {
    #[allow(unused_mut)]
    let mut cmd = Command::new(program);
    #[cfg(windows)]
    {
        use std::os::windows::process::CommandExt;
        const CREATE_NO_WINDOW: u32 = 0x0800_0000;
        cmd.creation_flags(CREATE_NO_WINDOW);
    }
    cmd
}

// ---------------------------------------------------------------- bash

/// The bash that runs auto-test.sh.
/// - Windows: Git Bash (never C:\Windows\System32\bash.exe: that is WSL, which cannot see USB adb devices).
/// - macOS: a Homebrew bash (bash 5) when installed, otherwise the system bash 3.2.
/// - Linux: bash from PATH.
/// AUTOTEST_BASH overrides the search on every OS.
pub fn find_bash() -> Option<PathBuf> {
    if let Some(p) = std::env::var_os("AUTOTEST_BASH").map(PathBuf::from) {
        if p.is_file() {
            return Some(p);
        }
    }
    let mut candidates: Vec<PathBuf> = Vec::new();
    if cfg!(windows) {
        for var in ["ProgramFiles", "ProgramW6432", "ProgramFiles(x86)"] {
            if let Some(base) = std::env::var_os(var) {
                candidates.push(PathBuf::from(base).join("Git").join("bin").join("bash.exe"));
            }
        }
        if let Some(local) = std::env::var_os("LOCALAPPDATA") {
            candidates.push(PathBuf::from(local).join("Programs").join("Git").join("bin").join("bash.exe"));
        }
        // git.exe on PATH (…\Git\cmd\git.exe) -> …\Git\bin\bash.exe
        if let Some(git) = which("git.exe") {
            if let Some(root) = git.parent().and_then(Path::parent) {
                candidates.push(root.join("bin").join("bash.exe"));
            }
        }
    } else if cfg!(target_os = "macos") {
        candidates.extend(["/opt/homebrew/bin/bash", "/usr/local/bin/bash", "/bin/bash"].map(PathBuf::from));
    } else {
        candidates.extend(which("bash"));
        candidates.extend(["/bin/bash", "/usr/bin/bash"].map(PathBuf::from));
    }
    candidates.into_iter().find(|p| p.is_file())
}

/// First match of an executable name on PATH (".exe" is added on Windows when missing).
pub fn which(name: &str) -> Option<PathBuf> {
    let name = if cfg!(windows) && !name.contains('.') { format!("{name}.exe") } else { name.to_owned() };
    let path = std::env::var_os("PATH")?;
    std::env::split_paths(&path).map(|d| d.join(&name)).find(|p| p.is_file())
}

/// Paths given to bash: Git Bash wants forward slashes.
pub fn bash_path(p: &Path) -> String {
    let s = p.to_string_lossy().into_owned();
    if cfg!(windows) {
        s.replace('\\', "/")
    } else {
        s
    }
}

// ---------------------------------------------------------------- running the script

pub enum Msg {
    Line(String),
}

/// Start `bash auto-test.sh <args>` in `cwd`; stdout and stderr lines arrive on the returned channel.
pub fn spawn(
    bash: &Path,
    script: &Path,
    args: &[String],
    cwd: &Path,
    ctx: &eframe::egui::Context,
) -> std::io::Result<(Child, Receiver<Msg>)> {
    let mut child = command(bash)
        .arg(bash_path(script))
        .args(args)
        .current_dir(cwd)
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .spawn()?;
    let (tx, rx) = channel();
    if let Some(out) = child.stdout.take() {
        pipe(out, tx.clone(), ctx.clone());
    }
    if let Some(err) = child.stderr.take() {
        pipe(err, tx, ctx.clone());
    }
    Ok((child, rx))
}

fn pipe<R: Read + Send + 'static>(reader: R, tx: Sender<Msg>, ctx: eframe::egui::Context) {
    thread::spawn(move || {
        let mut reader = BufReader::new(reader);
        let mut buf = Vec::new();
        loop {
            buf.clear();
            match reader.read_until(b'\n', &mut buf) {
                Ok(0) | Err(_) => break,
                Ok(_) => {
                    let line = String::from_utf8_lossy(&buf).trim_end_matches(['\n', '\r']).to_owned();
                    if tx.send(Msg::Line(line)).is_err() {
                        break;
                    }
                    ctx.request_repaint();
                }
            }
        }
    });
}

// ---------------------------------------------------------------- adb

#[derive(Clone, Debug)]
pub struct Device {
    pub serial: String,
    pub state: String,
    pub model: String,
}

/// `adb devices -l`; Err when adb itself cannot be started.
pub fn adb_devices() -> Result<Vec<Device>, String> {
    let out = command("adb")
        .args(["devices", "-l"])
        .stdin(Stdio::null())
        .output()
        .map_err(|e| trf!("không chạy được adb ({e}) - cài Android Platform-Tools và thêm vào PATH", "could not run adb ({e}) - install Android Platform-Tools and add it to PATH"))?;
    let text = String::from_utf8_lossy(&out.stdout);
    Ok(text
        .lines()
        .skip(1)
        .filter_map(|l| {
            let mut words = l.split_whitespace();
            let serial = words.next()?.to_owned();
            let rest: Vec<&str> = words.collect();
            let state = match rest.first() {
                Some(&"no") => "no permissions".to_owned(),
                Some(s) => (*s).to_owned(),
                None => return None,
            };
            let model = rest.iter().find_map(|w| w.strip_prefix("model:")).unwrap_or("").replace('_', " ");
            Some(Device { serial, state, model })
        })
        .collect())
}

/// ro.product.name of a device ("connect_w", "connect_s", ...).
pub fn adb_product(serial: &str) -> Option<String> {
    let out = command("adb")
        .args(["-s", serial, "shell", "getprop", "ro.product.name"])
        .stdin(Stdio::null())
        .output()
        .ok()?;
    let s = String::from_utf8_lossy(&out.stdout).trim().to_owned();
    (!s.is_empty()).then_some(s)
}

/// Test family of a product name, as auto-test.sh maps it.
pub fn family_of(product: &str) -> Option<&'static str> {
    match product {
        "connect_w" | "connect_wide" | "connect_w_rs4" | "connect_w_rs4_cn" => Some("W"),
        "connect_s" | "connect_s_14" | "connect_l" => Some("SL"),
        _ => None,
    }
}

// ---------------------------------------------------------------- log parsing

/// What a log line of auto-test.sh means for the UI.
#[derive(Debug, PartialEq)]
pub enum Event {
    /// "================ TC_W_1.0.5 ================"
    TcStart(String),
    /// "  => PASS Step1: message"
    Step { status: String, step: String, msg: String },
    /// "TC_W_1.0.5: PASS" (summary)
    TcFinal { tc: String, status: String },
    /// "Thư mục kết quả: ./TC_fullscreen_..."
    ResultDir(String),
    /// "RESULT: PASS   PASS=..."
    Result(String),
    /// "Kết quả kiểm tra môi trường: 0 lỗi, 2 cảnh báo"
    EnvSummary(String),
    /// "  ảnh lỗi: ./TC_fullscreen_.../FAIL_TC_W_1.0.5_Step2.png" (annotated screenshot of the last step)
    Image(String),
    None,
}

/// Log line without its "[hh:mm:ss] " prefix.
pub fn strip_time(line: &str) -> &str {
    let b = line.as_bytes();
    if b.len() >= 11 && b[0] == b'[' && b[9] == b']' && b[10] == b' ' {
        &line[11..]
    } else {
        line
    }
}

pub fn parse(line: &str) -> Event {
    let body = strip_time(line);
    if body.starts_with("================ TC_") {
        let id = body.trim_matches(|c| c == '=' || c == ' ');
        return Event::TcStart(id.trim_start_matches("TC_").to_owned());
    }
    if let Some(rest) = body.trim_start().strip_prefix("=> ") {
        if let Some((status, rest)) = rest.split_once(' ') {
            let (step, msg) = rest.split_once(": ").unwrap_or((rest, ""));
            return Event::Step { status: status.to_owned(), step: step.to_owned(), msg: msg.to_owned() };
        }
    }
    if let Some(rest) = body.strip_prefix("TC_") {
        if let Some((tc, status)) = rest.split_once(": ") {
            if matches!(status, "PASS" | "FAIL" | "BLOCKED" | "N/A") && !tc.contains(' ') {
                return Event::TcFinal { tc: tc.to_owned(), status: status.to_owned() };
            }
        }
    }
    if let Some(dir) = body.strip_prefix("Thư mục kết quả: ") {
        return Event::ResultDir(dir.trim().to_owned());
    }
    if let Some(rest) = body.strip_prefix("RESULT: ") {
        return Event::Result(rest.trim().to_owned());
    }
    if let Some(path) = body.trim_start().strip_prefix("ảnh lỗi: ") {
        return Event::Image(path.trim().to_owned());
    }
    if let Some(rest) = body.strip_prefix("Kết quả kiểm tra môi trường: ") {
        return Event::EnvSummary(rest.trim().to_owned());
    }
    Event::None
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_script_lines() {
        assert_eq!(parse("[18:36:21] ================ TC_SL_1.0.13 ================"), Event::TcStart("SL_1.0.13".into()));
        assert_eq!(
            parse("[18:36:21]   => FAIL Step2: Guide x=0..10, mong đợi phủ vùng S2"),
            Event::Step { status: "FAIL".into(), step: "Step2".into(), msg: "Guide x=0..10, mong đợi phủ vùng S2".into() }
        );
        assert_eq!(
            parse("[18:36:21]   => N/A -: TC dành cho RHD, máy là LHD"),
            Event::Step { status: "N/A".into(), step: "-".into(), msg: "TC dành cho RHD, máy là LHD".into() }
        );
        assert_eq!(parse("[18:40:00] TC_W_1.0.5: BLOCKED"), Event::TcFinal { tc: "W_1.0.5".into(), status: "BLOCKED".into() });
        assert_eq!(parse("  TC_W_1.0.5   Step1    PASS    ok"), Event::None);
        assert_eq!(parse("[18:40:00] Thư mục kết quả: ./TC_fullscreen_1"), Event::ResultDir("./TC_fullscreen_1".into()));
        assert_eq!(parse("[18:40:00] RESULT: PASS   PASS=3"), Event::Result("PASS   PASS=3".into()));
    }
}
