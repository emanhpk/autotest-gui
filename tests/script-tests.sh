#!/usr/bin/env bash
# Tests of auto-test.sh that need no device: syntax of the script and its library, the test case loader
# (lib/tc_loader.py) on auto-test.yaml and on broken files, the --events JSON output, and the applicability rules
# (lib/rules.sh) driven by the YAML metadata. Run on Linux and on macOS (bash 3.2) by the CI.
# Usage: tests/script-tests.sh   (exit code 0 = every test passed)
set -u
ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
PY=python3; command -v python3 >/dev/null 2>&1 || PY=python
TMP=$(mktemp -d)
FAILS=0; N=0; LAST="(none)"
on_exit() {   # on GitHub Actions: a run that stops before the summary says where, as an annotation
  local rc=$?
  if [ "${GITHUB_ACTIONS:-}" = true ] && [ $rc != 0 ] && [ "$FAILS" = 0 ]; then
    echo "::error title=script tests stopped::exit $rc after test $N ($LAST): $(tail -5 "$TMP/stderr" 2>/dev/null | tr '\n' ' ' | cut -c1-400)"
  fi
  rm -rf "$TMP"
}
trap on_exit EXIT
[ "${GITHUB_ACTIONS:-}" = true ] && exec 2> >(tee "$TMP/stderr" >&2)
ok()   { N=$((N+1)); LAST=$1; echo "ok   $1"; }
fail() {
  N=$((N+1)); FAILS=$((FAILS+1)); LAST=$1; echo "FAIL $1${2:+: $2}"
  # on GitHub Actions also as an annotation: readable on the run page (and its API) without the full log
  [ "${GITHUB_ACTIONS:-}" = true ] && echo "::error title=script test::$1${2:+: $(printf '%s' "$2" | tr '\n' ' ' | cut -c1-300)}"
  return 0
}
check() { local name=$1; shift; if "$@"; then ok "$name"; else fail "$name"; fi; }
eq() { [ "$2" = "$3" ] && ok "$1" || fail "$1" "expected [$3], got [$2]"; }

echo "# bash $BASH_VERSION, $("$PY" --version 2>&1)"

