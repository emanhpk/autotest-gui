//! Installs that work the same on every OS and need no admin rights: Google's platform-tools (adb) and a static
//! ffmpeg build into the app's folder, Pillow with pip; and the helpers they share (run, download, extract).

use std::io::{BufRead, BufReader};
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::sync::mpsc::Sender;

use super::{data_dir, extend_path, ffmpeg_dir, find_python, platform_tools_dir, SetupMsg};
use crate::i18n::{tr, trf};
use crate::runner::{command, which};

/// Run a program, streaming its output to the log; Ok when it exits with 0.
pub(super) fn run(cmd: &mut Command, tx: &Sender<SetupMsg>) -> Result<(), String> {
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

pub(super) fn download(url: &str, dest: &Path, tx: &Sender<SetupMsg>) -> Result<(), String> {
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

pub(super) fn unzip(zip: &Path, into: &Path, tx: &Sender<SetupMsg>) -> Result<(), String> {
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

pub(super) fn install_platform_tools(tx: &Sender<SetupMsg>) -> Result<(), String> {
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

pub(super) fn install_pillow_pip(tx: &Sender<SetupMsg>) -> Result<(), String> {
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
pub(super) fn install_ffmpeg_static(tx: &Sender<SetupMsg>) -> Result<(), String> {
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
pub(super) fn untar(archive: &Path, into: &Path, tx: &Sender<SetupMsg>) -> Result<(), String> {
    std::fs::create_dir_all(into).map_err(|e| e.to_string())?;
    if run(command("tar").arg("-xf").arg(archive).arg("-C").arg(into), tx).is_ok() {
        return Ok(());
    }
    let (py, _) = find_python().ok_or(tr("không có tar / Python để giải nén", "no tar / Python to extract the archive"))?;
    run(command(py).args(["-I", "-c", "import sys, tarfile; tarfile.open(sys.argv[1]).extractall(sys.argv[2])"]).arg(archive).arg(into), tx)
}

/// First file called `name` under `dir` (depth-first).
pub(super) fn find_file(dir: &Path, name: &str) -> Option<PathBuf> {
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
