# auto-test.sh library

`auto-test.sh` is the entry point: usage, settings, arguments, loading the test cases, then the main loop. Everything
else lives here, in layers. A layer only calls the layers below it, and test cases (`auto-test.yaml`) only use the
keyword layer and the driver layer, never `adb` directly.

| Layer | Files | What it holds |
|---|---|---|
| Test cases | `../auto-test.yaml` | Data only: steps of each test case and its metadata (`drive`, `requires`, `needs`, `start`, `allows_camera`) |
| Keywords | `checks.sh`, `state.sh`, `tc_helpers.sh` | `expect_*` checks that record PASS / FAIL, pre-conditions and the reset to each test case's start, helpers shared by test cases |
| Driver | `device.sh`, `gestures.sh`, `record.sh` | All `adb` access: shell / VHAL / dev mode, readers of the device state, taps and swipes, touchscreen gestures, screen recording |
| Runner | `core.sh`, `results.sh`, `rules.sh`, `environment.sh`, `tc_loader.py` | Log and `--events`, results and `report.html`, whether a test case applies (from its YAML metadata), the environment check, the YAML → bash compiler |

`auto-test.sh` sources the `.sh` files in the order of its `for lib in ...` loop. Sourcing only defines functions
and state variables, so the order only matters for readability. Adding a file means adding it to that loop and
to `LIB` in `autotest-gui/src/assets.rs`. A GUI test fails when the two lists differ.

The GUI reads the machine-readable `--events` lines (`@event {json}`), never the log text. The events are listed
in `auto-test.sh --help` and parsed in `autotest-gui/src/events.rs`.

## Texts

The log, the step results (and so `report.html`) and the errors are in the language given with `--lang vi|en`
(default `vi`; the GUI passes its own). The texts are in `strings/vi.strings` and `strings/en.strings`, one
`key = text` line each (`{name}` placeholders, `\n`, `\s`, `\\`), the same format as the GUI's:

- bash: `msg <key> [name value]...` prints the text (`lib/core.sh`; `load_strings` reads the file without Python or
  associative arrays, so bash 3.2 works);
- `tc_loader.py`: `T("<key>", name=value)`, the language comes as its second argument.

Both files must have the same keys and placeholders, and every key must be used: `tests/script-tests.sh` checks it.
Device data (package names, frames), the step titles of `auto-test.yaml` and `report.html`'s headings stay in English.

## Speed

Most of a run is waiting for the device, so the driver layer waits as little as it safely can:

- After an action (launch, swipe, tap, gesture) `settle <max>` polls the screen (`dumpsys SurfaceFlinger`, ~50 ms)
  and goes on as soon as the layers stop moving; `<max>` is the fixed wait used before and is never exceeded.
  `--fixed-waits` brings back the fixed waits (use it if a run gives FAILs that a slower run does not).
- A HomeScreen provider read (`content call`) costs ~1 s. The checks and the resets read it once (`hs_snap`, both
  methods in parallel, together with the screenshot) and reuse that copy until `hs_drop`. Only take a snapshot where
  nothing acts on the device before `hs_drop`.
- "Vehicle first boots" polls until HomeScreen has its apps back instead of a fixed 10 s.
- 3-finger swipes (swap, close) are prebuilt binary touch frames replayed with `cat` every `MT3_FRAME` (0.02 s),
  not one `sendevent` process per event (~270 for a swipe, several seconds). The frames of a gesture are kept on the
  device in `/data/local/tmp/mt3/<x1_y1_x2_y2_steps_layout>`: a gesture made before is replayed without a push.

Tests that need no device: `tests/script-tests.sh` (syntax, loader, `--events` JSON, applicability rules, waiting
and HomeScreen reads with a fake `adb`).
