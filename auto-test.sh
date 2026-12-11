#!/usr/bin/env bash
# HomeScreen - window layout / Window bar / positioning / resizing / launch / terminate / camera / full screen test cases
#   Connect Wide (CW/CWF)        : TC_W_1.0.1 .. TC_W_1.0.48, TC_W_1.0.74 .. TC_W_1.0.96   (Test Case HS for CW 26JUN04 UX 2.1.8; W_1.0.37 not scripted)
#   Connect Standard/Lite (CSL)  : TC_SL_1.0.1 .. TC_SL_1.0.59, TC_SL_1.0.96 .. TC_SL_1.0.107 (Test Case HS for CSL 26May15 UX 2.1.8)
#   The test cases (list, run order, steps, requirements) are read from auto-test.yaml next to this script (--tc-file:
#   another file; see the top of the YAML). This file is the entry point; the library the test cases use (device
#   readers, gestures, expect_* checks, report) is in lib/ next to it, by layer (lib/README.md).
#   Exit code: 0 PASS (N/A TCs do not count), 1 FAIL / BLOCKED / nothing applicable, 2 bad argument,
#              3 HomeScreen layout unreadable, 4 environment not ready (see --check), 130 interrupted.
#
# Usage: ./auto-test.sh [TC ...] [--tc-file FILE] [-s SERIAL] [--map-pkg PKG] [--app1 COMPONENT] [--landscape-app COMPONENT]
#                       [--video fail|all|none] [--apk Guide.apk] [--map3p-apk Map.apk] [--check] [--adb-root]
#                       [--app1-close C] [--app2 C] [--phone C] [--vehicle-control C] [--camera C]
#                       [--bt-music C] [--call C] [--manual C] [--gleo C] [--fixed-waits] [--lang vi|en]
#                       [--aa C] [--webos C] [--vdc-apk F] [--spam-rounds N]
#                       [--stop-file F] [--pause-file F] [--restore] [--events]
#   App overrides (package or package/activity; empty = found on the device): --map-pkg Map/Navi, --app1 App 1 (media),
#   --app1-close App 1 of the launch/terminate TCs (appmarket), --app2 App 2 (radio), --landscape-app landscape-only
#   app, --map3p 3rd party Map, --phone / --vehicle-control (SL_1.0.59), --camera, --bt-music / --call / --manual
#   (W_1.0.46), --gleo (W_1.0.47), --aa Android Auto (full screen TCs, need not be connected), --webos webOS projection
#   (W_1.0.86 ..). --spam-rounds N: rounds of the "spam" full screen TCs (default 10).
#   TC: TC_W_1.0.5 / W1.0.5 / TC_SL_1.0.13 / SL1.0.13, or just 1.0.13 (family of the connected device).
#   Default: every test case of the device's family (CW -> TC_W, CS/CS14/CL -> TC_SL) in the order of the YAML file.
#   --tc-file F test case file (default: auto-test.yaml next to this script)
#   --check     only check this computer + the device (tools, adb, permissions, apps) and exit, nothing is changed
#   Nothing has to be granted by hand: on userdebug/eng builds adbd is restarted as root by itself when a 3-finger TC
#   is requested (--no-adb-root: never; --adb-root: always), runtime permissions of the test apps are granted, the
#   screen is kept on / unlocked during the run and restored afterwards.
#   --events    also print machine-readable progress on stdout for the GUI: one line per event,
#               "@event " + a flat JSON object of strings (not written to result.log). Events:
#                 tc_start {tc}  step {tc, step, status, msg}  image {tc, step, path}  tc_end {tc, status}
#                 result_dir {path}  env_summary {errors, warnings}  result {status, pass, fail, blocked, na, report}
#   --stop-file F  stop gracefully (vehicle state restored) as soon as file F exists - used by the GUI (autotest-gui),
#                  works on every OS (Windows cannot send Ctrl+C to a child process)
#   APKs next to this script are installed when needed: TestFullscreen.apk = HomeScreenGuide (com.hmg.homescreen.sample,
#   full screen TCs), FakeMap.apk = 3rd party Navi/Map (W_1.0.38, SL_1.0.47), test_vdc_fullscreen.apk = VDC test app
#   (com.tunanh.vdc_testui, full screen app "B" of the two-full-screen-app TCs). --apk / --map3p-apk / --vdc-apk use other files.
#   Evidence: every checked step is screenshotted; a FAIL step also gets an annotated copy
#   (FAIL_<TC>_<step>.png: real app frames + expected app area + error text). Each TC is screen-recorded;
#   --video fail (default) keeps the video only for FAIL/BLOCKED TCs, all keeps every video, none disables it.
#   --lang vi|en: language of the log, the step results, report.html details and the errors (default vi). The texts are
#   in lib/strings/<lang>.strings.
#   --pause-file F: while file F exists the run waits after the action in progress (the GUI's Pause / Continue).
#   --restore: only give the vehicle state back (gear P, safety / stay mode ON, dev mode, stay-awake setting) and exit;
#   the GUI runs it after killing a run (Force stop), with the same --stop-file to find the saved stay-awake setting.
#   --fixed-waits waits the full fixed time after every action (slower; use it if a fast device run gives FAILs
#   that a slower one does not: by default the script goes on as soon as the screen has stopped moving).
#   report.html in the result folder shows every step with its screenshot / video.
#   Videos longer than 180 s are recorded in segments (joined with ffmpeg if installed, else TC_x_part2.mp4 ...).
#
# Full screen TCs:
#   TC_W_1.0.5   Map 2-Cell + Guide 1-Cell: Hide SystemBars -> full S1+S2 -> Show SystemBars
#   TC_W_1.0.6   Swipe Window bar toward Map (Map 1-Cell + Guide 2-Cell) -> full S1+S2 -> Show
#   TC_W_1.0.7   Safety popup -> Cancel -> full S2 -> Show                                (EV)
#   TC_W_1.0.8   Safety popup -> OK + safety mode ON within 2s -> full S1+S2 -> Show      (EV)
#   TC_W_1.0.9   Full S1+S2 -> gear not P -> full S2
#   TC_SL_1.0.13 App 1-Cell + Map 1-Cell: Hide -> full S1+S2 -> Show -> same layout as before
#   TC_SL_1.0.14 Full S1+S2 -> launch App 1 -> App 1-Cell + Map 1-Cell
#   TC_SL_1.0.15 Full S1+S2 -> launch landscape-only app -> 2-Cell
#   TC_SL_1.0.16 Safety popup -> Cancel -> full S2 -> Show                                (EV)
#   TC_SL_1.0.17 Safety popup -> OK + safety mode ON within 2s -> full S1+S2 -> Show      (EV)
#   TC_SL_1.0.18 Dev mode off: Hide -> full S2 -> Show -> same layout as before
#   TC_SL_1.0.19 Dev mode off: full S2 -> launch App 1 -> App 1-Cell + Map 1-Cell
#   TC_SL_1.0.20 Dev mode off: full S2 -> launch landscape-only app -> 2-Cell
#
# Nothing about the screen is hardcoded; it is read from the device at runtime, following how
# HomeScreen (ai.umos.homescreen) computes its layout:
#   platform        ro.product.name (connect_w/connect_wide=CW, connect_w_rs4*=CWF, connect_s=CS, connect_s_14=CS14, connect_l=CL)
#   driver side     ro.product.hmg.eol.drive_type (RHD/RIGHT) -> Map sits on the driver side
#   cell widths     HomeScreen provider getSlotConfig (slotWidths: 1-Cell, 2-Cell)
#   app area (S2)   on-screen frame of HomeActivity (SurfaceFlinger); S1+S2 = more than S2 (whole display outside NA)
#   vehicle type    ro.product.hmg.eol.ev_type (EV: safety mode signals + popup, HEV/PHEV: stay mode, others: no S1+S2)
#   state           HomeScreen provider getFullscreenStatus (NONE/S2/S1S2), getTaskPosition (visible apps + weights)
#   Map app         com.autoever.navi if installed (HomeScreen default navi), else the app on the driver side
#   App 1           HomeScreen default media component; landscape-only app: Manual / Vehicle control
# App positions come from SurfaceFlinger (what is really on screen). dumpsys activity / uiautomator sometimes
# report the Guide task relative to the app area after full screen; that is logged as WARNING and compensated.

