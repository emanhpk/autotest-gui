//! Test files shipped with the app: auto-test.sh with its library (lib/), the test case file auto-test.yaml and the
//! two APKs are embedded in the binary and written to a working folder at start-up, so the app is a single file. A
//! copy of auto-test.sh (with its lib/ folder) or auto-test.yaml placed next to the executable takes precedence (lets
//! testers update the script / test cases without rebuilding the app); the test case list shown in the app comes from
//! the YAML that is used.

use std::fs;
use std::path::{Path, PathBuf};

use crate::i18n::trf;

const SCRIPT: &str = include_str!("../../auto-test.sh");
const TC_FILE: &str = include_str!("../../auto-test.yaml");
/// auto-test.sh's library: every file it sources / runs from lib/ (checked by the test below)
const LIB: &[(&str, &str)] = &[
    ("core.sh", include_str!("../../lib/core.sh")),
    ("device.sh", include_str!("../../lib/device.sh")),
    ("gestures.sh", include_str!("../../lib/gestures.sh")),
    ("record.sh", include_str!("../../lib/record.sh")),
    ("results.sh", include_str!("../../lib/results.sh")),
    ("checks.sh", include_str!("../../lib/checks.sh")),
    ("state.sh", include_str!("../../lib/state.sh")),
    ("tc_helpers.sh", include_str!("../../lib/tc_helpers.sh")),
    ("rules.sh", include_str!("../../lib/rules.sh")),
    ("environment.sh", include_str!("../../lib/environment.sh")),
    ("tc_loader.py", include_str!("../../lib/tc_loader.py")),
    ("strings/vi.strings", include_str!("../../lib/strings/vi.strings")),
    ("strings/en.strings", include_str!("../../lib/strings/en.strings")),
];
const GUIDE_APK: &[u8] = include_bytes!("../../TestFullscreen.apk");
const MAP_APK: &[u8] = include_bytes!("../../FakeMap.apk");
const VDC_APK: &[u8] = include_bytes!("../../test_vdc_fullscreen.apk");

pub const SCRIPT_NAME: &str = "auto-test.sh";
pub const TC_FILE_NAME: &str = "auto-test.yaml";

/// Where the script that will be run lives, and whether it is the embedded copy.
pub struct Assets {
    pub script: PathBuf,
    pub embedded: bool,
    /// test case file passed to the script with --tc-file
    pub tc_file: PathBuf,
    pub tc_file_embedded: bool,
    pub tcs_w: Vec<String>,
    pub tcs_sl: Vec<String>,
}

pub fn prepare() -> Result<Assets, String> {
    let exe_dir = std::env::current_exe().ok().and_then(|e| e.parent().map(Path::to_path_buf));
    let local = |name: &str| exe_dir.as_ref().map(|d| d.join(name)).filter(|p| p.is_file());
    let read = |p: &Path| fs::read_to_string(p).map_err(|e| trf!("assets.could_not_read", p = p.display(), e = e));

    let dir = std::env::temp_dir().join("autotest-gui");
    fs::create_dir_all(&dir).map_err(|e| trf!("assets.could_not_create_folder", dir = dir.display(), e = e))?;
    // LF line endings are kept as embedded: bash on Windows (Git Bash) also needs them
    let (script, embedded) = match local(SCRIPT_NAME) {
        Some(p) => (p, false),
        None => {
            write_if_changed(&dir.join(SCRIPT_NAME), SCRIPT.as_bytes())?;
            let lib = dir.join("lib");
            fs::create_dir_all(&lib).map_err(|e| trf!("assets.could_not_create_folder_2", lib = lib.display(), e = e))?;
            for (name, text) in LIB {
                let path = lib.join(name);
                if let Some(parent) = path.parent() {
                    fs::create_dir_all(parent).map_err(|e| trf!("assets.could_not_create_folder_2", lib = parent.display(), e = e))?;
                }
                write_if_changed(&path, text.as_bytes())?;
            }
            write_if_changed(&dir.join("TestFullscreen.apk"), GUIDE_APK)?;
            write_if_changed(&dir.join("FakeMap.apk"), MAP_APK)?;
            write_if_changed(&dir.join("test_vdc_fullscreen.apk"), VDC_APK)?;
            let script = dir.join(SCRIPT_NAME);
            #[cfg(unix)]
            {
                use std::os::unix::fs::PermissionsExt;
                let _ = fs::set_permissions(&script, fs::Permissions::from_mode(0o755));
            }
            (script, true)
        }
    };
    let (tc_file, tc_file_embedded, tc_text) = match local(TC_FILE_NAME) {
        Some(p) => {
            let text = read(&p)?;
            (p, false, text)
        }
        None => {
            write_if_changed(&dir.join(TC_FILE_NAME), TC_FILE.as_bytes())?;
            (dir.join(TC_FILE_NAME), true, TC_FILE.to_owned())
        }
    };
    Ok(Assets { script, embedded, tc_file, tc_file_embedded, tcs_w: tc_list(&tc_text, "W_"), tcs_sl: tc_list(&tc_text, "SL_") })
}