# ---- syntax
check "auto-test.sh syntax" bash -n "$ROOT/auto-test.sh"
for f in "$ROOT"/lib/*.sh; do check "lib/$(basename "$f") syntax" bash -n "$f"; done
check "--help" bash -c '"$1" --help >/dev/null' _ "$ROOT/auto-test.sh"

# ---- test case loader
GEN="$TMP/gen.sh"
if "$PY" -I "$ROOT/lib/tc_loader.py" "$ROOT/auto-test.yaml" > "$GEN" 2>"$TMP/err"; then ok "loader reads auto-test.yaml"
else fail "loader reads auto-test.yaml" "$(cat "$TMP/err")"; fi
check "generated bash syntax" bash -n "$GEN"
( . "$GEN"; [ ${#W_TCS[@]} -eq 70 ] && [ ${#SL_TCS[@]} -eq 71 ] ) && ok "70 W + 71 SL test cases" || fail "70 W + 71 SL test cases"
( . "$GEN"; for t in "${W_TCS[@]}" "${SL_TCS[@]}"; do declare -F "tc_${t//./_}" >/dev/null || exit 1; done ) \
  && ok "one function per test case" || fail "one function per test case"

first() {   # <regex> <replacement>: auto-test.yaml with the first matching line replaced, on stdout
  # (not sed "0,/re/": that is GNU sed only, and macOS has BSD sed)
  "$PY" -I -c 'import re, sys; sys.stdout.write(re.sub(sys.argv[1], lambda m: sys.argv[2], open(sys.argv[3], encoding="utf-8").read(), count=1, flags=re.M))' "$1" "$2" "$ROOT/auto-test.yaml"
}
bad() {   # <name> <regex of a line of the first test case> <replacement> <expected text in the error>
  first "$2" "$3" > "$TMP/bad.yaml"
  if "$PY" -I "$ROOT/lib/tc_loader.py" "$TMP/bad.yaml" >/dev/null 2>"$TMP/err"; then fail "loader rejects $1" "accepted"
  elif grep -q "bad.yaml:[0-9]*: .*$4" "$TMP/err"; then ok "loader rejects $1"
  else fail "loader rejects $1" "$(cat "$TMP/err")"; fi
}
bad "unknown requires" '^    requires: \[lapp\]$' '    requires: [lappp]' "'requires' không có giá trị 'lappp'"
bad "unknown needs" '^    requires: \[lapp\]$' '    needs: [fly]' "'needs' không có giá trị 'fly'"
bad "bad start" '^    requires: \[lapp\]$' '    start: later' "start phải là"
bad "bad drive" '^    drive: LHD/RHD$' '    drive: both' "drive phải là"
bad "id / arg mismatch" '^  - id: TC_W_1\.0\.2$' '  - id: TC_W_1.0.1' "id 'TC_W_1.0.1' không khớp"
bad "unknown key" '^    requires: \[lapp\]$' '    requirez: [lapp]' "khoá 'requirez' không hợp lệ"

# ---- --events output (lib/core.sh)
(
  EVENTS=1; LOG=/dev/null; STOP_FILE=""
  . "$ROOT/lib/core.sh"
  emit step tc "W_1.0.5" step "Step2" status FAIL msg $'a "q" \\ b\tc\nd\r & ~ $x ` ạ'
) > "$TMP/ev.txt"
got=$("$PY" -c '
import json, sys
line = open(sys.argv[1], encoding="utf-8").read().rstrip("\n")
assert line.startswith("@event "), line
d = json.loads(line[len("@event "):])
print(d["ev"], d["tc"], d["step"], d["status"], repr(d["msg"]))' "$TMP/ev.txt" 2>&1)
eq "emit writes valid JSON" "$got" "step W_1.0.5 Step2 FAIL 'a \"q\" \\\\ b\\tc\\nd & ~ \$x \` ạ'"
( EVENTS=0; LOG=/dev/null; STOP_FILE=""; . "$ROOT/lib/core.sh"; emit tc_start tc W_1.0.1 ) > "$TMP/ev0.txt"
check "no events without --events" test ! -s "$TMP/ev0.txt"

# ---- applicability rules (lib/rules.sh) from the YAML metadata
na() {   # <tc> [VAR=value ...]: prints the N/A reason with a device that has every app (overridable)
  local tc=$1; shift
  ( . "$GEN"; . "$ROOT/lib/core.sh"; . "$ROOT/lib/rules.sh"; load_strings "$ROOT/lib/strings/${NA_LANG:-vi}.strings"
    installed() { [ "$1" != missing ]; }
    FAMILY=${tc%%_*} PLATFORM=test DRIVE=LHD EV_TYPE=EV BUILD_TYPE=userdebug
    APP1=a/.A AX1=ax1/.A AX2=ax2/.A LAPP=lapp CAM=cam/.C M3P=m3p/.M PHONE=ph VC=vc BTM=bt/.B CALL=call/.C MAN=man/.M
    GLEO=gleo/.G GUIDE_PKG=guide
    for a in "$@"; do eval "$a"; done
    not_applicable "$tc" )
}
eq "applies with every app" "$(na W_1.0.1)" ""
eq "other platform" "$(na W_1.0.1 FAMILY=SL)" "platform test không thuộc bộ TC_W (Connect Wide)"
eq "other driver side" "$(na W_1.0.3)" "TC dành cho RHD, máy là LHD"
eq "missing landscape app" "$(na W_1.0.1 LAPP=)" "không có app landscape-only (--landscape-app) trên máy (xem dòng 'Apps:' trong log)"
eq "app not installed" "$(na SL_1.0.59 VC=missing)" "thiếu app missing"
eq "app1 is not an N/A reason" "$(na W_1.0.2 APP1=)" ""
eq "full S1+S2 on ICE" "$(na W_1.0.5 EV_TYPE=ICE)" "xe ICE: HomeScreen không bao giờ cho full S1+S2"
eq "full S1+S2 on HEV" "$(na W_1.0.5 EV_TYPE=HEV)" ""
eq "safety popup on HEV" "$(na W_1.0.7 EV_TYPE=HEV)" "xe HEV không có popup safety mode (chỉ EV)"
eq "dev mode on a user build" "$(na SL_1.0.13 BUILD_TYPE=user)" "build user: lệnh homescreen_dev_mode bị bỏ qua, không ép được fullscreen_available"
eq "dev mode off TC on a user build" "$(na SL_1.0.18 BUILD_TYPE=user)" ""
eq "N/A reason in English" "$(NA_LANG=en na W_1.0.3)" "the TC is for RHD, the device is LHD"
meta() { ( . "$GEN"; . "$ROOT/lib/rules.sh"; "$@" && echo yes || echo no ); }
eq "touch from needs" "$(meta tc_has W_1.0.13 needs touch)" yes
eq "no touch" "$(meta tc_has W_1.0.1 needs touch)" no
eq "first boot start" "$( . "$GEN"; tc_meta SL_1.0.1 start)" first_boot
eq "camera TC allowed with the camera on" "$( . "$GEN"; tc_meta SL_1.0.38 allows_camera)" true

# ---- texts (lib/strings/*.strings, msg in lib/core.sh)
# (written to a file first: bash 3.2 misparses a here-document inside $(...))
cat > "$TMP/strings_check.py" <<'PYEOF'
import os, re, sys
root = sys.argv[1]
def parse(code):
    d = {}
    for n, line in enumerate(open(f"{root}/lib/strings/{code}.strings", encoding="utf-8"), 1):
        line = line.strip()
        if not line or line.startswith("#"): continue
        if "=" not in line: print(f"{code}.strings:{n}: no '='"); continue
        k, v = (p.strip() for p in line.split("=", 1))
        if k in d: print(f"{code}.strings:{n}: {k} given twice")
        d[k] = v
    return d
vi, en = parse("vi"), parse("en")
for k in sorted(set(vi) ^ set(en)): print(f"{k}: only in {'vi' if k in vi else 'en'}")
ph = lambda t: sorted(set(re.findall(r"\{(\w+)\}", t)))
for k in sorted(set(vi) & set(en)):
    if ph(vi[k]) != ph(en[k]): print(f"{k}: placeholders {ph(vi[k])} / {ph(en[k])}")
code = ""
for d, _, files in os.walk(root):
    rel = "/" + os.path.relpath(d, root)   # relative: the checkout itself may sit in a folder named autotest-gui (CI)
    if rel.startswith(("/autotest-gui", "/.git", "/tests")): continue
    for f in files:
        if f.endswith((".sh", ".yaml", ".py")): code += open(os.path.join(d, f), encoding="utf-8").read()
used = set(re.findall(r"\bmsg ([a-z_]+\.[a-z0-9_.]+)", code)) | set(re.findall(r"""\bT\(["']([a-z_]+\.[a-z0-9_.]+)""", code))
for k in sorted(used - set(vi)): print(f"{k}: used but not in the strings files")
for k in sorted(set(vi) - used): print(f"{k}: in the strings files but never used")
PYEOF
got=$("$PY" "$TMP/strings_check.py" "$ROOT")
eq "strings files: same keys and placeholders, every key used" "$got" ""
got=$( . "$ROOT/lib/core.sh"; printf '%s\n' 'a.b = x {v} \sy\\n\n z\s' '# c' 'k.q=1' > "$TMP/t.strings"; load_strings "$TMP/t.strings"
  msg a.b v '& \ "$x" {v}'; echo "|$(msg k.q)|$(msg no.such)|" )
eq "msg fills in and unescapes" "$got" "$(printf '%s\n' 'x & \ "$x" {v}  y\n' ' z |1|no.such|')"
eq "script errors in English" "$(bash "$ROOT/auto-test.sh" --lang en --video x 2>&1)" "--video must be fail, all or none"
first '^    requires: \[lapp\]$' '    requirez: [lapp]' > "$TMP/bad.yaml"
"$PY" -I "$ROOT/lib/tc_loader.py" "$TMP/bad.yaml" en >/dev/null 2>"$TMP/err"
check "loader errors in English" grep -q "key 'requirez' is not valid" "$TMP/err"

# ---- pause (--pause-file) and force stop (--restore) with a fake adb
got=$( cd "$TMP"; LOG=$TMP/p.log STOP_FILE=$TMP/p.stop PAUSE_FILE=$TMP/p.pause EVENTS=0; . "$ROOT/lib/core.sh"
  load_strings "$ROOT/lib/strings/en.strings"; : > "$PAUSE_FILE"
  ( log "one" >/dev/null 2>&1; echo done > "$TMP/p.done" ) &
  sleep 1; [ -f "$TMP/p.done" ] && echo "did not wait"
  rm -f "$PAUSE_FILE"; wait; cat "$TMP/p.done"; grep -c "Paused - waiting for Continue\|Continuing" "$LOG" )
eq "pause waits until the pause file is removed" "$got" "$(printf 'done\n2')"
got=$( cd "$TMP"; LOG=/dev/null STOP_FILE=$TMP/q.stop PAUSE_FILE=$TMP/q.pause EVENTS=0; . "$ROOT/lib/core.sh"
  : > "$PAUSE_FILE"; ( sleep 0.5; : > "$STOP_FILE" ) & check_pause 2>/dev/null; echo left )
eq "the stop file ends a pause" "$got" left
mkdir -p "$TMP/bin"
cat > "$TMP/bin/adb" <<'ADB'
#!/usr/bin/env bash
echo "$*" >> "$FAKE_ADB_LOG"
case "$*" in
  *get-state*) echo device ;;
  *am\ get-current-user*) echo 10 ;;
  *ro.product.hmg.eol.ev_type*) echo ev ;;
esac
ADB
chmod +x "$TMP/bin/adb"; echo 2 > "$TMP/r.stop.screen"; : > "$TMP/adb.calls"
out=$(FAKE_ADB_LOG=$TMP/adb.calls PATH="$TMP/bin:$PATH" bash "$ROOT/auto-test.sh" --restore --lang en -s FAKE --stop-file "$TMP/r.stop" 2>&1); rc=$?
eq "--restore exits 0" "$rc" 0
check "--restore says it restored" grep -q "The vehicle state was restored" <<<"$out"
for want in "pkill -INT screenrecord" "inject-vhal-event 557875794 0 0" "inject-vhal-event 557876021 0 1" \
            "homescreen_dev_mode --es value enable" "settings put global stay_on_while_plugged_in 2"; do
  check "--restore: $want" grep -q -- "$want" "$TMP/adb.calls"
done
check "--restore removes the saved setting" test ! -f "$TMP/r.stop.screen"
check "--restore only talks to the given device" bash -c '! grep -v -- "^-s FAKE " "$1" | grep -q .' _ "$TMP/adb.calls"

# ---- full screen check (expect_full in lib/checks.sh) on a 3840x850 display, app area S2 x 1210..3680 y 0..850
full() {   # <S2|S1S2> <Guide frame "l t r b">: the recorded status and message
  ( . "$ROOT/lib/core.sh"; . "$ROOT/lib/checks.sh"; load_strings "$ROOT/lib/strings/en.strings"
    S2_L=1210 S2_R=3680 S2_T=0 S2_B=850 DISP_W=3840 DISP_H=850 TOL=20 BARW=30 EDGE=2 GUIDE_PKG=g
    FS=$1 F=$2
    shot_and_snap() { :; }; hs_drop() { :; }; check_reported() { :; }; log() { :; }
    frame() { echo "$F"; }; fullscreen_status() { echo "$FS"; }; record() { echo "$2 $3"; }
    app_window_size() { echo "${WIN:-}"; }; task_bounds() { echo "${TASK:-}"; }; tda_state() { echo "${TDA:-}"; }
    expect_full Step1 "$1" )
}
eq "full S2: exact frame" "$(full S2 "1210 0 3680 850")" "PASS Guide full S2 (x=1210..3680, y=0..850)"
eq "full S2: 1px off is fine" "$(full S2 "1211 0 3679 850" | cut -d' ' -f1)" PASS
check "full S2: 20px cut on the right fails" grep -q "^FAIL .*right 20px" <<<"$(full S2 "1210 0 3660 850")"
check "full S2: 10px cut at the bottom fails" grep -q "^FAIL .*bottom 10px" <<<"$(full S2 "1210 0 3680 840")"
eq "full S1+S2: whole display" "$(full S1S2 "0 0 3840 850" | cut -d' ' -f1)" PASS
eq "full S2: window laid out at its shown size" "$(WIN="2470 850" TASK="0 0 2470 850" full S2 "1210 0 3680 850" | cut -d' ' -f1)" PASS
# the bug of TC_W_1.0.7 / 1.0.9: HomeScreen says S2, the frame is right, but the app is 2490 px wide -> 20 px cut off
check "full S2: app laid out 20px wider than shown fails" \
  grep -q "^FAIL .*2490x850 (task frame) but only 2470x850 is shown: 20px" <<<"$(TASK="0 0 2490 850" full S2 "1210 0 3680 850")"
check "full S2: window frame wider than shown fails" \
  grep -q "^FAIL .*2490x850 (window frame)" <<<"$(WIN="2490 850" full S2 "1210 0 3680 850")"
eq "full S2: TDA of SystemUI = S2" "$(TDA="1210 0 3680 850 2470 850" full S2 "1210 0 3680 850" | cut -d' ' -f1)" PASS
check "full S2: TDA of SystemUI not the Guide's area fails" \
  grep -q "^FAIL .*SystemUI's TDA x=0..3840" <<<"$(TDA="0 0 3840 850 3840 850" full S2 "1210 0 3680 850")"
check "full S2: TDA cropped smaller fails" grep -q "^FAIL .*crops the TDA to 2450x850" <<<"$(TDA="1210 0 3680 850 2450 850" full S2 "1210 0 3680 850")"
eq "full S1+S2: TDA = whole display" "$(TDA="0 0 3840 850 3840 850" full S1S2 "0 0 3840 850" | cut -d' ' -f1)" PASS
check "full S1+S2: cut inside S2 fails" grep -q "^FAIL .*does not cover S1+S2" <<<"$(full S1S2 "0 0 3660 850")"

# ---- waiting and HomeScreen reads (lib/device.sh) with a fake adb
dev_env() {   # <body>: lib/device.sh with sh_ answering from $TMP/sf_* (screen) and a fixed HomeScreen state
  bash -c '
    LOG=/dev/null; STOP_FILE=""; EVENTS=0; FIXED_WAITS=${FIXED_WAITS:-0}; USER_ID=10; PROVIDER=content://p; T=$1
    . "$2/lib/core.sh"; . "$2/lib/device.sh"
    sh_() {
      case "$*" in
        *getTaskPosition*getFullscreenStatus*)
          printf "%s\n" "P:Result: Bundle[{position=[com.autoever.navi/a.L, 2][com.android.car.media/b.M, 1]}]" \
                        "F:Result: Bundle[{packageName=, fullscreenStatus=S2}]" ;;
        *getTaskPosition*) echo "Result: Bundle[{position=[x.y/a.B, 3]}]" ;;
        "dumpsys SurfaceFlinger")
          n=$(( $(cat "$T/sf_n" 2>/dev/null || echo 0) + 1 )); echo $n > "$T/sf_n"
          x=$(sed -n "${n}p" "$T/sf_frames"); [ -z "$x" ] && x=$(tail -1 "$T/sf_frames")
          printf "%s\n" "Display 0 (physical)" "  - Output Layer 0x1(app#1)" "      displayFrame=[0 0 $x 10] bufferTransform=0" ;;
      esac
    }
    eval "$3"' _ "$TMP" "$ROOT" "$1"
}
got=$(dev_env 'hs_snap; task_positions; fullscreen_status; task_weight com.android.car.media; task_positions | wc -l | tr -d " "
  hs_drop; task_positions')
eq "HomeScreen snapshot" "$got" "$(printf '%s\n' 'com.autoever.navi 2' 'com.android.car.media 1' S2 1 2 'x.y 3')"
eq "empty snapshot has no task" "$(dev_env 'hs_snap; HS_POS=; task_positions | wc -l | tr -d " "')" 0
settle_reads() {   # <frames, one per read> <settle args>: number of screen reads settle makes
  rm -f "$TMP/sf_n"; printf '%s\n' $1 > "$TMP/sf_frames"; dev_env "settle $2"; cat "$TMP/sf_n" 2>/dev/null || echo 0
}
eq "settle: still screen, 3 reads" "$(settle_reads "5" "2 0")" 3
eq "settle: waits for the move to end" "$(settle_reads "1 2 3 4 4 4" "3 0")" 6
eq "settle: never longer than max" "$(settle_reads "1 2 3 4 5 6 7 8 9" "1 0")" 4
eq "settle 0 returns at once" "$(settle_reads "5" "0")" 0
eq "--fixed-waits does not read the screen" "$(FIXED_WAITS=1 settle_reads "5" "0.7 0")" 0

# ---- Window bar bounds from the HomeScreen log (lib/tc_helpers.sh), both tag forms
wbar() {   # <logcat line>: what wbar_bounds prints on a 2560px screen with S2 = 840..2560
  bash -c '
    S2_L=840; S2_R=2560; S2_T=95; S2_B=1280; DISP_W=2560; LINE=$2; . "$1/lib/tc_helpers.sh"
    sleep() { :; }
    sh_() { case "$*" in "logcat -d") printf "%s\n" "x D HomeScreen: other" "$LINE" ;; esac; }
    wbar_bounds' _ "$ROOT" "$1"
}
WB="WindowBar bounds : Rect(835, 0 - 905, 1185) - extra left: 0 - expansion bounds : Rect(835, 374 - 905, 810)"
eq "wbar: [::getEventBounds] tag (Connect S 14)" "$(wbar "11-14 10:28:47.563 1 1 D HomeScreen: [HS_2][CS14][::getEventBounds] $WB")" "1675 1745"
eq "wbar: [WindowBar::getEventBounds] tag" "$(wbar "11-14 10:28:47.563 1 1 D HomeScreen: [HS_2][X][WindowBar::getEventBounds] $WB")" "1675 1745"
eq "wbar: no log line = no Window bar" "$(wbar "x D HomeScreen: nothing")" ""

# ---- why the Camera did not show (lib/tc_helpers.sh), from ExtCamera log lines of a Connect S 14 bench unit
camerr() {   # <log lines>: what camera_stream_error prints
  bash -c 'LINES=$2; . "$1/lib/tc_helpers.sh"; sh_() { [ "$*" = "logcat -d" ] && printf "%s\n" "$LINES"; }; camera_stream_error' _ "$ROOT" "$1"
}
CL='I EXT_CAMERA_261114: ViewStateRepositoryImpl(33)[invokeSuspend] :: launchCamera ===> LaunchCameraEvent(launchType=1, openSettings=false)'
CE='I EXT_CAMERA_261114: CameraManagerRepositoryImpl(99)[onRVMStreamErrorReceived] :: onRVMStreamErrorReceived() incoming: PACKET_LOSS, pending: MAX, current: MAX'
CH='I EXT_CAMERA_261114: CameraManagerRepositoryImpl(4)[onHideCameraWindow] :: onHideCameraWindow'
eq "camera: stream error then hidden" "$(camerr "$(printf '%s\n' "$CL" "$CE" "$CH")")" "PACKET_LOSS"
eq "camera: error of an earlier launch is not reused" "$(camerr "$(printf '%s\n' "$CL" "$CE" "$CH" "$CL")")" ""
eq "camera: error but not hidden" "$(camerr "$(printf '%s\n' "$CL" "$CE")")" ""

# ---- 3-finger gestures (lib/gestures.sh): prebuilt frames, pushed once per gesture shape, replayed with cat
mt3_env() {   # <body>: lib/gestures.sh with a fake device under $TMP/dev (/data/local/tmp) and touchscreen $TMP/touch
  rm -rf "$TMP/dev" "$TMP/touch" "$TMP/mt3.calls" "$TMP/gr"; mkdir -p "$TMP/dev" "$TMP/gr"
  bash -c '
    T=$1; ROOT=$T/gr; PY=$3; TOUCH_DEV=/dev/input/event9; . "$2/lib/core.sh"; . "$2/lib/gestures.sh"
    map() { local c="$*"; c=${c//\/data\/local\/tmp/$T/dev}; echo "${c//> \/dev\/input\/event9/>> $T/touch}"; }   # a device node is not truncated by ">"
    sh_() { echo "sh $*" >> "$T/mt3.calls"; bash -c "$(map "$*")"; }
    fake_adb() { echo "adb $*" >> "$T/mt3.calls"; [ "$1" = push ] && cp -R "$2" "$(map "$3")"; }
    ADB=(fake_adb); MT3_FRAME=0
    eval "$4"' _ "$TMP" "$ROOT" "$PY" "$1"
}
mt3_env 'mt3_gesture 500 300 500 900 16 h && mt3_gesture 500 300 500 900 16 h'
eq "3 fingers: frames pushed once, replayed twice" "$(grep -c '^adb push' "$TMP/mt3.calls") $(wc -c < "$TMP/touch" | tr -d ' ')" "1 8736"
got=$("$PY" -I -c '
import struct, sys
b = open(sys.argv[1], "rb").read()[:14*24]
ev = [struct.unpack("<qqHHi", b[i:i+24])[2:] for i in range(0, len(b), 24)]
print(" ".join(str(v) for t, c, v in ev if c in (53, 54)), ev[-2], ev[-1])' "$TMP/touch")
eq "3 fingers: down frame side by side" "$got" "420 300 500 300 580 300 (1, 330, 1) (0, 0, 0)"
mt3_env 'mt3_gesture 500 600 1400 600 20 v'
eq "3 fingers: swipe fingers one above another" "$("$PY" -I -c '
import struct, sys
b = open(sys.argv[1], "rb").read()
ev = [struct.unpack("<qqHHi", b[i:i+24])[2:] for i in range(0, len(b), 24)]
pos = [v for t, c, v in ev if c in (53, 54)]
print(pos[:6], pos[-6:], len(b) // 24)' "$TMP/touch")" "[500, 480, 500, 600, 500, 720] [1400, 480, 1400, 600, 1400, 720] 222"

# ---- Checks keep the TC's variables: bash scope is dynamic, a scratch variable of a check that is not "local" overwrites
# the TC's own one (TC_W_1.0.74: expect_same_layout turned a2 = App 2's package into "20", the top of Map's frame)
got=$( LOG=/dev/null STOP_FILE="" PAUSE_FILE="" EVENTS=0 TOL=20; . "$ROOT/lib/core.sh"; . "$ROOT/lib/checks.sh"
  shot_and_snap() { :; }; fullscreen_status() { echo NONE; }; hs_drop() { :; }; record() { :; }; msg() { echo "$1"; }
  frame() { echo "990 20 2630 830"; }
  tc() { local a1=app.one a2=app.two a3=app.three b1=x; expect_same_layout Step3 "com.map=990 20 2630 830|"; echo "$a1 $a2 $a3 $b1"; }
  tc )
eq "checks keep the TC's variables" "$got" "app.one app.two app.three x"

# ---- tap_wbar: with the other app on screen it taps the gap between Map and that app, no neutral tap / log read
got=$( LOG=/dev/null STOP_FILE="" PAUSE_FILE="" EVENTS=0 FIXED_WAITS=1 MAP_PKG=map S2_L=140 S2_R=2630 S2_T=0 S2_B=850 DISP_W=3840
  . "$ROOT/lib/core.sh"; . "$ROOT/lib/device.sh"; . "$ROOT/lib/tc_helpers.sh"
  msg() { echo "$1"; }; settle() { :; }; task_positions() { :; }
  frame() { if [ "$1" = map ]; then echo "160 20 1800 830"; elif [ "$1" = guide ]; then echo "1830 20 2630 830"; fi; }   # no "case" inside $(...): bash < 5.2 cannot parse it
  sh_() { echo "$*"; }
  tap_wbar guide | grep "^input" )
eq "tap_wbar taps the gap between Map and the other app" "$got" "input tap 1815 425"

# ---- tap_wbar with only Map on screen (Map 3-Cell): the bar is in the gap between the app area edge and Map; nothing is
# tapped outside the app area (on CW that strip opened another app)
got=$( LOG=/dev/null STOP_FILE="" PAUSE_FILE="" EVENTS=0 FIXED_WAITS=1 MAP_PKG=map S2_L=140 S2_R=2630 S2_T=0 S2_B=850 DISP_W=3840
  . "$ROOT/lib/core.sh"; . "$ROOT/lib/device.sh"; . "$ROOT/lib/tc_helpers.sh"
  msg() { echo "$1"; }; settle() { :; }; task_positions() { :; }
  frame() { if [ "$1" = map ]; then echo "190 20 2630 830"; fi; }
  sh_() { echo "$*"; }
  tap_wbar media | grep -E "^(input|logcat)" | tr '\n' ' ' )
eq "tap_wbar taps the edge Window bar of a 3-Cell Map" "$got" "input tap 165 425 "

# ---- launch: when the webOS service refuses (display not in extend mode) the reason is in the run log
got=$( LOG=/dev/null STOP_FILE="" PAUSE_FILE="" EVENTS=0 FIXED_WAITS=1 USER_ID=10 WEBOS=com.lge.webos/.Main
  . "$ROOT/lib/core.sh"; . "$ROOT/lib/device.sh"
  msg() { echo "$1 $3"; }; settle() { :; }; log() { echo "$*"; }
  sh_() { if [ "$1 $2" = "logcat -d" ]; then echo "W wosp: launchWebosProjection() blocked: display is in Standard Mode"; elif [ "$1" = am ]; then echo "Status: ok"; fi; }
  launch com.lge.webos/.Main; launch com.other/.Main )
eq "launch logs why webOS refused to open" "$got" "  device.webos_blocked display is in Standard Mode"
got=$( LOG=/dev/null STOP_FILE="" PAUSE_FILE="" EVENTS=0 FIXED_WAITS=1 USER_ID=10 WEBOS=com.lge.webos/.Main
  . "$ROOT/lib/core.sh"; . "$ROOT/lib/device.sh"
  msg() { echo "$1"; }; settle() { :; }; log() { :; }
  sh_() { if [ "$1" = am ]; then echo "Status: ok"; fi; }
  launch com.lge.webos/.Main && echo ok )
eq "launch succeeds when webOS opens" "$got" "ok"

# ---- a variable set in checks is declared empty up front: a later step can read it when that step's run failed
got=$(python3 -I "$ROOT/lib/tc_loader.py" "$ROOT/auto-test.yaml" en | grep -A1 '^tc_W_1_0_94()' | tail -1)
eq "loader declares the variables set in checks" "$got" '  local __yt_n sw=""'

# ---- expect_same_layout with nothing saved fails instead of passing on an empty list
got=$( LOG=/dev/null STOP_FILE="" PAUSE_FILE="" EVENTS=0 TOL=20; . "$ROOT/lib/core.sh"; . "$ROOT/lib/checks.sh"
  shot_and_snap() { :; }; fullscreen_status() { echo NONE; }; hs_drop() { :; }; msg() { echo "$1"; }
  record() { echo "$2 $3"; }
  expect_same_layout Step10 "" )
eq "expect_same_layout fails without a saved layout" "$got" "FAIL checks.no_saved_layout"

echo "# $((N-FAILS))/$N passed"
[ "$FAILS" = 0 ]