set -u


GUIDE_PKG="com.hmg.homescreen.sample"
HOME_PKG="ai.umos.homescreen"
PROVIDER="content://ai.umos.homescreen.provider"
NAVI_DEFAULT="com.autoever.navi"
APP1_DEFAULT="com.android.car.media/com.hyundai.mediacenter.gateway.MediaDefaultActivity"
# package only: launch() resolves the real launcher activity on the device (it differs per build, e.g. manual: .app.MainActivity)
LANDSCAPE_CANDIDATES=(com.mobis.app.manual ai.umos.vehiclecontrol)
MAP_PKG=""; APP1=""; LAPP=""
SL_APP_CANDIDATES=(ai.umos.radioapp com.mobis.app.bluetoothmusic com.hmg.app.car.btaudio)   # Connect S/L: App 1 / App 2 (package; launcher resolved on the device)
PHONE_DEFAULT="com.mobis.app.phone"          # SL: Phone app (launcher resolved on the device)
VC_DEFAULT="ai.umos.vehiclecontrol"          # SL: Vehicle control (landscape-only)
CAM_CANDIDATES=(com.lge.app.car.camerahmi com.mobis.app.bvmcamera com.mobis.app.extcamera)
PHONE=""; VC=""; CAM=""
AX1_DEFAULT="ai.umos.appmarket/.MainActivity"                                        # "App 1" of the close/launch TCs (portrait, not media)
AX2_DEFAULT="ai.umos.radioapp/ai.umos.mediaapp.main.screen.AutoPlayMediaAppActivity" # "App 2"
AX1=""; AX2=""
CAM_DEFAULT="com.lge.app.car.camerahmi/.CameraAppActivity"   # Camera app: when it works it covers the whole app area (3-Cell)
BTM="com.hmg.app.car.btaudio/.MainActivity"                                   # Bluetooth music
CALL="com.hmg.app.car.btphonehmi/.MainActivity"                                # Call
MAN="com.lge.app.car.manualhmi/.presentation.activities.MainActivity"          # Manual (landscape-only)
GLEO="ai.umos.ambientai/.GenesisLauncherAlias"                                 # Gleo
M3P_DEFAULT="com.example.mapone/.MainActivity"    # "3rd party Navi/Map 1" = Fake Map (FakeMap.apk)
AA_DEFAULT="com.google.android.embedded.projection"                          # Android Auto (launcher resolved on the device)
WEBOS_DEFAULT="com.lge.app.car.webosprojectionhmi/.main.MainActivity"         # webOS projection (CW)
VDC_PKG="com.tunanh.vdc_testui"                                               # VDC test app: full screen app "B" (Enter / Exit buttons)
AA=""; WEBOS=""; VDC=""
SPAM_ROUNDS=10   # rounds of the "spam" full screen TCs (--spam-rounds)
# APKs shipped in the script's folder (works wherever the folder is copied)
SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
GUIDE_APK_DEFAULT="$SCRIPT_DIR/TestFullscreen.apk"   # HomeScreenGuide (com.hmg.homescreen.sample)
M3P_APK_DEFAULT="$SCRIPT_DIR/FakeMap.apk"            # 3rd party Navi/Map; if its package is not M3P_DEFAULT's, the APK's own package is used
VDC_APK_DEFAULT="$SCRIPT_DIR/test_vdc_fullscreen.apk"   # VDC test app ($VDC_PKG)
VDC_APK=""
M3P=""; M3P2=""; M3P_APK=""; M3P_APK_GIVEN=0; M3P_GIVEN=0
TOAST_RESIZE="This app can only be used at the current screen size."   # CW   # double tap on a landscape-only app
TOAST_RESIZE_SL="This app can only be used in full screen."   # CS/CL: double tap on a landscape-only app
TOAST_NAVI_CLOSE="This app is required for driving and cannot be closed."                       # swipe down on Navi
TOAST_MEDIA_CLOSE="This screen provides essential vehicle functions and cannot be closed."      # swipe down on the default Media home
APK=""; SERIAL=""; VIDEO=fail; CHECK_ONLY=0; ADB_ROOT=0; NO_ADB_ROOT=0; STOP_FILE=""; EVENTS=0; FIXED_WAITS=0; PAUSE_FILE=""; RESTORE=0
# VHAL properties (hmg.car VehicleConnectPropertyIds)
P_GEAR=557875794          # GEAR_POSITION: 0 = P, other = not P
P_SAFETY=557876021        # VEHICLE_SAFETY_MODE: 1 = ON, 0 = OFF (EV: OFF -> confirmation popup)
P_SAFETY_READY=557876022  # VEHICLE_SAFETY_MODE_ERROR_TYPE: 1 = READY
P_STAY=557875574          # HEV_STAYMODE: 1 = ON (HEV/PHEV gate for S1+S2)
TC_FILE="$SCRIPT_DIR/auto-test.yaml"   # test cases (--tc-file)
ARGS_TCS=()

