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

Tests that need no device: `tests/script-tests.sh` (syntax, loader, `--events` JSON, applicability rules).
