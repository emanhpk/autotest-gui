# HomeScreen AutoTest (GUI)

A desktop app (egui) that runs `auto-test.sh` on **Linux, macOS and Windows** instead of the command line.

- The test logic is still `auto-test.sh` with its library `lib/`; the test cases (list, order, steps, requirements)
  live in `auto-test.yaml`. The app embeds the script + `lib/` + `auto-test.yaml` + `TestFullscreen.apk` +
  `FakeMap.apk`, so a single executable is enough. Put another `auto-test.sh` (together with its `lib/` folder) /
  `auto-test.yaml` next to the executable and the app uses that copy instead (editing the script / test cases needs no
  rebuild); the TC list on screen comes from the YAML file in use, which is passed to the script with `--tc-file`.
- The app follows the script through its machine-readable `--events` output (`@event {json}` lines, see
  `src/events.rs`), not through the text of the log.
- "Advanced" → "Test case file (YAML)": pick another test case file (independent of the app fields; the path box and
  the "..." button are currently locked by `TC_FILE_EDITABLE` in `src/config.rs`); the TC list reloads from that file,
  the choice is remembered for the next launch, and the "Default" button switches back to `auto-test.yaml`.
- Pick an adb device and the TCs: a Connect Wide device shows only the TC_W set, Connect Standard/Lite shows only the
  TC_SL set (other / unrecognized devices show both). Then "Check environment", "Run", watch the live log and the
  result of each TC (click anywhere on a TC row to select / deselect it), and open `report.html` (per-step details,
  failure screenshots).
- "Advanced": every app the TC set uses (Map/Navi, App 1, App 1 open/close, App 2, landscape-only app, Camera; Phone,
  Vehicle control for Connect S/L; Bluetooth music, Call, Manual, Gleo for Connect Wide). Leave a field empty to
  auto-detect it on the device; only the apps of the active TC set are shown. Choosing an APK file is only available
  for the 2 test apps installed on the vehicle: HomeScreen Guide (TestFullscreen.apk) and the 3rd-party Map
  (FakeMap.apk).
- Language: Vietnamese or English. On first launch the app asks for the language before showing the main window; the
  choice is saved (file `language` in the app data folder) and can be changed in the top-right corner. The log, the
  step results and the details in `report.html` follow it too: the app starts `auto-test.sh --lang vi|en` (a run
  already going keeps its language). The texts of the app are not in the code: they are in `strings/vi.strings` and
  `strings/en.strings`, those of the script in `../lib/strings/` (see "Texts" below).
- Single instance: launching the app again brings the open window to the front (lock file `instance.lock` in the app
  data folder; the OS releases it when the app exits, even on a crash). On Linux Wayland (GNOME/KDE) the window is
  only raised when launched from the dock / app menu / file manager (the desktop provides an "activation token");
  when launched from a terminal the desktop does not let the app take focus. Menu shortcut: the file
  `autotest-gui.desktop` (`app_id` = `autotest-gui`) in `~/.local/share/applications`.
- "Pause": the test waits after the action in progress (`--pause-file`); the button becomes "Continue" to go on.
- "Force stop": the run ends right away (the process is killed), then `auto-test.sh --restore` hands gear P /
  safety mode / dev mode / the stay-awake setting back to the vehicle. Closing the window during a run stops it
  after the current step and restores the vehicle the same way (`--stop-file`, works on Windows too).

## First launch: installing whatever the computer is missing

The app checks the computer; if something is missing it shows a dialog listing it, and **Install** installs it. When a
step needs administrator rights, the OS shows its own permission prompt - just accept it.
While a **required** component is missing the dialog cannot be closed (no close button, Esc / clicking outside does
nothing, the rest of the app is locked): only **Install** or **Quit app** are available (if a component cannot be
installed automatically on a machine, its row explains how to install it manually; reopen the app afterwards). Reopen
the dialog at any time with the **Computer components** button in the top bar.