# The library, by layer (lib/README.md): driver (device, gestures, record), keywords (checks, state, tc_helpers),
# runner (core, results, rules, environment). Sourcing only defines functions and state variables.
for lib in core device gestures record results checks state tc_helpers rules environment; do
  [ -f "$SCRIPT_DIR/lib/$lib.sh" ] || { echo "[ERROR] $SCRIPT_DIR/lib/$lib.sh is missing (copy the whole lib/ folder with the script)"; exit 4; }
  . "$SCRIPT_DIR/lib/$lib.sh"
done
# Language of the log, the results and the errors (--lang vi|en): read before the other arguments, their errors use it
MSG_LANG=vi; prev=""
for a in "$@"; do [ "$prev" = --lang ] && MSG_LANG=$a; prev=$a; done
case "$MSG_LANG" in vi|en) ;; *) echo "--lang: vi | en"; exit 2 ;; esac
load_strings "$SCRIPT_DIR/lib/strings/$MSG_LANG.strings" || exit 4

# Copies via zip/chat/Windows lose the exec bit: when started as "bash auto-test.sh", restore it so ./ works next time
if [ -f "$0" ] && [ ! -x "$0" ]; then
  if chmod +x "$0" 2>/dev/null; then msg main.chmod_done script "$0" name "$(basename "$0")"; echo
  else msg main.chmod_failed script "$0"; echo; fi