fn write_if_changed(path: &Path, data: &[u8]) -> Result<(), String> {
    if fs::read(path).map(|old| old == data).unwrap_or(false) {
        return Ok(());
    }
    fs::write(path, data).map_err(|e| trf!("assets.could_not_write", path = path.display(), e = e))
}

/// Test case lists (W, SL) of a test case file picked by the user ("Advanced").
pub fn read_tc_list(path: &Path) -> Result<(Vec<String>, Vec<String>), String> {
    let text = fs::read_to_string(path).map_err(|e| trf!("assets.could_not_read_2", path = path.display(), e = e))?;
    let (w, sl) = (tc_list(&text, "W_"), tc_list(&text, "SL_"));
    if w.is_empty() && sl.is_empty() {
        return Err(trf!("assets.has_no_test_case_id", path = path.display()));
    }
    Ok((w, sl))
}

/// Test case ids of one family ("W_" / "SL_") from the `- id: TC_W_1.0.5` lines of the YAML, sorted by number.
/// The script checks the file itself (and stops with "file:line: reason" when it is broken).
fn tc_list(text: &str, family: &str) -> Vec<String> {
    let mut ids: Vec<String> = text
        .lines()
        .filter_map(|l| l.trim_start().strip_prefix('-')?.trim_start().strip_prefix("id:"))
        .map(|v| v.split(" #").next().unwrap_or("").trim().trim_matches(|c: char| c == '\'' || c == '"'))
        .filter_map(|v| v.strip_prefix("TC_"))
        .filter(|id| id.starts_with(family))
        .map(str::to_owned)
        .collect();
    ids.sort_by_key(|id| tc_number(id));
    ids.dedup();
    ids
}

/// Last number of a test case id ("SL_1.0.13" -> 13), used for sorting.
pub fn tc_number(id: &str) -> u32 {
    id.rsplit('.').next().and_then(|n| n.parse().ok()).unwrap_or(0)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn tc_list_from_yaml() {
        let y = "test_cases:\n  - id: TC_W_1.0.10\n    arg: W_1.0.10\n  - id: 'TC_W_1.0.2'  # note\n  - id: TC_SL_1.0.13\n";
        assert_eq!(tc_list(y, "W_"), vec!["W_1.0.2", "W_1.0.10"]);
        assert_eq!(tc_list(y, "SL_"), vec!["SL_1.0.13"]);
    }

    #[test]
    fn every_library_file_is_embedded() {
        // the files auto-test.sh sources ("for lib in core device ...; do") and the YAML loader it runs
        let line = SCRIPT.lines().find(|l| l.starts_with("for lib in ")).expect("library loop in auto-test.sh");
        let mut wanted: Vec<String> = line["for lib in ".len()..].split(';').next().unwrap().split_whitespace().map(|n| format!("{n}.sh")).collect();
        assert!(SCRIPT.contains("lib/tc_loader.py"));
        wanted.push("tc_loader.py".into());
        // and the texts of every language it can speak (--lang)
        assert!(SCRIPT.contains("lib/strings/$MSG_LANG.strings"));
        let mut langs: Vec<String> = fs::read_dir(concat!(env!("CARGO_MANIFEST_DIR"), "/../lib/strings"))
            .unwrap()
            .filter_map(|e| e.ok()?.file_name().into_string().ok())
            .map(|n| format!("strings/{n}"))
            .collect();
        langs.sort_by_key(|n| std::cmp::Reverse(n.clone()));
        wanted.extend(langs);
        let embedded: Vec<String> = LIB.iter().map(|(n, _)| n.to_string()).collect();
        assert_eq!(embedded, wanted);
        let embedded: Vec<String> = embedded.into_iter().filter(|n| !n.starts_with("strings/")).collect();
        // and nothing in lib/ is left out
        let mut on_disk: Vec<String> = fs::read_dir(concat!(env!("CARGO_MANIFEST_DIR"), "/../lib"))
            .unwrap()
            .filter_map(|e| e.ok()?.file_name().into_string().ok())
            .filter(|n| n.ends_with(".sh") || n.ends_with(".py"))
            .collect();
        on_disk.sort();
        let mut sorted = embedded.clone();
        sorted.sort();
        assert_eq!(sorted, on_disk);
    }

    #[test]
    fn embedded_tc_file_lists_every_tc() {
        assert_eq!(tc_list(TC_FILE, "W_").len(), 70);
        assert_eq!(tc_list(TC_FILE, "SL_").len(), 71);
    }
}