| | Linux | macOS | Windows |
|---|---|---|---|
| Permission | 1 password prompt (pkexec) for everything | none (Python: Apple's installer dialog) | UAC |
| bash | preinstalled | preinstalled | Git for Windows: winget, otherwise the GitHub installer |
| adb | package manager (apt/dnf/pacman/zypper) | Google Platform-Tools | Google Platform-Tools |
| Python 3 | package manager | Apple Command Line Tools | winget, otherwise the python.org installer (current user) |
| Pillow (optional) | package manager, otherwise pip --user | pip --user | pip --user |
| ffmpeg (optional) | package manager, otherwise a prebuilt binary (BtbN) | Homebrew, otherwise a prebuilt binary (martin-riedl.de) | winget, otherwise a prebuilt binary (BtbN) |
| USB permission for adb | udev rule `/etc/udev/rules.d/51-autotest-adb.rules` | - | - |

Platform-Tools and the prebuilt ffmpeg are placed in the app data folder (`~/.local/share/autotest-gui`,
`~/Library/Application Support/autotest-gui`, `%LOCALAPPDATA%\autotest-gui`) and are only used when the computer has
no other adb / ffmpeg. The environment variable `AUTOTEST_BASH` selects a different bash if needed.

Pillow and ffmpeg are currently **optional** components in "Computer components" (they take long to install;
`PILLOW_FFMPEG_OPTIONAL` in `src/setup.rs`): they are still listed, a missing one is shown as "not installed - can be
skipped", it does not block the app, and it is only installed when its "install" box is ticked. Tests still run
without them. To install them manually: Ubuntu `sudo apt install -y python3-pil ffmpeg`, macOS
`python3 -m pip install --user pillow` + `brew install ffmpeg`, Windows `python -m pip install --user pillow` +
`winget install -e --id Gyan.FFmpeg`.

What no app can do for you: tap "Allow USB debugging" on the device the first time; on Windows, the device's USB
driver (if Windows does not detect it automatically).

## Code layout

One-way data flow (Model - Message - Update - View):

| Module | Role |
|---|---|
| `src/model.rs` | The state of the app: plain data and read-only queries |
| `src/ui/` | Draws the model (`top_bar`, `side_panel`, `tc_panel`, `log_panel`, `setup_window`, `language`) and returns what the user did as `Msg`s; `style` / `widgets` hold the look and shared widgets |
| `src/msg.rs` | `Msg` (a click, a script event, a background result) and `Effect` (what has to be done outside) |
| `src/update.rs` | The only place the state changes: `update(model, msg)` returns the effects. Unit-tested |
| `src/services.rs` | Carries out the effects (script process, adb, installer, files, clipboard) and turns their results into `Msg`s |
| `src/runner.rs`, `src/events.rs` | bash / adb processes; the script's `--events` contract |
| `src/setup/` | "Computer components": detection and install order in `mod.rs`, installs shared by every OS in `common.rs`, the OS-specific ones in `linux.rs` / `windows.rs` / `macos.rs` |
| `src/assets.rs`, `src/config.rs`, `src/i18n.rs`, `src/instance.rs`, `src/selftest.rs` | Embedded files, fixed settings, languages, single instance, screenshot self-check |
| `strings/vi.strings`, `strings/en.strings` | Every text of the app, one file per language (see "Texts") |

Tests: `cargo test` (GUI rules, event parsing, embedded files, text files) and `../tests/script-tests.sh` (the script
without a device).

### Texts

Each language has a raw text file in `strings/`, built into the app. One line per text, grouped by the module that
shows it:

```
# comment
side_panel.used_by = {flag}\nUsed by: {tcs}
```

- The code names a text by its key: `tr("side_panel.open_report_html")`, or `trf!("side_panel.used_by", flag = ...,
  tcs = ...)` for a text with `{name}` placeholders. `{{` / `}}` give `{` / `}`.
- In a text: `\n` new line, `\t` tab, `\s` a space (for a space at the start / end), `\\` a backslash.
- Both files must have the same keys and, per key, the same placeholders; every key used in the code must exist and
  every key in the files must be used. `cargo test` checks all of this.
- A key missing in the current language falls back to the other language, then to the key itself.
- To fix a wording without rebuilding, put an edited copy in a `strings` folder next to the app
  (`strings/en.strings`); it replaces the built-in file (ignored if it does not parse).
- Adding a language: a new `strings/<code>.strings`, plus the `Lang` entry and `BUILT_IN` in `src/i18n.rs`.
- The script (`auto-test.sh`) has its own texts in `../lib/strings/<code>.strings`, same format, embedded in the app
  with the rest of `lib/` (see `../lib/README.md`).

## Build

Requires Rust (https://rustup.rs). On Linux a C compiler is also needed: `sudo apt install build-essential`.

```bash
cd autotest-gui
cargo build --release
# executable: target/release/autotest-gui  (Windows: autotest-gui.exe)
```

Building for all 3 operating systems: push the `AutoTest/` folder to GitHub and run the workflow
`.github/workflows/autotest-gui.yml` (Actions tab) - each OS's executable is in the run's Artifacts section.

macOS: the workflow produces the installer `HomeScreen-AutoTest-macOS-<version>.dmg` (artifact `autotest-gui-macos`,
one app that runs on both Apple Silicon and Intel, macOS 11+), packaged by `macos/make-app.sh`. Only the `.dmg` needs
to be shared: open it and drag the app into Applications. The app is not signed with an Apple Developer certificate,
so macOS blocks the first launch - how to open it is described in `INSTALL-macOS.txt` inside the `.dmg` (right-click >
Open / "Open Anyway", or `xattr -dr com.apple.quarantine "/Applications/HomeScreen AutoTest.app"`).

## Hands-free UI checks (for developers)

`AUTOTEST_SCREENSHOT=ui.ppm ./autotest-gui` takes a screenshot of the window after startup and exits;
add `AUTOTEST_SELFTEST=check` to have the app click "Check environment" by itself, `AUTOTEST_SELFTEST=install` to
click "Install" in the components dialog, or `AUTOTEST_SELFTEST=setup` to just open that dialog, then take the
screenshot when done.
`AUTOTEST_LANG=vi|en` selects the language without asking and without saving it.