fi

while [ $# -gt 0 ]; do
  case "$1" in
    -s) SERIAL="$2"; shift 2 ;;
    --tc-file) TC_FILE="$2"; shift 2 ;;
    --apk) APK="$2"; shift 2 ;;
    --map-pkg) MAP_PKG="$2"; shift 2 ;;
    --app1) APP1="$2"; shift 2 ;;
    --landscape-app) LAPP="$2"; shift 2 ;;
    --map3p) M3P="$2"; M3P_GIVEN=1; shift 2 ;;
    --map3p2) M3P2="$2"; shift 2 ;;
    --map3p-apk) M3P_APK="$2"; M3P_APK_GIVEN=1; shift 2 ;;
    --app1-close) AX1="$2"; shift 2 ;;
    --app2) AX2="$2"; shift 2 ;;
    --phone) PHONE="$2"; shift 2 ;;
    --vehicle-control) VC="$2"; shift 2 ;;
    --camera) CAM="$2"; CAM_DEFAULT="$2"; shift 2 ;;   # the W camera TCs launch CAM_DEFAULT
    --bt-music) BTM="$2"; shift 2 ;;
    --call) CALL="$2"; shift 2 ;;
    --manual) MAN="$2"; shift 2 ;;
    --gleo) GLEO="$2"; shift 2 ;;
    --aa) AA="$2"; shift 2 ;;
    --webos) WEBOS="$2"; shift 2 ;;
    --vdc-apk) VDC_APK="$2"; shift 2 ;;
    --spam-rounds) SPAM_ROUNDS="$2"; shift 2 ;;
    --video) VIDEO="$2"; shift 2 ;;
    --check) CHECK_ONLY=1; shift ;;
    --adb-root) ADB_ROOT=1; shift ;;
    --no-adb-root) NO_ADB_ROOT=1; shift ;;
    --stop-file) STOP_FILE="$2"; shift 2 ;;
    --events) EVENTS=1; shift ;;
    --fixed-waits) FIXED_WAITS=1; shift ;;
    --lang) shift 2 ;;   # read above
    --pause-file) PAUSE_FILE="$2"; shift 2 ;;
    --restore) RESTORE=1; shift ;;
    -h|--help) sed -n '2,/^set -u/p' "$0" | sed '$d'; exit 0 ;;
    *1.0.*) ARGS_TCS+=("$1"); shift ;;
    *) msg main.unknown_arg arg "$1" script "$0"; echo; exit 2 ;;
  esac
done
case "$VIDEO" in fail|all|none) ;; *) msg main.bad_video; echo; exit 2 ;; esac
case "$SPAM_ROUNDS" in ''|*[!0-9]*|0) msg main.bad_spam_rounds; echo; exit 2 ;; esac

# Git Bash / MSYS on Windows rewrites arguments that look like paths (/sdcard/... -> C:/Program Files/Git/sdcard/...)
case "$(uname -s 2>/dev/null)" in MINGW*|MSYS*|CYGWIN*) export MSYS_NO_PATHCONV=1 MSYS2_ARG_CONV_EXCL='*' ;; esac
# Python 3 is "python3" on Linux/macOS, often only "python" on Windows. Pick the first one that really runs Python >= 3.6:
# Windows has "python3.exe" / "python.exe" Store stubs that only open the Microsoft Store.
PY=python3
for c in python3 python; do
  "$c" -c 'import sys; sys.exit(sys.version_info < (3, 6))' >/dev/null 2>&1 && { PY=$c; break; }
done

# --restore (Force stop in the GUI): the run was killed; give the vehicle state back, nothing else
if [ "$RESTORE" = 1 ]; then
  ADB=(adb); [ -n "$SERIAL" ] && ADB=(adb -s "$SERIAL")
  SCREEN_FILE=${STOP_FILE:+$STOP_FILE.screen}; STOP_FILE=""; PAUSE_FILE=""   # never stops itself
  ROOT=$(mktemp -d 2>/dev/null) || { ROOT="${TMPDIR:-/tmp}/tc_restore_$$"; mkdir -p "$ROOT"; }
  trap 'rm -rf "$ROOT"' EXIT
  LOG="$ROOT/result.log"; OUT="$ROOT"
  log "$(msg main.restoring)"
  [ "$("${ADB[@]}" get-state 2>/dev/null)" = device ] || { log "$(msg env.tag_err) $(msg main.restore_no_device)"; exit 4; }
  USER_ID=$(sh_ am get-current-user)
  EV_TYPE=$(sh_ getprop ro.product.hmg.eol.ev_type | tr a-z A-Z)
  restore_vehicle
  log "$(msg main.restored)"
  exit 0
fi

# Test cases: lib/tc_loader.py turns the YAML file into one tc_<arg>() function per test case (setup, steps:
# action/run/checks, cleanup), plus W_TCS / SL_TCS (run order) and tc_meta (drive, requires, needs, start,
# allows_camera). A broken file stops here with "file:line: reason".
"$PY" -c 'import sys; sys.exit(sys.version_info < (3, 6))' >/dev/null 2>&1 || {
  echo "$(msg env.tag_err) $(msg main.need_python file "$TC_FILE" script "$0")"; exit 4; }
[ -f "$TC_FILE" ] || { echo "$(msg env.tag_err) $(msg main.no_tc_file file "$TC_FILE")"; exit 2; }
TC_SRC=$("$PY" -I "$SCRIPT_DIR/lib/tc_loader.py" "$TC_FILE" "$MSG_LANG") || { echo "$(msg env.tag_err) $(msg main.bad_tc_file)"; exit 2; }
if ! tc_err=$("${BASH:-bash}" -n 2>&1 <<<"$TC_SRC"); then
  tc_line=$(echo "$tc_err" | grep -o 'line [0-9]*' | head -1 | tr -dc '0-9')
  tc_at=$(echo "$TC_SRC" | sed -n "1,${tc_line:-1}p" | grep '^# yaml:' | tail -1 | sed -E 's/^# yaml:([0-9]+) (.*)/\1 (\2)/')
  echo "$(msg env.tag_err) $TC_FILE:${tc_at:-?}: $(msg main.bash_syntax err "$(echo "$tc_err" | head -1 | sed 's/^[^:]*: line [0-9]*: //')")"
  exit 2
fi
eval "$TC_SRC"

ADB=(adb); [ -n "$SERIAL" ] && ADB=(adb -s "$SERIAL")
# Until the environment check has passed everything goes to a temporary folder (removed on exit): a run that stops at
# the check leaves nothing behind. make_result_dir creates BAT_TEST_<date> only when the test cases really start.
TMP_ROOT=$(mktemp -d 2>/dev/null) || { TMP_ROOT="${TMPDIR:-/tmp}/tc_autotest_$$"; mkdir -p "$TMP_ROOT"; }
[ -d "$TMP_ROOT" ] && [ -w "$TMP_ROOT" ] || { echo "$(msg env.tag_err) $(msg main.no_tmp dir "$TMP_ROOT")"; exit 4; }
trap '[ -n "${TMP_ROOT:-}" ] && rm -rf "$TMP_ROOT"' EXIT
ROOT=$TMP_ROOT
LOG="$ROOT/result.log"
OUT="$ROOT"
SEP=$'\x1f'     # field separator of SUMMARY (never appears in messages, unlike "|")
SUMMARY=()      # "TC SEP Step SEP STATUS SEP msg SEP img"
WARNINGS=()
TC=""


########## Main ##########
check_host
check_adb
if [ $PF_ERR -gt 0 ]; then
  log "$(msg main.env_not_ready n "$PF_ERR" tag "$(msg env.tag_err)")"
  exit 4
fi
adb_root_if_asked
load_device_model

# Test case list
TCS=()
if [ ${#ARGS_TCS[@]} -eq 0 ]; then
  case "$FAMILY" in W) TCS=("${W_TCS[@]}") ;; SL) TCS=("${SL_TCS[@]}") ;; *) TCS=("${W_TCS[@]}" "${SL_TCS[@]}") ;; esac
else
  for a in "${ARGS_TCS[@]}"; do
    n=$(echo "$a" | grep -o '1\.0\.[0-9]*' | sed -E 's/1\.0\.0*([0-9])/1.0.\1/')
    case "$a" in *SL*|*sl*) f=SL ;; *W*|*w*) f=W ;; *) f=$FAMILY ;; esac
    TCS+=("${f}_$n")
  done
fi

# Apps used by the test cases
[ -z "$MAP_PKG" ] && installed "$NAVI_DEFAULT" && MAP_PKG=$NAVI_DEFAULT
if [ -z "$MAP_PKG" ]; then   # the app on the driver side
  if [ "$DRIVE" = LHD ]; then MAP_PKG=$(task_positions | head -1 | cut -d' ' -f1); else MAP_PKG=$(task_positions | tail -1 | cut -d' ' -f1); fi
fi
# Connect S/L cannot open the Media home: "App 1" is the Radio (or Bluetooth music), "App 2" the other one of the two
if [ "$FAMILY" = SL ]; then
  for c in "${SL_APP_CANDIDATES[@]}"; do
    installed "$c" || continue
    comp=$(sh_ cmd package resolve-activity --brief --user "$USER_ID" -a android.intent.action.MAIN -c android.intent.category.LAUNCHER "$c" | tail -1)
    case "$comp" in */*) ;; *) continue ;; esac
    if [ -z "$APP1" ]; then APP1=$comp; elif [ -z "$AX2" ] && [ "${comp%%/*}" != "${APP1%%/*}" ]; then AX2=$comp; fi
  done
  [ -z "$AX1" ] && AX1=$APP1
  [ -z "$PHONE" ] && installed "$PHONE_DEFAULT" && PHONE=$PHONE_DEFAULT
  [ -z "$VC" ] && installed "$VC_DEFAULT" && VC=$VC_DEFAULT
  [ -z "$CAM" ] && for c in "${CAM_CANDIDATES[@]}"; do
    installed "$c" || continue
    comp=$(sh_ cmd package resolve-activity --brief --user "$USER_ID" -a android.intent.action.MAIN -c android.intent.category.LAUNCHER "$c" | tail -1)
    case "$comp" in */*) CAM=$comp; break ;; esac
  done
fi
# Connect Wide: the camera TCs launch CAM_DEFAULT ("requires: [camera]" checks it through CAM)
[ "$FAMILY" = W ] && [ -z "$CAM" ] && installed "${CAM_DEFAULT%%/*}" && CAM=$CAM_DEFAULT
[ -z "$APP1" ] && installed "$APP1_DEFAULT" && APP1=$APP1_DEFAULT
[ -z "$M3P_APK" ] && M3P_APK=$M3P_APK_DEFAULT
resolve_m3p
[ -z "$AX1" ] && installed "$AX1_DEFAULT" && AX1=$AX1_DEFAULT
[ -z "$AX2" ] && installed "$AX2_DEFAULT" && AX2=$AX2_DEFAULT
if [ -z "$LAPP" ]; then for c in "${LANDSCAPE_CANDIDATES[@]}"; do installed "$c" && { LAPP=$c; break; }; done; fi
[ -z "$AA" ] && installed "$AA_DEFAULT" && AA=$AA_DEFAULT
[ -z "$WEBOS" ] && installed "${WEBOS_DEFAULT%%/*}" && WEBOS=$WEBOS_DEFAULT
[ -z "$VDC_APK" ] && VDC_APK=$VDC_APK_DEFAULT
installed "$VDC_PKG" && VDC=$VDC_PKG

if [ "$CHECK_ONLY" = 1 ]; then log "== $(msg main.check_title serial "$("${ADB[@]}" get-serialno 2>/dev/null)" n "${#TCS[@]}") =="
else log "== HomeScreen full screen tests on $("${ADB[@]}" get-serialno 2>/dev/null): ${TCS[*]} =="; fi
log "Device: product=$PRODUCT platform=$PLATFORM drive=$DRIVE vehicle=$EV_TYPE build=$BUILD_TYPE user=$USER_ID display=${DISP_W}x${DISP_H} density=$DENS"
log "Layout: 1-Cell=${CELL1:-?}px 2-Cell=${CELL2:-?}px app area S2: x ${S2_L:-?}..${S2_R:-?} y ${S2_T:-?}..${S2_B:-?} tolerance=${TOL}px"
log "Apps: Map=${MAP_PKG:-?} App1=${APP1:-?} App1(close/launch)=${AX1:-?} App2=${AX2:-?} Landscape=${LAPP:-?} 3rdMap=${M3P:-?}${PHONE:+ Phone=$PHONE}${VC:+ VehicleControl=$VC}${CAM:+ Camera=$CAM} AA=${AA:-?} webOS=${WEBOS:-?} VDC=${VDC:-?}"

auto_root_for_touch
check_device
log "$(msg main.check_result err "$PF_ERR" warn "$PF_WARN")"
emit env_summary errors "$PF_ERR" warnings "$PF_WARN"
if [ "$CHECK_ONLY" = 1 ]; then [ $PF_ERR = 0 ] && exit 0; exit 4; fi
[ $PF_ERR -gt 0 ] && { log "$(msg main.stop_fix tag "$(msg env.tag_err)" script "$0")"; exit 4; }

make_result_dir   # checks passed: from here on the run keeps its results

# Install the APKs shipped next to the script when a requested TC needs them and the app is missing
needs_guide=0; needs_3p=0; needs_vdc=0
for t in "${TCS[@]}"; do tc_has "$t" requires guide_pkg && needs_guide=1; tc_has "$t" requires map3p && needs_3p=1; tc_has "$t" requires vdc && needs_vdc=1; done
if [ -n "$APK" ]; then install_apk "$APK" "APK (--apk)"
elif [ $needs_guide = 1 ] && ! installed "$GUIDE_PKG" && [ -f "$GUIDE_APK_DEFAULT" ]; then install_apk "$GUIDE_APK_DEFAULT" "HomeScreenGuide"; fi
# an APK chosen with --map3p-apk is (re)installed every time, like --apk: it may be a new build of the same package
if [ $needs_3p = 1 ] && [ -f "$M3P_APK" ] && { [ -z "$M3P" ] || [ "$M3P_APK_GIVEN" = 1 ]; }; then
  [ "$M3P_GIVEN" = 0 ] && M3P=""   # a package named with --map3p is kept
  install_apk "$M3P_APK" "3rd party Map" && resolve_m3p
  log "  3rd party Map: ${M3P:-$(msg main.none)}"
fi
if [ $needs_vdc = 1 ] && ! installed "$VDC_PKG" && [ -f "$VDC_APK" ]; then install_apk "$VDC_APK" "VDC test app" && VDC=$VDC_PKG; fi
[ $needs_guide = 1 ] && grant_runtime_perms "$GUIDE_PKG"
[ $needs_vdc = 1 ] && grant_runtime_perms "$VDC_PKG"
[ $needs_3p = 1 ] && grant_runtime_perms "$M3P"

applicable=0; for TC in "${TCS[@]}"; do [ -z "$(not_applicable "$TC")" ] && applicable=1; done
if [ $applicable = 1 ] && { [ -z "${CELL1:-}" ] || [ -z "${S2_L:-}" ]; }; then
  log "BLOCKED: $(msg main.no_layout) $(provider getHomeScreenStatus)"
  exit 3
fi

# Ctrl+C / kill in the middle of a TC: stop the recording and give the vehicle signals back (gear P, safety/stay mode ON,
# dev mode on) so the bench is not left in a test state
on_abort() {
  ABORTING=1
  trap - INT TERM
  OUT="$ROOT"; log "$(msg main.aborted tc "${TC:-?}")"
  [ -n "$REC_PID" ] && kill "$REC_PID" 2>/dev/null
  restore_vehicle
  exit 130
}
trap on_abort INT TERM
keep_screen_on

ROWS="$ROOT/.rows.tsv"; : > "$ROWS"
for TC in "${TCS[@]}"; do
  fn="tc_${TC//./_}"
  OUT="$ROOT/TC_$TC"; mkdir -p "$OUT"; FRESH_BOOT=0
  log "================ TC_$TC ================"
  emit tc_start tc "$TC"
  declare -F "$fn" >/dev/null || { record "-" N/A "$(msg main.no_tc tc "$TC" file "$TC_FILE")"; continue; }
  why=$(not_applicable "$TC")
  if [ -n "$why" ]; then record "-" N/A "$why"; continue; fi
  [ -z "$MAP_PKG" ] && { record "-" BLOCKED "$(msg main.no_map)"; continue; }
  [ "$FAMILY" = SL ] && [ -z "$APP1" ] && { record "-" BLOCKED "$(msg main.no_app1)"; continue; }
  [ "$FAMILY" = W ] && [ -z "$APP1" ] && tc_has "$TC" requires app1 && { record "-" BLOCKED "$(msg main.no_media pkg "${APP1_DEFAULT%%/*}")"; continue; }
  if tc_has "$TC" needs touch && ! touch_ok; then
    record "-" BLOCKED "$(msg main.no_touch dev "$TOUCH_DEV" build "$BUILD_TYPE")"; continue
  fi
  if tc_has "$TC" requires guide_pkg && ! installed "$GUIDE_PKG"; then
    record "-" BLOCKED "$(msg main.no_guide pkg "$GUIDE_PKG" user "$USER_ID" apk "$GUIDE_APK_DEFAULT")"; continue
  fi
  if tc_has "$TC" requires vdc && ! installed "$VDC_PKG"; then
    record "-" BLOCKED "$(msg main.no_vdc pkg "$VDC_PKG" user "$USER_ID" apk "$VDC_APK")"; continue
  fi
  if [ -n "$(camera_overlay_frame)" ] && [ "$(tc_meta "$TC" allows_camera)" != true ]; then
    record "-" BLOCKED "$(msg main.camera_on)"; continue
  fi
  start_record
  if reset_for; then "$fn"; else record "-" BLOCKED "$(msg main.cannot_reset)"; fi
  st=$(tc_status "$TC")
  stop_record $([ "$VIDEO" = all ] || [ "$st" = FAIL ] || [ "$st" = BLOCKED ] && echo 1 || echo 0)
done
TC=""; OUT="$ROOT"
trap - INT TERM
if [ $applicable = 1 ]; then dev enable; dev fullscreen_available:available; reset_for >/dev/null 2>&1; fi
restore_screen

log "======================== SUMMARY ========================"
final=PASS; n_pass=0; n_fail=0; n_blocked=0; n_na=0
for tc in "${TCS[@]}"; do
  for r in ${SUMMARY[@]+"${SUMMARY[@]}"}; do
    IFS=$SEP read -r t s stt msg img <<<"$r"; [ "$t" = "$tc" ] || continue
    printf '  TC_%-10s %-8s %-7s %s\n' "$t" "$s" "$stt" "$msg" | tee -a "$LOG"
    case "$stt" in PASS|N/A) ;; *) [ -n "$img" ] && printf '  %-21s %s %s\n' "" "$(msg main.image)" "$img" | tee -a "$LOG" ;; esac
  done
  st=$(tc_status "$tc")
  for f in "$ROOT/TC_$tc/TC_$tc.mp4" "$ROOT/TC_$tc/TC_${tc}"_part*.mp4; do [ -f "$f" ] && printf '  %-21s video: %s\n' "" "$f" | tee -a "$LOG"; done
  log "TC_$tc: $st"
  emit tc_end tc "$tc" status "$st"
  case "$st" in PASS) n_pass=$((n_pass+1)) ;; FAIL) n_fail=$((n_fail+1)) ;; BLOCKED) n_blocked=$((n_blocked+1)) ;; *) n_na=$((n_na+1)) ;; esac
done
# N/A TCs (other driver side / other platform) do not make the run fail: PASS = nothing failed or blocked and at least one PASS
if [ $n_fail -gt 0 ]; then final=FAIL; elif [ $n_blocked -gt 0 ]; then final=BLOCKED; elif [ $n_pass -gt 0 ]; then final=PASS; else final=N/A; fi
for w in ${WARNINGS[@]+"${WARNINGS[@]}"}; do log "WARNING $w"; done
write_report "$final"
log "RESULT: $final   PASS=$n_pass FAIL=$n_fail BLOCKED=$n_blocked N/A=$n_na   (report: $ROOT/report.html)"
emit result status "$final" pass "$n_pass" fail "$n_fail" blocked "$n_blocked" na "$n_na" report "$ROOT/report.html"
[ $final = PASS ]
exit $?

