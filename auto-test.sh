#!/usr/bin/env bash
# HomeScreen - window layout / Window bar / positioning / resizing / launch / terminate / camera / full screen test cases
#   Connect Wide (CW/CWF)        : TC_W_1.0.1 .. TC_W_1.0.48   (Test Case HS for CW 26JUN04 UX 2.1.8; W_1.0.37 not scripted)
#   Connect Standard/Lite (CSL)  : TC_SL_1.0.1 .. TC_SL_1.0.59 (Test Case HS for CSL 26May15 UX 2.1.8)
#   The test cases (list, run order, steps) are read from auto-test.yaml next to this script (--tc-file: another file);
#   this script is the library they use (device readers, gestures, expect_* checks, report). See the top of the YAML.
#   Exit code: 0 PASS (N/A TCs do not count), 1 FAIL / BLOCKED / nothing applicable, 2 bad argument,
#              3 HomeScreen layout unreadable, 4 environment not ready (see --check), 130 interrupted.
#
# Usage: ./auto-test.sh [TC ...] [--tc-file FILE] [-s SERIAL] [--map-pkg PKG] [--app1 COMPONENT] [--landscape-app COMPONENT]
#                       [--video fail|all|none] [--apk Guide.apk] [--map3p-apk Map.apk] [--check] [--adb-root]
#                       [--app1-close C] [--app2 C] [--phone C] [--vehicle-control C] [--camera C]
#                       [--bt-music C] [--call C] [--manual C] [--gleo C]
#   App overrides (package or package/activity; empty = found on the device): --map-pkg Map/Navi, --app1 App 1 (media),
#   --app1-close App 1 of the launch/terminate TCs (appmarket), --app2 App 2 (radio), --landscape-app landscape-only
#   app, --map3p 3rd party Map, --phone / --vehicle-control (SL_1.0.59), --camera, --bt-music / --call / --manual
#   (W_1.0.46), --gleo (W_1.0.47).
#   TC: TC_W_1.0.5 / W1.0.5 / TC_SL_1.0.13 / SL1.0.13, or just 1.0.13 (family of the connected device).
#   Default: every test case of the device's family (CW -> TC_W, CS/CS14/CL -> TC_SL) in the order of the YAML file.
#   --tc-file F test case file (default: auto-test.yaml next to this script)
#   --check     only check this computer + the device (tools, adb, permissions, apps) and exit, nothing is changed
#   Nothing has to be granted by hand: on userdebug/eng builds adbd is restarted as root by itself when a 3-finger TC
#   is requested (--no-adb-root: never; --adb-root: always), runtime permissions of the test apps are granted, the
#   screen is kept on / unlocked during the run and restored afterwards.
#   --stop-file F  stop gracefully (vehicle state restored) as soon as file F exists - used by the GUI (autotest-gui),
#                  works on every OS (Windows cannot send Ctrl+C to a child process)
#   APKs next to this script are installed when needed: TestFullscreen.apk = HomeScreenGuide (com.hmg.homescreen.sample,
#   full screen TCs), FakeMap.apk = 3rd party Navi/Map (W_1.0.38, SL_1.0.47). --apk / --map3p-apk use other files.
#   Evidence: every checked step is screenshotted; a FAIL step also gets an annotated copy
#   (FAIL_<TC>_<step>.png: real app frames + expected app area + error text). Each TC is screen-recorded;
#   --video fail (default) keeps the video only for FAIL/BLOCKED TCs, all keeps every video, none disables it.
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

# Copies via zip/chat/Windows lose the exec bit: when started as "bash tc_fullscreen.sh", restore it so ./ works next time
if [ -f "$0" ] && [ ! -x "$0" ]; then
  if chmod +x "$0" 2>/dev/null; then echo "Đã cấp quyền thực thi cho $0 (lần sau chạy được bằng ./$(basename "$0"))"
  else echo "Không cấp được quyền thực thi cho $0 (ổ đĩa noexec hoặc không phải chủ file) - tiếp tục chạy bằng bash"; fi
fi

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
# APKs shipped in the script's folder (works wherever the folder is copied)
SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
GUIDE_APK_DEFAULT="$SCRIPT_DIR/TestFullscreen.apk"   # HomeScreenGuide (com.hmg.homescreen.sample)
M3P_APK_DEFAULT="$SCRIPT_DIR/FakeMap.apk"            # 3rd party Navi/Map; if its package is not M3P_DEFAULT's, the APK's own package is used
M3P=""; M3P2=""; M3P_APK=""; M3P_APK_GIVEN=0; M3P_GIVEN=0
TOAST_RESIZE="This app can only be used at the current screen size."   # CW   # double tap on a landscape-only app
TOAST_RESIZE_SL="This app can only be used in full screen."   # CS/CL: double tap on a landscape-only app
TOAST_NAVI_CLOSE="This app is required for driving and cannot be closed."                       # swipe down on Navi
TOAST_MEDIA_CLOSE="This screen provides essential vehicle functions and cannot be closed."      # swipe down on the default Media home
APK=""; SERIAL=""; VIDEO=fail; CHECK_ONLY=0; ADB_ROOT=0; NO_ADB_ROOT=0; STOP_FILE=""
# VHAL properties (hmg.car VehicleConnectPropertyIds)
P_GEAR=557875794          # GEAR_POSITION: 0 = P, other = not P
P_SAFETY=557876021        # VEHICLE_SAFETY_MODE: 1 = ON, 0 = OFF (EV: OFF -> confirmation popup)
P_SAFETY_READY=557876022  # VEHICLE_SAFETY_MODE_ERROR_TYPE: 1 = READY
P_STAY=557875574          # HEV_STAYMODE: 1 = ON (HEV/PHEV gate for S1+S2)
TC_FILE="$SCRIPT_DIR/auto-test.yaml"   # test cases (--tc-file)
ARGS_TCS=()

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
    --video) VIDEO="$2"; shift 2 ;;
    --check) CHECK_ONLY=1; shift ;;
    --adb-root) ADB_ROOT=1; shift ;;
    --no-adb-root) NO_ADB_ROOT=1; shift ;;
    --stop-file) STOP_FILE="$2"; shift 2 ;;
    -h|--help) sed -n '2,/^set -u/p' "$0" | sed '$d'; exit 0 ;;
    *1.0.*) ARGS_TCS+=("$1"); shift ;;
    *) echo "Unknown arg: $1 (xem: $0 --help)"; exit 2 ;;
  esac
done
case "$VIDEO" in fail|all|none) ;; *) echo "--video phải là fail, all hoặc none"; exit 2 ;; esac

# Git Bash / MSYS on Windows rewrites arguments that look like paths (/sdcard/... -> C:/Program Files/Git/sdcard/...)
case "$(uname -s 2>/dev/null)" in MINGW*|MSYS*|CYGWIN*) export MSYS_NO_PATHCONV=1 MSYS2_ARG_CONV_EXCL='*' ;; esac
# Python 3 is "python3" on Linux/macOS, often only "python" on Windows. Pick the first one that really runs Python >= 3.6:
# Windows has "python3.exe" / "python.exe" Store stubs that only open the Microsoft Store.
PY=python3
for c in python3 python; do
  "$c" -c 'import sys; sys.exit(sys.version_info < (3, 6))' >/dev/null 2>&1 && { PY=$c; break; }
done

# Test cases: the YAML file becomes one tc_<arg>() function per test case (setup, steps: action/run/checks, cleanup),
# plus W_TCS / SL_TCS (run order) and tc_drive. A broken file stops here with "file:line: reason".
"$PY" -c 'import sys; sys.exit(sys.version_info < (3, 6))' >/dev/null 2>&1 || {
  echo "[LỖI] Cần Python 3 (>= 3.6) để đọc file test case $TC_FILE - cài Python 3 rồi chạy lại (xem: $0 --check)"; exit 4; }
[ -f "$TC_FILE" ] || { echo "[LỖI] Không thấy file test case: $TC_FILE (đặt auto-test.yaml cạnh script hoặc dùng --tc-file)"; exit 2; }
# (the reader is kept in a variable, not in a heredoc inside $(...): bash 3.2 on macOS mis-parses quotes there)
IFS= read -r -d '' TC_LOADER <<'PYEOF' || true
import re, sys

# auto-test.yaml -> bash: one tc_<arg>() function per test case + W_TCS / SL_TCS / tc_drive.
# Reads the subset of YAML the file uses (no PyYAML needed): mappings, "- " lists, [a, b] lists, plain / 'single' /
# "double" quoted scalars, | and |- blocks, # comments. Errors: "file:line: message" on stderr, exit code 1.

PATH = sys.argv[1]


class Err(Exception):
    pass


class Node:
    __slots__ = ("v", "line")

    def __init__(self, v, line):
        self.v, self.line = v, line


def load(text):
    raw = text.replace("\r\n", "\n").replace("\t", "    ").split("\n")
    lines = []   # [indent, content, lineno, rawline]
    for no, l in enumerate(raw, 1):
        s = l.strip()
        if not s or s.startswith("#"):
            lines.append([None, "", no, l]); continue
        lines.append([len(l) - len(l.lstrip(" ")), l.strip(), no, l])
    pos = [0]

    def skip():
        while pos[0] < len(lines) and lines[pos[0]][0] is None:
            pos[0] += 1

    def peek():
        skip()
        return lines[pos[0]] if pos[0] < len(lines) else None

    def strip_comment(s):
        q = None
        for i, c in enumerate(s):
            if q:
                if c == q:
                    if q == "'" and i + 1 < len(s) and s[i + 1] == "'": continue
                    q = None
                elif q == '"' and c == "\\": pass
            elif c in "'\"" and (i == 0 or s[i - 1] in " [,:"):
                q = c
            elif c == "#" and (i == 0 or s[i - 1] == " "):
                return s[:i].rstrip()
        return s

    def scalar(s, no):
        s = s.strip()
        if s.startswith("'"):
            if not s.endswith("'") or len(s) < 2: raise Err(f"{no}: thiếu dấu ' đóng chuỗi")
            body = s[1:-1]
            if re.search(r"(?<!')'(?!')", body.replace("''", "")): raise Err(f"{no}: dấu ' trong chuỗi '...' phải viết thành ''")
            return body.replace("''", "'")
        if s.startswith('"'):
            out, i = [], 1
            esc = {'"': '"', "\\": "\\", "/": "/", "n": "\n", "t": "\t", "0": "\0", " ": " ", "$": "\\$"}
            while i < len(s):
                c = s[i]
                if c == "\\" and i + 1 < len(s):
                    if s[i + 1] not in esc: raise Err(f'{no}: chuỗi "..." không hỗ trợ \\{s[i + 1]} (dùng chuỗi \'...\')')
                    out.append(esc[s[i + 1]]); i += 2; continue
                if c == '"':
                    if s[i + 1:].strip(): raise Err(f"{no}: có ký tự sau dấu \" đóng chuỗi")
                    return "".join(out)
                out.append(c); i += 1
            raise Err(f'{no}: thiếu dấu " đóng chuỗi')
        if s.startswith("[") :
            if not s.endswith("]"): raise Err(f"{no}: danh sách [..] phải nằm trên một dòng")
            inner = s[1:-1].strip()
            if not inner: return []
            items, cur, q = [], "", None
            for c in inner:
                if q:
                    cur += c
                    if c == q: q = None
                elif c in "'\"":
                    q = c; cur += c
                elif c == ",":
                    items.append(cur); cur = ""
                else:
                    cur += c
            items.append(cur)
            return [Node(scalar(x, no), no) for x in items]
        if s in ("~", "null"): return None
        if s.startswith(("{", "&", "*", "!", ">", "|")): raise Err(f"{no}: cú pháp YAML không hỗ trợ: {s[:20]}")
        return s

    def block_scalar(ind, mode, no):
        out = []
        content_ind = None
        while pos[0] < len(lines):
            i, c, n, r = lines[pos[0]]
            if r.strip() == "":
                out.append(""); pos[0] += 1; continue
            li = len(r) - len(r.lstrip(" "))
            if li <= ind: break
            if content_ind is None: content_ind = li
            if li < content_ind: raise Err(f"{n}: thụt lề trong khối | không đều")
            out.append(r[content_ind:]); pos[0] += 1
        while out and out[-1] == "": out.pop()
        text = "\n".join(out)
        return text if mode == "|-" else text + "\n"

    KEY = re.compile(r'^([A-Za-z_][A-Za-z0-9_-]*)\s*:(?:\s+(.*))?$')

    def value_after(rest, ind, no):
        rest = strip_comment(rest or "").strip()
        if rest in ("|", "|-"):
            pos[0] += 1
            return Node(block_scalar(ind, rest, no), no)
        pos[0] += 1
        if rest:
            return Node(scalar(rest, no), no)
        nxt = peek()
        if nxt and nxt[0] > ind:
            return block(nxt[0])
        if nxt and nxt[0] == ind and (nxt[1] == "-" or nxt[1].startswith("- ")):
            return block(ind)
        return Node(None, no)

    def block(ind):
        first = peek()
        if first[1] == "-" or first[1].startswith("- "):
            items = []
            while True:
                l = peek()
                if not l or l[0] < ind: break
                if l[0] > ind: raise Err(f"{l[2]}: thụt lề sai")
                if not (l[1] == "-" or l[1].startswith("- ")): break
                rest = l[1][1:].strip()
                no = l[2]
                if not rest:
                    pos[0] += 1
                    nxt = peek()
                    items.append(block(nxt[0]) if nxt and nxt[0] > ind else Node(None, no)); continue
                if KEY.match(strip_comment(rest)) and not rest.startswith(("'", '"')):
                    # "- key: v" : a mapping whose first key sits after the dash
                    l[0] = ind + (len(l[1]) - len(rest)); l[1] = rest
                    items.append(block(l[0])); continue
                if strip_comment(rest) in ("|", "|-"):
                    pos[0] += 1; items.append(Node(block_scalar(ind, strip_comment(rest), no), no)); continue
                pos[0] += 1
                items.append(Node(scalar(strip_comment(rest), no), no))
            return Node(items, first[2])
        d = {}
        while True:
            l = peek()
            if not l or l[0] < ind: break
            if l[0] > ind: raise Err(f"{l[2]}: thụt lề sai")
            if l[1] == "-" or l[1].startswith("- "): break
            m = KEY.match(strip_comment(l[1]))
            if not m: raise Err(f"{l[2]}: cần dạng 'khoá: giá trị': {l[1][:40]}")
            k = m.group(1)
            if k in d: raise Err(f"{l[2]}: khoá '{k}' bị lặp")
            d[k] = value_after(m.group(2), ind, l[2])
        return Node(d, first[2])

    if peek() is None: raise Err("1: file rỗng")
    root = block(peek()[0])
    if peek() is not None: raise Err(f"{peek()[2]}: thụt lề sai")
    return root


def text_list(node, what):
    """str or list of str -> list of str"""
    if node is None or node.v is None: return []
    if isinstance(node.v, str): return [node.v]
    if isinstance(node.v, list):
        out = []
        for it in node.v:
            if not isinstance(it.v, str): raise Err(f"{it.line}: mỗi dòng của '{what}' phải là một chuỗi lệnh")
            out.append(it.v)
        return out
    raise Err(f"{node.line}: '{what}' phải là chuỗi hoặc danh sách chuỗi")


def sq(s):
    return "'" + s.replace("'", "'\\''") + "'"


TC_KEYS = {"id", "arg", "platform", "drive", "requires", "title", "description", "setup", "steps", "cleanup"}
STEP_KEYS = {"action", "run", "checks", "step"}


def compile_(root):
    if not isinstance(root.v, dict) or "test_cases" not in root.v:
        raise Err("1: thiếu khoá 'test_cases:'")
    tcs = root.v["test_cases"]
    if not isinstance(tcs.v, list) or not tcs.v: raise Err(f"{tcs.line}: 'test_cases' phải là danh sách test case")
    out, fam, drives, seen = [], {"W": [], "SL": []}, [], {}
    for tc in tcs.v:
        if not isinstance(tc.v, dict): raise Err(f"{tc.line}: mỗi test case phải có dạng '- id: ...'")
        d = tc.v
        for k in d:
            if k not in TC_KEYS: raise Err(f"{d[k].line}: khoá '{k}' không hợp lệ (dùng: {', '.join(sorted(TC_KEYS))})")
        if "id" not in d or not isinstance(d["id"].v, str): raise Err(f"{tc.line}: test case thiếu 'id'")
        tid = d["id"].v
        arg = d["arg"].v if "arg" in d else re.sub(r"^TC_", "", tid)
        if not isinstance(arg, str) or not re.match(r"^(W|SL)_[0-9][0-9.]*$", arg):
            raise Err(f"{tc.line}: '{tid}': arg phải có dạng W_1.0.x hoặc SL_1.0.x (hoặc id TC_W_1.0.x)")
        if "arg" in d and tid != "TC_" + arg: raise Err(f"{tc.line}: id '{tid}' không khớp với arg '{arg}' (id phải là TC_{arg})")
        if arg in seen: raise Err(f"{tc.line}: '{tid}' trùng với test case ở dòng {seen[arg]}")
        seen[arg] = tc.line
        platform = d["platform"].v if "platform" in d else arg.split("_")[0]
        if platform != arg.split("_")[0]: raise Err(f"{d['platform'].line}: platform '{platform}' không khớp với '{arg}'")
        drive = (d["drive"].v if "drive" in d else "LHD/RHD") or "LHD/RHD"
        if drive not in ("LHD", "RHD", "LHD/RHD"): raise Err(f"{d['drive'].line}: drive phải là LHD, RHD hoặc LHD/RHD")
        if drive != "LHD/RHD": drives.append((arg, drive))
        steps = d.get("steps")
        if steps is None or not isinstance(steps.v, list) or not steps.v:
            raise Err(f"{tc.line}: '{tid}' thiếu 'steps' (danh sách bước)")
        fam[platform].append(arg)
        fn = "tc_" + arg.replace(".", "_")
        b = [f"# yaml:{tc.line} TC_{arg}", f"{fn}() {{", "  local __yt_n"]
        b += text_list(d.get("setup"), "setup")
        for st in steps.v:
            if not isinstance(st.v, dict): raise Err(f"{st.line}: mỗi bước phải là mapping (action / run / checks)")
            s = st.v
            for k in s:
                if k not in STEP_KEYS: raise Err(f"{s[k].line}: khoá '{k}' không hợp lệ trong bước (dùng: action, run, checks, step)")
            action = s["action"].v if "action" in s else None
            if action is not None and not isinstance(action, str): raise Err(f"{s['action'].line}: action phải là chuỗi")
            run, checks = text_list(s.get("run"), "run"), text_list(s.get("checks"), "checks")
            if action is None and not run and not checks: raise Err(f"{st.line}: bước rỗng")
            b.append(f"# yaml:{st.line} TC_{arg}")
            if action is not None:
                b.append(f'log "{action}"')
            if not checks:
                b += run; continue
            if not run:
                b += checks; continue
            name = s["step"].v if "step" in s else None
            if not name:
                m = re.match(r"^expect_\w+\s+([A-Za-z0-9_.]+)", checks[0])
                name = m.group(1) if m else (re.sub(r"^Step\s*([0-9]+[a-z]?).*", r"Step\1", action) if action and re.match(r"^Step\s*[0-9]", action) else "-")
            b.append("__yt_n=${#SUMMARY[@]}")
            b.append("if")
            b += run
            b.append("then")
            b += checks
            b.append(f"else yaml_step_failed {sq(name)} \"$__yt_n\" {sq(run[-1].splitlines()[0])}; fi")
        if d.get("cleanup") is not None:
            b.append(f"# yaml:{d['cleanup'].line} TC_{arg} cleanup")
            b += text_list(d.get("cleanup"), "cleanup")
        b.append("}")
        out += b
    out.append("W_TCS=(" + " ".join(fam["W"]) + ")")
    out.append("SL_TCS=(" + " ".join(fam["SL"]) + ")")
    out.append("tc_drive() {   # driver side a TC is written for (empty = both)")
    out.append('  case "$1" in')
    for a, dv in drives: out.append(f"    {a}) echo {dv} ;;")
    out.append("  esac")
    out.append("}")
    return "\n".join(out) + "\n"


try:
    try:
        text = open(PATH, encoding="utf-8-sig").read()
    except OSError as e:
        raise Err(f"0: không đọc được file: {e.strerror}")
    sys.stdout.write(compile_(load(text)))
except Err as e:
    no, _, msg = str(e).partition(": ")
    sys.stderr.write(f"{PATH}:{no}: {msg}\n")
    sys.exit(1)
PYEOF
TC_SRC=$("$PY" -I -c "$TC_LOADER" "$TC_FILE") || { echo "[LỖI] File test case không hợp lệ (xem dòng trên)"; exit 2; }
if ! tc_err=$("${BASH:-bash}" -n 2>&1 <<<"$TC_SRC"); then
  tc_line=$(echo "$tc_err" | grep -o 'line [0-9]*' | head -1 | tr -dc '0-9')
  tc_at=$(echo "$TC_SRC" | sed -n "1,${tc_line:-1}p" | grep '^# yaml:' | tail -1 | sed -E 's/^# yaml:([0-9]+) (.*)/\1 (\2)/')
  echo "[LỖI] $TC_FILE:${tc_at:-?}: lệnh bash sai cú pháp: $(echo "$tc_err" | head -1 | sed 's/^[^:]*: line [0-9]*: //')"
  exit 2
fi
eval "$TC_SRC"

ADB=(adb); [ -n "$SERIAL" ] && ADB=(adb -s "$SERIAL")
# Until the environment check has passed everything goes to a temporary folder (removed on exit): a run that stops at
# the check leaves nothing behind. make_result_dir creates TC_fullscreen_<date> only when the test cases really start.
TMP_ROOT=$(mktemp -d 2>/dev/null) || { TMP_ROOT="${TMPDIR:-/tmp}/tc_autotest_$$"; mkdir -p "$TMP_ROOT"; }
[ -d "$TMP_ROOT" ] && [ -w "$TMP_ROOT" ] || { echo "[LỖI] Không tạo được thư mục tạm ($TMP_ROOT)"; exit 4; }
trap '[ -n "${TMP_ROOT:-}" ] && rm -rf "$TMP_ROOT"' EXIT
ROOT=$TMP_ROOT
make_result_dir() {
  local base dest
  # current folder, else the script's folder, else home: whichever is writable
  for base in . "$SCRIPT_DIR" "${HOME:-}"; do [ -n "$base" ] && [ -d "$base" ] && [ -w "$base" ] && break; base=""; done
  [ -z "$base" ] && { log "[LỖI] Không có thư mục nào ghi được để lưu kết quả (thư mục hiện tại, $SCRIPT_DIR, \$HOME)"; exit 4; }
  dest="$base/TC_fullscreen_$(date +%Y%m%d_%H%M%S)"
  mkdir -p "$dest" || { log "[LỖI] Không tạo được thư mục kết quả $dest"; exit 4; }
  mv "$TMP_ROOT"/* "$TMP_ROOT"/.[!.]* "$dest"/ 2>/dev/null
  rm -rf "$TMP_ROOT"; TMP_ROOT=""
  ROOT=$dest; LOG="$ROOT/result.log"; OUT="$ROOT"
  [ "$base" != . ] && log "Thư mục hiện tại không ghi được -> lưu kết quả ở $ROOT"
  log "Thư mục kết quả: $ROOT"
}
LOG="$ROOT/result.log"
OUT="$ROOT"
SEP=$'\x1f'     # field separator of SUMMARY (never appears in messages, unlike "|")
SUMMARY=()      # "TC SEP Step SEP STATUS SEP msg SEP img"
WARNINGS=()
TC=""

log()  { echo "[$(date +%H:%M:%S)] $*" | tee -a "$LOG"; check_stop; }
# --stop-file: checked on every log line. In a $(...) subshell on_abort only ends the subshell, but the stop file stays,
# so the very next log line of the main shell stops the run too.
check_stop() {
  [ -n "$STOP_FILE" ] && [ -f "$STOP_FILE" ] && [ -z "${ABORTING:-}" ] || return 0
  ABORTING=1
  declare -F on_abort >/dev/null && on_abort
  echo "[$(date +%H:%M:%S)] Đã dừng theo yêu cầu"; exit 130
}
sh_()  { "${ADB[@]}" shell "$@" | tr -d '\r'; }
vhal() { sh_ dumpsys activity service CarService inject-vhal-event "$@" >> "$OUT/adb.log" 2>&1; }
dev()  { sh_ am broadcast -a homescreen_dev_mode --es value "$1" >> "$OUT/adb.log" 2>&1; }
ROWS=""   # set in main: TSV of every result for report.html
record() {
  local step="$1" st="$2" msg="$3" name img
  name=$([ "$step" = - ] && echo setup || echo "$step")
  log "  => $st $step: $msg"
  img="$OUT/$name.png"
  if [ "$st" != N/A ]; then
    [ -s "$img" ] || shot "$name"
    if [ "$st" != PASS ] && [ -s "$img" ]; then
      local fail="$ROOT/${st}_TC_${TC}_$name.png"
      annotate "$img" "$fail" "TC_$TC $step $st: $msg"
      img=$fail; log "  ảnh lỗi: $fail"
    fi
  else img=""; fi
  SUMMARY+=("$TC$SEP$step$SEP$st$SEP$msg$SEP$img")
  [ -n "$ROWS" ] && printf '%s\t%s\t%s\t%s\t%s\n' "$TC" "$step" "$st" "$msg" "${img#$ROOT/}" >> "$ROWS"
}
# A step of the YAML whose last "run" command failed: its checks were skipped. FAIL, unless the command recorded a result.
yaml_step_failed() {   # <step> <SUMMARY size before the step> <command>
  [ "${#SUMMARY[@]}" -gt "$2" ] && return
  record "$1" FAIL "thao tác không thực hiện được: $3"
}

# Copy of a screenshot with the real on-screen frames of the test apps, the app area (S2) and the error text
annotate() {
  local src="$1" dst="$2" text="$3" args=() p f
  [ -n "${S2_L:-}" ] && args+=("App area S2|$S2_L $S2_T $S2_R $S2_B|#ffd400")
  for p in "$MAP_PKG" "$GUIDE_PKG" "${APP1%%/*}" "${LAPP%%/*}"; do
    [ -z "$p" ] && continue; f=$(frame "$p"); [ -n "$f" ] && args+=("${p##*.}|$f|")
  done
  "$PY" -I - "$src" "$dst" "$text" "${args[@]}" <<'EOF' 2>/dev/null || cp "$src" "$dst"
import sys
from PIL import Image, ImageDraw, ImageFont
src, dst, text, rects = sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[4:]
im = Image.open(src).convert("RGB"); d = ImageDraw.Draw(im)
W, H = im.size; fs = max(18, H // 40)
def font(size):
    for f in ("/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf", "/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf"):
        try: return ImageFont.truetype(f, size)
        except Exception: pass
    return ImageFont.load_default()
F, Fs = font(fs), font(int(fs * 0.8))
colors = ["#ff3b30", "#34c759", "#0a84ff", "#ff9f0a", "#bf5af2"]
for i, r in enumerate(rects):
    label, box, color = (r.split("|") + [""])[:3]
    l, t, rr, b = map(int, box.split())
    color = color or colors[i % len(colors)]
    w = max(3, fs // 6)
    d.rectangle([l + w // 2, t + w // 2, rr - w // 2, b - w // 2], outline=color, width=w)
    tag = f"{label} x={l}..{rr} y={t}..{b}"
    ty = b - fs * 1.4 if label.startswith("App area") else t + w
    tw = d.textlength(tag, font=Fs)
    d.rectangle([l + w, ty, l + w + tw + 12, ty + fs], fill="black")
    d.text((l + w + 6, ty), tag, fill=color, font=Fs)
# error banner (wrapped)
words, lines, cur = text.split(), [], ""
for wd in words:
    if d.textlength(cur + " " + wd, font=F) > W - 40 and cur: lines.append(cur); cur = wd
    else: cur = (cur + " " + wd).strip()
lines.append(cur)
bh = (fs + 8) * len(lines) + 16
d.rectangle([0, 0, W, bh], fill=(160, 0, 0))
for i, ln in enumerate(lines): d.text((20, 8 + i * (fs + 8)), ln, fill="white", font=F)
im.save(dst)
EOF
}

# Screen recording of one test case. screenrecord stops by itself after 180 s, so a TC is recorded as consecutive
# segments /sdcard/tc_record_1.mp4, _2, ... until stop_record. Kept videos: TC_<tc>.mp4 (segments joined with ffmpeg when
# it is installed on this computer, otherwise TC_<tc>.mp4 + TC_<tc>_part2.mp4 ...).
REC_PID=""; REC_STOP=""
start_record() {
  [ "$VIDEO" = none ] && return
  [ -z "$MAIN_DISPLAY" ] && MAIN_DISPLAY=$(sh_ dumpsys SurfaceFlinger --display-id | awk '/^Display /{print $2; exit}')
  local w=$DISP_W h=$DISP_H
  if [ "$w" -gt 1920 ]; then h=$(( h * 1920 / w / 2 * 2 )); w=1920; fi   # size the AVC encoder accepts
  sh_ 'rm -f /sdcard/tc_record_*.mp4'
  REC_STOP="$ROOT/.rec_stop"; rm -f "$REC_STOP"
  (
    i=0
    while [ ! -f "$REC_STOP" ]; do
      i=$((i+1))
      "${ADB[@]}" shell screenrecord ${MAIN_DISPLAY:+--display-id "$MAIN_DISPLAY"} --size "${w}x${h}" --bit-rate 8000000 \
        --time-limit 180 "/sdcard/tc_record_$i.mp4" >/dev/null 2>&1 || break
    done
  ) &
  REC_PID=$!; sleep 1
}
stop_record() {   # $1 = keep (1/0)
  [ -z "$REC_PID" ] && return
  local k segs n=0 f parts=()
  : > "$REC_STOP"   # no new segment after this one
  for k in 1 2 3 4 5; do   # the next segment may still be starting on the device: interrupt until the loop has ended
    sh_ pkill -INT screenrecord >/dev/null 2>&1; sleep 1
    kill -0 "$REC_PID" 2>/dev/null || break
  done
  kill "$REC_PID" 2>/dev/null; wait "$REC_PID" 2>/dev/null; REC_PID=""; rm -f "$REC_STOP"
  if [ "$1" = 1 ]; then
    segs=$(sh_ 'ls /sdcard/tc_record_*.mp4 2>/dev/null' | sed -E 's/.*_([0-9]+)\.mp4$/\1/' | sort -n)
    for k in $segs; do
      n=$((n+1)); f="$OUT/.seg_$k.mp4"
      "${ADB[@]}" pull "/sdcard/tc_record_$k.mp4" "$f" >/dev/null 2>&1 && [ -s "$f" ] && parts+=("$f")
    done
    if [ ${#parts[@]} -eq 1 ]; then mv "${parts[0]}" "$OUT/TC_$TC.mp4"
    elif [ ${#parts[@]} -gt 1 ] && command -v ffmpeg >/dev/null 2>&1; then
      for f in "${parts[@]}"; do echo "file '$f'"; done > "$OUT/.segs.txt"
      if ffmpeg -loglevel error -y -f concat -safe 0 -i "$OUT/.segs.txt" -c copy "$OUT/TC_$TC.mp4" </dev/null 2>>"$OUT/adb.log"; then rm -f "${parts[@]}"
      else mv "${parts[0]}" "$OUT/TC_$TC.mp4"; k=1; for f in "${parts[@]:1}"; do k=$((k+1)); mv "$f" "$OUT/TC_${TC}_part$k.mp4"; done; fi
      rm -f "$OUT/.segs.txt"
    elif [ ${#parts[@]} -gt 1 ]; then
      mv "${parts[0]}" "$OUT/TC_$TC.mp4"; k=1; for f in "${parts[@]:1}"; do k=$((k+1)); mv "$f" "$OUT/TC_${TC}_part$k.mp4"; done
    fi
    for f in "$OUT/TC_$TC.mp4" "$OUT/TC_${TC}"_part*.mp4; do [ -f "$f" ] && log "  video: $f"; done
  fi
  sh_ 'rm -f /sdcard/tc_record_*.mp4'
}
tc_status() {   # overall status of one TC from SUMMARY
  local st=PASS r t s stt
  for r in "${SUMMARY[@]}"; do
    IFS=$SEP read -r t s stt _ <<<"$r"; [ "$t" = "$1" ] || continue
    case "$stt" in PASS) ;; N/A) [ $st = PASS ] && st=N/A ;; BLOCKED) [ $st = FAIL ] || st=BLOCKED ;; *) st=FAIL ;; esac
  done
  echo $st
}
join_why() { local out="$1"; shift; for w in "$@"; do out="$out; $w"; done; echo "$out"; }
abs() { echo $(( $1 < 0 ? -$1 : $1 )); }
near() { [ "$(abs $(( $1 - $2 )))" -le "${3:-$TOL}" ]; }

MAIN_DISPLAY=""
shot() {
  [ -z "$MAIN_DISPLAY" ] && MAIN_DISPLAY=$(sh_ dumpsys SurfaceFlinger --display-id | awk '/^Display /{print $2; exit}')
  "${ADB[@]}" exec-out screencap -p ${MAIN_DISPLAY:+-d "$MAIN_DISPLAY"} > "$OUT/$1.png" 2>/dev/null
}

########## Device readers ##########
# On-screen frame "l t r b" of a package (or package/activity) on the main display, from SurfaceFlinger
frame() {
  local key="$1/"; case "$1" in */*) key="$1#" ;; esac
  sh_ dumpsys SurfaceFlinger 2>/dev/null | awk -v pkg="$key" '
    /^Display [0-9]+ \(physical/ { n++; insec = (n == 1); next }
    /^Display [0-9]+ / && n > 0 { insec = 0 }
    insec && /- Output Layer/ { s=$0; sub(/.*Output Layer [0-9a-fx]+\(/, "", s); hit = (index(s, pkg) == 1) }
    insec && hit && /displayFrame=\[/ {
      s=$0; sub(/.*displayFrame=\[/, "", s); sub(/\].*/, "", s); split(s, a, " ")
      if (!f || a[1] < l) l=a[1]; if (!f || a[2] < t) t=a[2]; if (!f || a[3] > r) r=a[3]; if (!f || a[4] > b) b=a[4]; f=1 }
    END { if (f) print l, t, r, b }'
}

# Task bounds "l t r b" as reported by dumpsys activity (may be shifted, see header)
task_bounds() {
  sh_ dumpsys activity activities | awk -v pkg="$1" '
    /\* Task\{/ { hit = index($0, ":" pkg " ") > 0; next }
    hit && /mBounds=Rect\(/ { s=$0; sub(/.*mBounds=Rect\(/, "", s); gsub(/[(),-]/, " ", s); split(s, a, " "); print a[1], a[2], a[3], a[4]; exit }'
}

provider() { sh_ content call --user "$USER_ID" --uri "$PROVIDER" --method "$1" 2>/dev/null; }
fullscreen_status() { provider getFullscreenStatus | sed -n 's/.*fullscreenStatus=\([A-Z0-9]*\).*/\1/p'; }
# "pkg weight" per visible app, physical left-to-right
task_positions() { provider getTaskPosition | grep -o '\[[^],[]*, *[0-9]*\]' | sed -E 's#\[([^/]*)/[^,]*, *([0-9]+)\]#\1 \2#'; }
task_weight() { task_positions | awk -v p="$1" '$1 == p { print $2; exit }'; }
installed() { sh_ pm list packages --user "$USER_ID" | grep -q "^package:${1%%/*}$"; }
requested_orientation() {
  sh_ dumpsys activity activities | awk -v p=" $1/" '/\* Hist/ { hit = index($0, p) > 0 } hit && /requestedOrientation=/ { sub(/.*requestedOrientation=SCREEN_ORIENTATION_/, ""); print; exit }'
}

# Launch a component, or a package's launcher activity
launch() {
  local c="$1"
  case "$c" in */*) ;; *) c=$(sh_ cmd package resolve-activity --brief --user "$USER_ID" -a android.intent.action.MAIN -c android.intent.category.LAUNCHER "$c" | tail -1) ;; esac
  sh_ am start -W --user "$USER_ID" -n "$c" 2>&1 | grep -E '^(Status|Error)' | sed "s#^#  launch $c: #" >> "$LOG"
  sleep 2
}

# Read the layout model once
load_device_model() {
  USER_ID=$(sh_ am get-current-user)
  PRODUCT=$(sh_ getprop ro.product.name)
  case "$PRODUCT" in
    connect_w|connect_wide) PLATFORM=CW; FAMILY=W ;;
    connect_w_rs4|connect_w_rs4_cn) PLATFORM=CWF; FAMILY=W ;;
    connect_s) PLATFORM=CS; FAMILY=SL ;;
    connect_s_14) PLATFORM=CS14; FAMILY=SL ;;
    connect_l) PLATFORM=CL; FAMILY=SL ;;
    *) PLATFORM="OTHER($PRODUCT)"; FAMILY=NONE ;;
  esac
  case "$(sh_ getprop ro.product.hmg.eol.drive_type | tr a-z A-Z)" in RHD|RIGHT) DRIVE=RHD ;; *) DRIVE=LHD ;; esac
  EV_TYPE=$(sh_ getprop ro.product.hmg.eol.ev_type | tr a-z A-Z); EV_TYPE=${EV_TYPE:-UNKNOWN}
  BUILD_TYPE=$(sh_ getprop ro.build.type)
  read -r DISP_W DISP_H <<<"$(sh_ wm size | awk -F': ' '{v=$2} END{print v}' | tr 'x' ' ')"
  TOUCH_DEV=$(sh_ getevent -lp 2>/dev/null | awk '/^add device/{d=$4} /touchscreen/{print d; exit}'); TOUCH_DEV=${TOUCH_DEV:-/dev/input/event0}
  DENS=$(sh_ wm density | awk -F': ' '{v=$2} END{print v}'); DENS=${DENS:-160}
  # slotConfig parcel: int[] slotWidths (len, 1-Cell, 2-Cell), ...
  local sc; sc=$(provider getSlotConfig | sed -n 's/.*slotConfig=\([A-Za-z0-9+\/=]*\).*/\1/p')
  read -r _ CELL1 CELL2 _ <<<"$(echo "$sc" | b64d | od -A n -t d4 -v | tr -s ' \n' ' ')"
  # the app area must be read in the normal layout: a previous aborted run may have left full screen or the Camera on
  if [ "$CHECK_ONLY" = 0 ]; then leave_fullscreen; ensure_camera_off; fi   # --check changes nothing on the device
  read -r S2_L S2_T S2_R S2_B <<<"$(frame "$HOME_PKG/$HOME_PKG.HomeActivity")"
  TOL=$(( DENS * 20 / 160 ))    # 20dp tolerance
  BARW=$(( DENS * 30 / 160 ))   # max Window bar width (30dp on CW, 16..20dp on CSL)
}

########## Interaction ##########
# uiautomator: find node by regex on resource-id/text, tap its center (corrected to on-screen position)
tap_node() {
  local pattern="$1" name="$2" res i
  for i in 1 2 3; do
    sh_ uiautomator dump /sdcard/tc_ui.xml >/dev/null 2>&1
    "${ADB[@]}" pull /sdcard/tc_ui.xml "$OUT/ui_$name.xml" >/dev/null 2>&1
    res=$("$PY" -I - "$OUT/ui_$name.xml" "$pattern" <<'EOF'
import re, sys
import xml.etree.ElementTree as ET
try:
    root = ET.parse(sys.argv[1]).getroot()
except Exception:
    sys.exit()
pat = re.compile(sys.argv[2], re.I)
for n in root.iter("node"):
    if any(pat.search(n.get(k, "")) for k in ("resource-id", "text")):
        l, t, r, b = map(int, re.findall(r"\d+", n.get("bounds")))
        print(n.get("package"), (l + r) // 2, (t + b) // 2); break
EOF
)
    [ -n "$res" ] && break; sleep 1
  done
  [ -z "$res" ] && return 1
  local pkg x y dx=0 dy=0 f t
  read -r pkg x y <<<"$res"
  # only the Guide task is affected by the shifted-coordinate issue; popups (HomeScreen) are reported correctly
  if [ "$pkg" = "$GUIDE_PKG" ]; then
    f=$(frame "$pkg"); t=$(task_bounds "$pkg")
    if [ -n "$f" ] && [ -n "$t" ]; then read -r fl ft _ _ <<<"$f"; read -r tl tt _ _ <<<"$t"; dx=$((fl-tl)); dy=$((ft-tt)); fi
  fi
  { [ "$dx" != 0 ] || [ "$dy" != 0 ]; } && log "  (uiautomator lệch ${dx},${dy}px -> cộng bù)"
  log "  tap '$name' at $((x+dx)) $((y+dy))"
  sh_ input tap $((x+dx)) $((y+dy))
}

has_nodes() {   # every pattern is found in a single uiautomator dump
  local xml p
  sh_ uiautomator dump /sdcard/tc_ui.xml >/dev/null 2>&1
  xml=$(sh_ cat /sdcard/tc_ui.xml 2>/dev/null)
  for p in "$@"; do grep -q -E "$p" <<<"$xml" || return 1; done
}

SWIPE_DIST() { echo $(( DENS * 300 / 160 )); }   # > window_bar_event_trigger_width (200dp) + touch slop

# Window bar between Map and another app: swipe toward Map (other grows) or toward the other app (Map grows)
swipe_window_bar() {   # toward_map|toward_other  <other pkg>
  local m g x y dir
  m=$(frame "$MAP_PKG"); g=$(frame "$2")
  { [ -z "$m" ] || [ -z "$g" ]; } && { log "  không swipe được: Map/$2 không hiển thị"; return 1; }
  read -r ml _ mr _ <<<"$m"; read -r gl _ gr _ <<<"$g"
  if [ "$mr" -le "$gl" ]; then x=$(((mr+gl)/2)); dir=1; else x=$(((gr+ml)/2)); dir=-1; fi   # dir=+1: Map on the left
  [ "$1" = toward_map ] && dir=$((-dir))
  y=$(((S2_T+S2_B)/2))
  sh_ input swipe "$x" "$y" $((x + dir*$(SWIPE_DIST))) "$y" 500
  log "  swipe Window bar $1 from ($x,$y) by $((dir*$(SWIPE_DIST)))px"; sleep 2
}

# CSL: one app fills both cells; its Window bar sits on the driver-side edge. Pull it inward to bring back the
# previously hidden app (1-Cell + 1-Cell).
pull_edge_bar() {
  local pkg="$1" f x y dir
  f=$(frame "$pkg"); [ -z "$f" ] && return 1
  read -r al _ ar _ <<<"$f"
  if [ "$DRIVE" = RHD ]; then x=$(((ar+S2_R)/2)); dir=-1; else x=$(((S2_L+al)/2)); dir=1; fi
  y=$(((S2_T+S2_B)/2))
  sh_ input swipe "$x" "$y" $((x + dir*$(SWIPE_DIST))) "$y" 500
  log "  pull edge Window bar from ($x,$y) by $((dir*$(SWIPE_DIST)))px"; sleep 3
}

# ---- 3-finger gestures: the HomeScreen window swap needs 3 pointers, "input swipe" only has 1.
# Written as a type-B multi-touch sequence straight to the touchscreen (needs root/userdebug).
ensure_mt3() {
  MT3_DEV=/data/local/tmp/mt3_${TOUCH_DEV##*/}.sh
  sh_ "[ -x $MT3_DEV ] && echo ok" | grep -q ok && return 0
  local tmp="$ROOT/.mt3.sh"
  cat > "$tmp" <<'MT3'
#!/system/bin/sh
# mt3.sh X1 Y1 X2 Y2 STEPS : 3 fingers (120px apart in Y) move from (X1,Y1) to (X2,Y2)
D=__DEV__
x1=$1; y1=$2; x2=$3; y2=$4; n=${5:-20}
ev(){ sendevent $D $1 $2 $3; }
down(){ ev 3 47 $1; ev 3 57 $2; ev 3 53 $3; ev 3 54 $4; }
move(){ ev 3 47 $1; ev 3 53 $2; ev 3 54 $3; }
up(){ ev 3 47 $1; ev 3 57 -1; }
down 0 101 $x1 $((y1-120)); down 1 102 $x1 $y1; down 2 103 $x1 $((y1+120)); ev 1 330 1; ev 0 0 0
i=1
while [ $i -le $n ]; do
  x=$((x1+(x2-x1)*i/n)); y=$((y1+(y2-y1)*i/n))
  move 0 $x $((y-120)); move 1 $x $y; move 2 $x $((y+120)); ev 0 0 0
  i=$((i+1))
done
up 0; up 1; up 2; ev 1 330 0; ev 0 0 0
MT3
  sed -i.bak "s#__DEV__#$TOUCH_DEV#" "$tmp"; rm -f "$tmp.bak"
  "${ADB[@]}" push "$tmp" "$MT3_DEV" >/dev/null 2>&1; sh_ chmod 755 "$MT3_DEV"; rm -f "$tmp"
  sh_ "[ -x $MT3_DEV ] && echo ok" | grep -q ok
}
# 3 fingers on <pkg>'s window, swipe physically left|right
swipe3() {
  local pkg="$1" dir="$2" f l r x y dx
  ensure_mt3 || { log "  không tạo được cử chỉ 3 ngón (cần root)"; return 1; }
  f=$(frame "$pkg"); [ -z "$f" ] && { log "  không swipe 3 ngón được: $pkg không hiển thị"; return 1; }
  read -r l _ r _ <<<"$f"; x=$(((l+r)/2)); y=$(((S2_T+S2_B)/2)); dx=$(( DENS * 900 / 160 )); [ "$dir" = left ] && dx=$((-dx))
  [ $((x+dx)) -lt 0 ] && dx=$((-x+20)); [ $((x+dx)) -ge "$DISP_W" ] && dx=$((DISP_W-x-20))
  sh_ "$MT3_DEV" "$x" "$y" $((x+dx)) "$y" 25
  log "  swipe 3 ngón trên ${pkg##*.} $dir từ ($x,$y) $dx px"; sleep 3
}

# 3-finger double tap on <pkg>'s window (HomeScreen WindowDoubleTapHandler: 2 taps within TapTuning.doubleTapDurationMs=350ms).
# "sendevent" per event is too slow for that, so the whole down/up frames are prebuilt as binary input_event files
# and replayed with "cat" (same 3 fingers side by side as tests/automation three_finger_double_tap).
dtap3() {
  local pkg="$1" f l r x y tmp="$ROOT/.dtap"
  f=$(frame "$pkg"); [ -z "$f" ] && { log "  không double tap được: $pkg không hiển thị"; return 1; }
  read -r l _ r _ <<<"$f"; x=$(((l+r)/2)); y=$(((S2_T+S2_B)/2))
  mkdir -p "$tmp"; sh_ logcat -c
  "$PY" -I - "$x" "$y" "$tmp" <<'PYEOF' || return 1
import struct, sys
x, y, d = int(sys.argv[1]), int(sys.argv[2]), sys.argv[3]
ev = lambda t, c, v: struct.pack('<qqHHi', 0, 0, t, c, v)
down = b''.join(ev(3,47,s)+ev(3,57,700+s)+ev(3,53,x+dx)+ev(3,54,y) for s, dx in enumerate((-80,0,80))) + ev(1,330,1) + ev(0,0,0)
up = b''.join(ev(3,47,s)+ev(3,57,-1) for s in range(3)) + ev(1,330,0) + ev(0,0,0)
open(d+'/d3_down.bin','wb').write(down); open(d+'/d3_up.bin','wb').write(up)
PYEOF
  "${ADB[@]}" push "$tmp/d3_down.bin" /data/local/tmp/d3_down.bin >/dev/null 2>&1
  "${ADB[@]}" push "$tmp/d3_up.bin" /data/local/tmp/d3_up.bin >/dev/null 2>&1
  sh_ "E=$TOUCH_DEV; D=/data/local/tmp/d3_down.bin; U=/data/local/tmp/d3_up.bin; cat \$D > \$E; sleep 0.08; cat \$U > \$E; sleep 0.1; cat \$D > \$E; sleep 0.08; cat \$U > \$E"
  log "  double tap 3 ngón trên ${pkg##*.} tại ($x,$y)"
}
# a real Toast window ("System Toast" text toast, or a window of type TOAST) - not any line that merely contains "toast"
toast_shown() { sh_ dumpsys window windows | grep -qE 'Window\{[0-9a-f]+ u[0-9]+ (System )?Toast\}|System Toast|ty=TOAST'; }
# Text of the Toast window: its frame comes from dumpsys window ("System Toast"), its text from uiautomator --windows
# (U+2060 word joiners are inserted between the letters and are removed here)
toast_text() {
  # Frame of the Toast window: older builds print it on the "System Toast" line, newer ones on its "Frames:" line
  local fr; fr=$(sh_ dumpsys window windows | awk '/System Toast\}:/{t=1} t&&/frame=\[/{ if (match($0, /frame=\[[0-9-]+,[0-9-]+\]\[[0-9-]+,[0-9-]+\]/)) {print substr($0, RSTART+6, RLENGTH-6); exit} } /^    Window #/&&!/Toast/{t=0}')
  [ -z "$fr" ] && fr=$(sh_ dumpsys window windows | grep -o 'System Toast, frame=\[[0-9,]*\]' | head -1 | sed -E 's/.*frame=\[([0-9]+),([0-9]+),([0-9]+),([0-9]+)\]/[\1,\2][\3,\4]/')
  [ -z "$fr" ] && return 1
  sh_ uiautomator dump --windows /sdcard/tc_uw.xml >/dev/null 2>&1
  "${ADB[@]}" pull /sdcard/tc_uw.xml "$OUT/ui_toast.xml" >/dev/null 2>&1
  "$PY" -I - "$OUT/ui_toast.xml" "$fr" <<'PYEOF'
import sys, xml.etree.ElementTree as ET
try: root = ET.parse(sys.argv[1]).getroot()
except Exception: sys.exit(1)
for w in root.iter("window"):
    if w.get("bounds") == sys.argv[2]:
        t = [n.get("text") for n in w.iter() if n.get("text")]
        if t: print(" ".join(t).replace("⁠", "")); break
PYEOF
}
# expect_toast <step> [<expected messageKey from HomeScreen log> [<expected text, exact>]]
# Toast lasts ~3.5s: poll right after the gesture; the text is read while it is on screen
expect_toast() {
  local step="$1" key="${2:-}" want="${3:-}" i txt why=()
  for i in 1 2 3 4; do toast_shown && break; sleep 0.4; done
  if ! toast_shown; then shot "$step"; record "$step" FAIL "Không thấy Toast sau double tap"; return; fi
  shot "$step"; txt=$(toast_text)
  log "  Toast text: '${txt:-<không đọc được>}'"
  if [ -n "$key" ]; then
    sh_ logcat -d | grep -q "ShowToast(messageKey=$key)" || why+=("log HomeScreen không có ShowToast(messageKey=$key)")
  fi
  [ -n "$want" ] && [ "$txt" != "$want" ] && why+=("nội dung Toast '${txt:-<trống>}', mong đợi '$want'")
  [ -z "$txt" ] && why+=("không đọc được nội dung Toast")
  if [ ${#why[@]} -eq 0 ]; then record "$step" PASS "Toast: \"$txt\"${key:+ ($key)}"; else record "$step" FAIL "$(join_why "${why[@]}")"; fi
}

# 3 fingers (x-80, x, x+80) swipe down on <pkg>'s window -> HomeScreen closes it (needs > 50% progress of the swipe)
swipe3_down() {
  local pkg="$1" w="${2:-3}" f l r x y1 y2 h tmp="$ROOT/.sdf"
  f=$(frame "$pkg"); [ -z "$f" ] && { log "  không vuốt xuống được: $pkg không hiển thị"; return 1; }
  read -r l _ r _ <<<"$f"; x=$(((l+r)/2)); h=$((S2_B-S2_T)); y1=$((S2_T+h*24/100)); y2=$((S2_T+h*92/100))
  rm -rf "$tmp"; mkdir -p "$tmp"
  "$PY" -I - "$x" "$y1" "$y2" "$tmp" <<'PYEOF' || return 1
import struct, sys
x, y1, y2, d = int(sys.argv[1]), int(sys.argv[2]), int(sys.argv[3]), sys.argv[4]
ev = lambda t, c, v: struct.pack('<qqHHi', 0, 0, t, c, v)
dx = (-80, 0, 80); n = 16
def w(i, b): open('%s/f%02d.bin' % (d, i), 'wb').write(b)
w(0, b''.join(ev(3,47,s)+ev(3,57,900+s)+ev(3,53,x+o)+ev(3,54,y1) for s, o in enumerate(dx)) + ev(1,330,1) + ev(0,0,0))
for i in range(1, n+1):
    y = y1 + (y2-y1)*i//n
    w(i, b''.join(ev(3,47,s)+ev(3,53,x+o)+ev(3,54,y) for s, o in enumerate(dx)) + ev(0,0,0))
w(n+1, b''.join(ev(3,47,s)+ev(3,57,-1) for s in range(3)) + ev(1,330,0) + ev(0,0,0))
PYEOF
  sh_ rm -rf /data/local/tmp/sdf; "${ADB[@]}" push "$tmp" /data/local/tmp/sdf >/dev/null 2>&1
  sh_ "for f in /data/local/tmp/sdf/f*.bin; do cat \$f > $TOUCH_DEV; sleep 0.025; done"
  log "  vuốt xuống 3 ngón trên ${pkg##*.} tại x=$x, y $y1 -> $y2"; sleep "$w"
}

hide_bars() { tap_node 'id/immersive_mode_on$|hide.?system.?bars' hide || { record "$1" FAIL "không tìm thấy nút Hide SystemBars"; return 1; }; sleep 2; }
show_bars() { tap_node 'id/immersive_mode_off$|show.?system.?bars' show || { record "$1" FAIL "không tìm thấy nút Show SystemBars"; return 1; }; sleep 2; }

########## Expectations ##########
cells() {   # on-screen width -> cell count
  local w=$1
  if near "$w" "$CELL1"; then echo 1; elif near "$w" "$CELL2"; then echo 2; elif [ "$w" -gt "$CELL2" ]; then echo 3; else echo "?"; fi
}
cell_px() { [ "$1" = 1 ] && echo "$CELL1" || echo "$CELL2"; }

check_reported() {   # warn when dumpsys reports a different position than what is on screen
  local pkg="$1" f t
  f=$(frame "$pkg"); t=$(task_bounds "$pkg"); { [ -z "$f" ] || [ -z "$t" ]; } && return
  read -r fl _ fr _ <<<"$f"; read -r tl _ tr _ <<<"$t"
  if ! near "$fl" "$tl" || ! near "$fr" "$tr"; then
    log "  WARNING: dumpsys báo $pkg ở x=$tl..$tr nhưng trên màn hình ở x=$fl..$fr"
    WARNINGS+=("TC_$TC $2: dumpsys báo ${pkg##*.} x=$tl..$tr, thực tế x=$fl..$fr")
  fi
}

LAST_LAYOUT=""
# expect_layout <step> <driver pkg> <cells> [<passenger pkg> <cells>]
#   apps side by side in the app area, driver-side app on the driver side, Window bar between them,
#   cell widths from HomeScreen slot config, not in full screen.
expect_layout() {
  local step="$1" dp="$2" dc="$3" pp="${4:-}" pc="${5:-}" why=() fs d p l t r b dl dr pl pr
  shot "$step"; fs=$(fullscreen_status)
  d=$(frame "$dp"); [ -n "$pp" ] && p=$(frame "$pp")
  log "  ${dp##*.}: ${d:-<none>}  ${pp:+${pp##*.}: ${p:-<none>}}  fullscreen=$fs  tasks: $(task_positions | tr '\n' ' ')"
  { [ "$fs" = NONE ] || [ -z "$fs" ]; } || why+=("HomeScreen vẫn báo fullscreen=$fs")
  [ -z "$d" ] && why+=("${dp##*.} không hiển thị")
  [ -n "$pp" ] && [ -z "$p" ] && why+=("${pp##*.} không hiển thị")
  if [ -z "$pp" ] && [ "$(task_positions | wc -l | tr -d ' ')" -gt 1 ]; then why+=("còn app khác đang hiển thị: $(task_positions | awk '{printf "%s ", $1}')"); fi
  if [ ${#why[@]} -eq 0 ] || { [ -n "$d" ] && { [ -z "$pp" ] || [ -n "$p" ]; }; }; then
    local a; for a in "$dp:$dc:$d" ${pp:+"$pp:$pc:$p"}; do
      local pk=${a%%:*} rest=${a#*:}; local ec=${rest%%:*} fr=${rest#*:}
      [ -z "$fr" ] && continue
      read -r l t r b <<<"$fr"
      local c; c=$(cells $((r-l)))
      [ "$c" = "$ec" ] || why+=("${pk##*.} rộng $((r-l))px = ${c}-Cell, mong đợi ${ec}-Cell")
      local w; w=$(task_weight "$pk"); [ -z "$w" ] || [ "$w" = "$ec" ] || why+=("HomeScreen báo ${pk##*.} weight=$w, mong đợi $ec")
      { [ "$l" -ge $((S2_L-TOL)) ] && [ "$r" -le $((S2_R+TOL)) ]; } || why+=("${pk##*.} nằm ngoài vùng app S2 ($S2_L..$S2_R)")
    done
    if [ -n "$pp" ] && [ -n "$d" ] && [ -n "$p" ]; then
      read -r dl _ dr _ <<<"$d"; read -r pl _ pr _ <<<"$p"
      local left right; if [ "$DRIVE" = LHD ]; then left=$dr; right=$pl; else left=$pr; right=$dl; fi
      local gap=$((right-left)) room=$(( S2_R - S2_L - $(cell_px "$dc") - $(cell_px "$pc") ))
      if [ "$gap" -lt 0 ]; then why+=("${dp##*.} không nằm phía tài xế ($DRIVE)")
      else { [ "$gap" -gt 0 ] && [ "$gap" -le $((room > BARW ? room : BARW)) ]; } || why+=("khe Window bar bất thường: ${gap}px"); fi
    fi
  fi
  local desc="${dp##*.} ${dc}-Cell"; [ -n "$pp" ] && desc="$desc + ${pp##*.} ${pc}-Cell ($DRIVE: ${dp##*.} phía tài xế)"
  if [ ${#why[@]} -eq 0 ]; then record "$step" PASS "$desc"; else record "$step" FAIL "$(join_why "${why[@]}")"; fi
  LAST_LAYOUT="$dp=$d|${pp:+$pp=$p}"
  check_reported "$dp" "$step"; [ -n "$pp" ] && check_reported "$pp" "$step"
}

# expect_same_layout <step> <saved LAST_LAYOUT>: apps are back at exactly the same position as before
expect_same_layout() {
  local step="$1" saved="$2" why=() e
  shot "$step"
  local fs; fs=$(fullscreen_status); { [ "$fs" = NONE ] || [ -z "$fs" ]; } || why+=("HomeScreen vẫn báo fullscreen=$fs")
  IFS='|' read -ra items <<<"$saved"
  for e in "${items[@]}"; do
    [ -z "$e" ] && continue
    local pk=${e%%=*} before=${e#*=} now; now=$(frame "$pk")
    read -r a1 a2 a3 a4 <<<"$before"; read -r b1 b2 b3 b4 <<<"${now:-x x x x}"
    { [ -n "$now" ] && near "$a1" "$b1" && near "$a2" "$b2" && near "$a3" "$b3" && near "$a4" "$b4"; } \
      || why+=("${pk##*.} trước: ${before:-<none>}, sau: ${now:-<none>}")
  done
  if [ ${#why[@]} -eq 0 ]; then record "$step" PASS "Thoát full screen, các app về đúng vị trí như trước khi vào full screen"
  else record "$step" FAIL "$(join_why "${why[@]}")"; fi
}

# expect_full <step> S1S2|S2
expect_full() {
  local step="$1" want="$2" g fs why=()
  shot "$step"; g=$(frame "$GUIDE_PKG"); fs=$(fullscreen_status)
  log "  Guide on screen: ${g:-<none>}   fullscreen=$fs   S2=$S2_L..$S2_R   display=${DISP_W}x${DISP_H}"
  [ -z "$g" ] && { record "$step" FAIL "Guide không hiển thị"; return; }
  read -r gl gt gr gb <<<"$g"
  [ "$fs" = "$want" ] || why+=("HomeScreen báo fullscreen=$fs, mong đợi $want")
  if [ "$want" = S2 ]; then
    # whole app area (minus at most a Window bar strip)
    { near "$gl" "$S2_L" $((TOL+BARW)) && near "$gr" "$S2_R" $((TOL+BARW)); } \
      || why+=("Guide x=$gl..$gr, mong đợi phủ vùng S2 $S2_L..$S2_R")
  else
    # S1+S2: covers the app area and extends over S1 (whole display outside North America)
    { { [ "$gl" -le $((S2_L-TOL)) ] || [ "$gr" -ge $((S2_R+TOL)) ]; } && [ "$gl" -le $((S2_L+TOL)) ] && [ "$gr" -ge $((S2_R-TOL)) ]; } \
      || why+=("Guide x=$gl..$gr không phủ S1+S2 (S2=$S2_L..$S2_R, display 0..$DISP_W)")
  fi
  if [ ${#why[@]} -eq 0 ]; then record "$step" PASS "Guide full $want (x=$gl..$gr, y=$gt..$gb)"
  else record "$step" FAIL "$(join_why "${why[@]}")"; fi
  check_reported "$GUIDE_PKG" "$step"
}

expect_popup() {
  local step="$1"; sleep 1; shot "$step"
  if has_nodes 'id/btn_confirm' 'id/btn_cancel'; then
    record "$step" PASS "Hiện popup xác nhận safety mode (Full Screen Mode)"
  else record "$step" FAIL "Không thấy popup safety mode"; fi
}

########## Pre-condition / state ##########
# $1 = safety mode for EV (1: ON -> no popup, 0: OFF -> confirmation popup); $2 = dev mode (on|off)
precondition() {
  local devmode="${2:-on}"
  vhal 0x11600207 0
  vhal 0x11200402 '"true"'
  vhal 0x11400400 4
  vhal $P_GEAR 0 0
  case "$EV_TYPE" in HEV|PHEV) vhal $P_STAY 0 1 ;; *) vhal $P_SAFETY 0 "$1"; vhal $P_SAFETY_READY 0 1 ;; esac
  if [ "$devmode" = on ]; then dev enable; dev fullscreen_available:available; else dev disable; fi
  local pc="safety mode=$1, ready"; case "$EV_TYPE" in HEV|PHEV) pc="stay mode ON" ;; esac
  local fa=""; [ "$devmode" = on ] && fa=", fullscreen_available"
  log "  Pre-condition: gear P, $pc, dev mode $devmode$fa"
}

leave_fullscreen() {
  local fs; fs=$(fullscreen_status)
  if [ -n "$fs" ] && [ "$fs" != NONE ]; then tap_node 'id/immersive_mode_off$' reset_show >/dev/null; sleep 2; fi
}

# CW: close Guide, Map back to its default 2-Cell on the driver side
reset_W() {
  leave_fullscreen
  [ "$(task_weight "$MAP_PKG")" = 1 ] && [ -n "$(frame "$GUIDE_PKG")" ] && swipe_window_bar toward_other "$GUIDE_PKG" >/dev/null
  sh_ am force-stop --user "$USER_ID" "$GUIDE_PKG"
  [ -n "$LAPP" ] && sh_ am force-stop --user "$USER_ID" "${LAPP%%/*}"
  [ -n "$M3P" ] && sh_ am force-stop --user "$USER_ID" "${M3P%%/*}"; [ -n "$M3P2" ] && sh_ am force-stop --user "$USER_ID" "${M3P2%%/*}"
  for c in "$BTM" "$CALL" "$MAN" "$GLEO"; do [ -n "$c" ] && sh_ am force-stop --user "$USER_ID" "${c%%/*}"; done
  [ -n "$AX1" ] && sh_ am force-stop --user "$USER_ID" "${AX1%%/*}"; [ -n "$AX2" ] && sh_ am force-stop --user "$USER_ID" "${AX2%%/*}"
  sleep 2
  if [ "$(task_weight "$MAP_PKG")" = 1 ]; then
    local o; o=$(task_positions | awk -v p="$MAP_PKG" '$1 != p { print $1; exit }')
    [ -n "$o" ] && swipe_window_bar toward_other "$o" >/dev/null
  fi
  [ -z "$(frame "$MAP_PKG")" ] && launch "$MAP_PKG"   # HMG Navi back in the Map slot after a 3rd party Map was stopped
  # default home: Map 2-Cell on the driver side + media 1-Cell (relaunch media if the other app went away)
  if [ -z "$(task_weight "${APP1%%/*}")" ] && [ -n "$APP1" ]; then launch "$APP1"; fi
  # Map must sit on the driver side (a previous TC may have swapped the apps): compare it with the other app
  local o m ml ol; o=$(other_pkg)
  if [ -n "$o" ]; then
    m=$(frame "$MAP_PKG"); ol=$(frame "$o"); ml=${m%% *}; ol=${ol%% *}
    if [ -n "$ml" ] && [ -n "$ol" ]; then
      if { [ "$DRIVE" = LHD ] && [ "$ml" -gt "$ol" ]; } || { [ "$DRIVE" = RHD ] && [ "$ml" -lt "$ol" ]; }; then
        log "  Map đang ở sai phía tài xế -> swap lại"
        swipe3 "$MAP_PKG" $([ "$DRIVE" = LHD ] && echo left || echo right) >/dev/null
      fi
    fi
  fi
}

# CSL: App 1 1-Cell (passenger side) + Map 1-Cell (driver side)
reset_SL() {
  leave_fullscreen
  ensure_camera_off
  local c; for c in "$GUIDE_PKG" "${LAPP%%/*}" "${AX2%%/*}" "${M3P%%/*}" "${PHONE%%/*}" "${VC%%/*}"; do
    [ -n "$c" ] && sh_ am force-stop --user "$USER_ID" "$c"
  done
  first_boot
  launch "$APP1"
  if [ "$(task_positions | wc -l)" -lt 2 ]; then pull_edge_bar "${APP1%%/*}"; fi
  local pos; pos=$(task_positions | tr '\n' ' ')
  if [ "$(task_weight "$MAP_PKG")" != 1 ] || [ "$(task_weight "${APP1%%/*}")" != 1 ]; then
    log "  không dựng được trạng thái App 1 1-Cell + Map 1-Cell (tasks: $pos)"; return 1
  fi
  log "  Initial: ${APP1%%/*} 1-Cell + $MAP_PKG 1-Cell"
}

reset_SL_boot() {   # Connect S/L after "vehicle first boots": only Map, 2-Cell, no Window bar
  leave_fullscreen
  ensure_camera_off
  local c; for c in "$GUIDE_PKG" "${LAPP%%/*}" "${APP1%%/*}" "${AX2%%/*}" "${M3P%%/*}" "${PHONE%%/*}" "${VC%%/*}"; do
    [ -n "$c" ] && sh_ am force-stop --user "$USER_ID" "$c"
  done
  first_boot; FRESH_BOOT=1
}
SL_BOOT_TCS=" 1.0.1 1.0.2 1.0.3 1.0.4 1.0.5 1.0.6 1.0.7 1.0.8 1.0.9 1.0.10 1.0.11 1.0.12 1.0.23 1.0.28 1.0.29 1.0.32 1.0.33 1.0.46 1.0.48 1.0.49 1.0.50 1.0.51 1.0.52 1.0.59 "   # SL TCs that start from the first boot
reset_for() {
  case "$FAMILY" in
    W) reset_W ;;
    SL) case "$SL_BOOT_TCS" in *" ${TC#SL_} "*) reset_SL_boot ;; *) reset_SL ;; esac ;;
  esac
}

########## Connect S/L: Window bar helpers ##########
# The Window bar touch area is logged by HomeScreen on every touch ("WindowBar bounds : Rect(l, 0 - r, h)", x relative to
# the app area S2). A neutral tap OUTSIDE the app area (S1 strip left or right of S2) triggers that log; no log line =
# no Window bar on screen. The tap must never land inside S2: there it would hit an app, or the Window bar itself (= swap).
# Prints "<left> <right>" in SCREEN coordinates, nothing when there is no Window bar, "?" when it cannot be measured.
wbar_tap_x() {   # x of a free strip outside S2, empty when S2 spans the whole width
  if [ "$S2_L" -ge 6 ]; then echo $((S2_L/2))
  elif [ "$S2_R" -le $((DISP_W-6)) ]; then echo $(((S2_R+DISP_W)/2)); fi
}
wbar_bounds() {
  local x; x=$(wbar_tap_x)
  [ -z "$x" ] && { echo "?"; return; }
  sh_ logcat -c
  sh_ input tap "$x" $((S2_T+(S2_B-S2_T)*2/3)) >/dev/null 2>&1; sleep 1
  sh_ logcat -d | grep 'WindowBar::getEventBounds' | tail -1 | sed -E 's/.*WindowBar bounds : Rect\(([-0-9]+), [-0-9]+ - ([-0-9]+),.*/\1 \2/' | grep -E '^-?[0-9]+ -?[0-9]+$' | awk -v o="$S2_L" '{print $1+o, $2+o}'
}
# expect_wbar <step> none | middle | edge <left|right>   (middle = between two 1-Cell apps; edge = on the side of a 2-Cell app)
expect_wbar() {
  local step="$1" want="$2" side="${3:-}" b l r c
  b=$(wbar_bounds)
  if [ "$b" = "?" ]; then
    record "$step.wbar" BLOCKED "không đo được Window bar: vùng app S2 ($S2_L..$S2_R) phủ hết chiều ngang ${DISP_W}px, không có chỗ chạm an toàn ngoài app"
    return
  fi
  if [ "$want" = none ]; then
    if [ -z "$b" ]; then record "$step.wbar" PASS "Window bar không hiển thị"; else record "$step.wbar" FAIL "Window bar đang hiển thị (x=${b/ /..}), mong đợi không có"; fi
    return
  fi
  if [ -z "$b" ]; then record "$step.wbar" FAIL "không thấy Window bar"; return; fi
  read -r l r <<<"$b"; c=$(((l+r)/2))
  case "$want" in
    middle)
      if near "$c" $(((S2_L+S2_R)/2)) $((TOL+BARW)); then record "$step.wbar" PASS "Window bar ở giữa hai app (x=$l..$r)"
      else record "$step.wbar" FAIL "Window bar x=$l..$r không nằm giữa hai app (giữa vùng S2 là $(((S2_L+S2_R)/2)))"; fi ;;
    edge)
      if [ "$side" = left ]; then
        if [ "$c" -lt $(((S2_L+S2_R)/2-TOL-BARW)) ]; then record "$step.wbar" PASS "Window bar ở cạnh trái (x=$l..$r)"; else record "$step.wbar" FAIL "Window bar x=$l..$r không ở cạnh trái"; fi
      else
        if [ "$c" -gt $(((S2_L+S2_R)/2+TOL+BARW)) ]; then record "$step.wbar" PASS "Window bar ở cạnh phải (x=$l..$r)"; else record "$step.wbar" FAIL "Window bar x=$l..$r không ở cạnh phải"; fi
      fi ;;
  esac
}
drv_side() { [ "$DRIVE" = LHD ] && echo left || echo right; }   # driver side of the app area
oth_side() { [ "$DRIVE" = LHD ] && echo right || echo left; }

########## Helpers for the test cases (auto-test.yaml) ##########
# Swipe the Window bar to the physical left/right. LHD: Map on the left, so left = toward Map; RHD: the opposite.
# Prints the Map cell count expected afterwards (1: Map shrinks, 2: Map grows; unchanged at the limit)
swipe_bar_phys() {   # left|right <other pkg>
  local dir="$1" other="$2"
  if { [ "$dir" = left ] && [ "$DRIVE" = LHD ]; } || { [ "$dir" = right ] && [ "$DRIVE" = RHD ]; }; then
    swipe_window_bar toward_map "$other" >&2; echo 1
  else swipe_window_bar toward_other "$other" >&2; echo 2; fi
}
other_pkg() { task_positions | awk -v p="$MAP_PKG" '$1 != p { print $1; exit }'; }

tap_window_bar() {   # <other pkg>: tap in the gap between Map and the other app
  local m g ml mr gl gr x y
  m=$(frame "$MAP_PKG"); g=$(frame "$1")
  { [ -z "$m" ] || [ -z "$g" ]; } && { log "  không tap được Window bar: Map/$1 không hiển thị"; return 1; }
  read -r ml _ mr _ <<<"$m"; read -r gl _ gr _ <<<"$g"
  if [ "$mr" -le "$gl" ]; then x=$(((mr+gl)/2)); else x=$(((gr+ml)/2)); fi
  y=$(((S2_T+S2_B)/2)); sh_ input tap "$x" "$y"
  log "  tap Window bar tại ($x,$y)"; sleep 3
}

# App 1 on the driver side + Map on the other side; <cells> = App 1 cells at start (Map has the rest)
w_resize_setup() {   # <app cells 1|2>
  local a="${APP1%%/*}"
  launch "$APP1"; swipe3 "$MAP_PKG" $([ "$DRIVE" = LHD ] && echo right || echo left) >/dev/null
  [ "$1" = 2 ] && swipe_window_bar toward_map "$a" >/dev/null
  expect_layout Step1 "$a" "$1" "$MAP_PKG" $((3-$1))
}

# "Vehicle first boots": same reset as tests/automation/run_w.sh (force-stop HomeScreen, let it start again)
FRESH_BOOT=0   # 1 = reset_SL_boot has just done a first boot for this TC: the TC's own first_boot reuses it
first_boot() {
  if [ "$FRESH_BOOT" = 1 ]; then FRESH_BOOT=0; log "  first boot: vừa thực hiện khi reset, dùng lại ($(task_positions | tr '\n' ' '))"; return; fi
  sh_ am force-stop "$HOME_PKG"; sleep 10
  local i need=2; [ "$FAMILY" = SL ] && need=1
  for i in 1 2 3 4 5 6 7 8; do [ "$(task_positions | wc -l)" -ge $need ] && break; sleep 3; done
  sleep 2; log "  first boot: $(task_positions | tr '\n' ' ')"
}

# Map <mc>-Cell + App 1 (AX1) <3-mc>-Cell on screen; mc=1 means the Window bar was swiped toward Map
w_map_ax1() {   # <map cells 1|2>
  launch "$AX1"; [ "$1" = 1 ] && swipe_window_bar toward_map "${AX1%%/*}" >/dev/null
  return 0
}

# ---- Camera overlay (Connect S/L): window "CameraLayout" covers the app area; it hides the Window bar while it is shown ----
camera_overlay_frame() {   # "l t r b" of the on-screen CameraLayout layer, empty if off-screen or not shown
  local f
  f=$(sh_ dumpsys SurfaceFlinger 2>/dev/null | awk -v dw="$DISP_W" '
    /^Display [0-9]+ \(physical/ { n++; insec = (n == 1); next }
    /^Display [0-9]+ / && n > 0 { insec = 0 }
    insec && /- Output Layer/ { s=$0; sub(/.*Output Layer [0-9a-fx]+\(/, "", s); hit = (index(s, "CameraLayout#") == 1) }
    insec && hit && /displayFrame=\[/ { s=$0; sub(/.*displayFrame=\[/, "", s); sub(/\].*/, "", s); split(s, a, " "); if (a[3] > a[1] && a[1] >= 0 && a[3] <= dw) { print a[1], a[2], a[3], a[4]; exit } }')
  [ -n "$f" ] && { echo "$f"; return; }
  sh_ dumpsys window windows 2>/dev/null | awk -v dw="$DISP_W" '
    /Window\{.* CameraLayout\}/ { inw = 1; next }
    inw && /Window #/ { inw = 0 }
    inw && /Frames:.*frame=\[/ {
      s = $0; sub(/.*frame=\[/, "", s); sub(/\].*/, "", s); gsub(/\]\[/, " ", s); split(s, a, " ")
      if (a[3] > a[1] && a[1] >= 0 && a[3] <= dw) { print a[1], a[2], a[3], a[4]; exit }
    }'
}
# Camera has to cover the whole app area (3-Cell). If it never shows (e.g. the camera cannot be turned on on this device)
# the step is BLOCKED, not FAIL.
expect_camera_3cell() {
  local step="$1" want="${2:-3}" c="${CAM_DEFAULT%%/*}" f l r cw i
  [ -n "${CAM:-}" ] && c="${CAM%%/*}"
  for i in 1 2 3; do f=$(frame "$c"); [ -z "$f" ] && f=$(camera_overlay_frame); [ -n "$f" ] && break; sleep 1.5; done
  shot "$step"
  if [ -z "$f" ]; then record "$step" BLOCKED "Camera không lên màn hình (máy không bật được Camera)"; return 1; fi
  read -r l _ r _ <<<"$f"; cw=$((r-l))
  if [ "$want" = 2 ]; then
    if [ "$(cells "$cw")" = 2 ]; then record "$step" PASS "Camera 2-Cell (x=$l..$r)"; else record "$step" FAIL "Camera x=$l..$r (rộng ${cw}px), mong đợi 2-Cell"; fi
    return
  fi
  if [ "$(cells "$cw")" = 3 ] && near "$l" "$S2_L" $((TOL+BARW)); then record "$step" PASS "Camera 3-Cell (x=$l..$r)"
  else record "$step" FAIL "Camera x=$l..$r (rộng ${cw}px), mong đợi phủ vùng S2 $S2_L..$S2_R (3-Cell)"; fi
}
close_camera() {
  vhal $P_GEAR 0 0
  sh_ am force-stop --user "$USER_ID" "${CAM_DEFAULT%%/*}"
  [ -n "${CAM:-}" ] && sh_ am force-stop --user "$USER_ID" "${CAM%%/*}"
  if [ -n "$(camera_overlay_frame)" ]; then
    local pid; pid=$(sh_ pidof com.mobis.app.extcamera 2>/dev/null)
    [ -n "$pid" ] && sh_ kill "$pid" >/dev/null 2>&1
    local i; for i in 1 2 3 4 5; do [ -z "$(camera_overlay_frame)" ] && break; sleep 1; done
  fi
  sleep 2
}
ensure_camera_off() { [ -n "$(camera_overlay_frame)" ] && { log "  Camera đang bật -> đóng Camera trước khi chạy TC"; close_camera; }; }

# Guide replaces App 1 on the passenger side: Map 1-Cell (driver) + Guide 1-Cell (passenger)
sl_open_guide() { launch "$GUIDE_PKG"; expect_layout "$1" "$MAP_PKG" 1 "$GUIDE_PKG" 1; }

# On S/L one app fills both cells (Map hidden) and the Window bar sits at the driver-side edge; pulling it inward shows
# Map + App 1 as 1:1 with the Window bar in the middle. Swipe directions follow the TC wording (LHD right / RHD left = inward).
sl_a1() { echo "${APP1%%/*}"; }

# physical direction (left|right) pointing from <pkg>'s window toward the other side of the app area
sl_toward() { local f l r; f=$(frame "$1"); read -r l _ r _ <<<"$f"; if [ $(((l+r)/2)) -lt $(((S2_L+S2_R)/2)) ]; then echo right; else echo left; fi; }
sl_swap3() { swipe3 "$1" "$(sl_toward "$1")"; }

# Why a test case cannot run on this device (empty = applicable)
not_applicable() {
  local fam=${1%%_*} num=${1#*_}
  [ "$fam" = "$FAMILY" ] || { echo "platform $PLATFORM không thuộc bộ TC_$fam ($([ "$fam" = W ] && echo "Connect Wide" || echo "Connect Standard/Lite"))"; return; }
  local side; side=$(tc_drive "$1")   # "drive:" of the TC in the YAML file
  [ -n "$side" ] && [ "$side" != "$DRIVE" ] && { echo "TC dành cho $side, máy là $DRIVE"; return; }
  local miss=""
  case "$1" in   # apps a TC needs
    SL_1.0.5[5-6]) miss=$(app_missing "$AX2" "$LAPP") ;;
    SL_1.0.29|SL_1.0.30|SL_1.0.35|SL_1.0.39|SL_1.0.41|SL_1.0.45|SL_1.0.5[0-2]|SL_1.0.5[7-8]) miss=$(app_missing "$AX2") ;;
    SL_1.0.27|SL_1.0.3[3-7]|SL_1.0.46) miss=$(app_missing "$LAPP") ;;
    SL_1.0.59) miss=$(app_missing "$PHONE" "$VC") ;;
    SL_1.0.47) miss=$(app_missing "$M3P") ;;
    SL_1.0.3[89]|SL_1.0.4[0-3]) miss=$(app_missing "$CAM") ;;
  esac
  [ -n "$miss" ] && { echo "$miss"; return; }
  if is_fullscreen_tc "$1"; then   # only the full screen TCs depend on vehicle type / dev mode
    case "$EV_TYPE" in
      EV) ;;
      HEV|PHEV) case "$1" in W_1.0.7|W_1.0.8|SL_1.0.16|SL_1.0.17) echo "xe $EV_TYPE không có popup safety mode (chỉ EV)"; return ;; esac ;;
      *) echo "xe $EV_TYPE: HomeScreen không bao giờ cho full S1+S2"; return ;;
    esac
    case "$1" in SL_1.0.18|SL_1.0.19|SL_1.0.20) ;; *)
      [ "$BUILD_TYPE" = user ] && echo "build user: lệnh homescreen_dev_mode bị bỏ qua, không ép được fullscreen_available" ;;
    esac
  fi
  case "$1" in
    W_1.0.46) app_missing "$BTM" "$CALL" "$MAN" "$LAPP" "$AX2" ;;
    W_1.0.47) app_missing "$CALL" "$GLEO" "$LAPP" "$AX2" ;;
  esac
  case "$1" in   # App 1 (appmarket) / App 2 (radio) of the launch / terminate / camera TCs
    W_1.0.28|W_1.0.29|W_1.0.3[4-6]|W_1.0.4[1-3]) { [ -z "$AX1" ] || [ -z "$AX2" ]; } && { echo "không có App 1/App 2 (appmarket/radio) trên máy"; return; } ;;
    W_1.0.3[01]|W_1.0.44) [ -z "$AX1" ] && { echo "không có App 1 (appmarket) trên máy"; return; } ;;
    W_1.0.3[23]|W_1.0.39|W_1.0.40|W_1.0.48) [ -z "$AX2" ] && { echo "không có App 2 (radio) trên máy"; return; } ;;
  esac
  case "$1" in SL_1.0.15|SL_1.0.20|W_1.0.1|W_1.0.12|W_1.0.17|W_1.0.18|W_1.0.21|W_1.0.24|W_1.0.25|W_1.0.32|W_1.0.33|W_1.0.34|W_1.0.35|W_1.0.36|W_1.0.38) [ -z "$LAPP" ] && echo "không có app landscape-only trên máy (dùng --landscape-app)" ;; esac
}
app_missing() {
  local c
  for c in "$@"; do
    [ -z "$c" ] && { echo "thiếu app cần cho TC (không tìm thấy trên máy, xem dòng 'Apps:' trong log hoặc truyền tham số)"; return; }
    installed "${c%%/*}" || { echo "thiếu app ${c%%/*}"; return; }
  done
}
is_fullscreen_tc() { case "$1" in W_1.0.[5-9]|SL_1.0.1[3-9]|SL_1.0.20) return 0 ;; esac; return 1; }
# Connect Wide TCs that use the default media app (APP1)
needs_app1_w() { case "$1" in W_1.0.[23]|W_1.0.1[013-6]|W_1.0.19|W_1.0.2[0-3]|W_1.0.2[6-8]|W_1.0.3[23]|W_1.0.39|W_1.0.4[04-8]) return 0 ;; esac; return 1; }
# TCs whose gestures are written straight to the touchscreen (swipe3 / dtap3 / swipe3_down)
needs_touch() {
  case "$1" in
    W_1.0.1[3-8]|W_1.0.2[1-5]|W_1.0.28|W_1.0.38|W_1.0.4[3-7]) return 0 ;;
    SL_1.0.2[1-7]|SL_1.0.4[4-6]|SL_1.0.51|SL_1.0.5[5-9]) return 0 ;;
  esac
  return 1
}
# Can events be injected into the touchscreen? (a lone SYN_REPORT is harmless). Result cached in TOUCH_OK.
TOUCH_OK=""
touch_ok() {
  [ -z "$TOUCH_OK" ] && { sh_ "sendevent $TOUCH_DEV 0 0 0 2>/dev/null && echo ok" | grep -q ok && TOUCH_OK=1 || TOUCH_OK=0; }
  [ "$TOUCH_OK" = 1 ]
}

# report.html: every step with its screenshot, plus the video of each TC
write_report() {
  "$PY" -I - "$ROOT" "$1" "$PRODUCT $PLATFORM $DRIVE $EV_TYPE ${DISP_W}x${DISP_H}" "$(date '+%Y-%m-%d %H:%M')" <<'EOF'
import sys, os, html, collections
root, final, device, when = sys.argv[1:5]
rows = [l.rstrip("\n").split("\t") for l in open(os.path.join(root, ".rows.tsv"), encoding="utf-8") if l.strip()]
by = collections.OrderedDict()
for tc, step, st, msg, img in rows: by.setdefault(tc, []).append((step, st, msg, img))
color = {"PASS": "#1e8e3e", "FAIL": "#d93025", "BLOCKED": "#e37400", "N/A": "#80868b"}
def tc_status(items):
    s = [i[1] for i in items]
    return "FAIL" if "FAIL" in s else "BLOCKED" if "BLOCKED" in s else "N/A" if "N/A" in s else "PASS"
out = [f"""<!doctype html><html><head><meta charset="utf-8"><title>HomeScreen full screen test</title><style>
body{{font:14px/1.5 system-ui,sans-serif;margin:24px;background:#fafafa;color:#202124}}
h1{{font-size:20px}} h2{{font-size:16px;margin-top:28px}} .b{{color:#fff;padding:1px 8px;border-radius:4px;font-weight:600}}
table{{border-collapse:collapse;width:100%;background:#fff}} td,th{{border:1px solid #ddd;padding:6px 8px;vertical-align:top;text-align:left}}
img{{max-width:640px;width:100%;cursor:zoom-in;border:1px solid #ccc}} video{{max-width:960px;width:100%}}
</style></head><body><h1>HomeScreen full screen test — <span class="b" style="background:{color.get(final, '#333')}">{final}</span></h1>
<p>{html.escape(device)} · {when}</p>"""]
for tc, items in by.items():
    st = tc_status(items)
    out.append(f'<h2>TC_{tc} <span class="b" style="background:{color[st]}">{st}</span></h2>')
    d = os.path.join(root, f"TC_{tc}")
    vids = [f"TC_{tc}.mp4"] + sorted((f for f in (os.listdir(d) if os.path.isdir(d) else []) if f.startswith(f"TC_{tc}_part")),
                                     key=lambda f: int(f.rsplit("part", 1)[1].split(".")[0]))
    for v in vids:
        if os.path.exists(os.path.join(d, v)): out.append(f'<video controls preload="metadata" src="TC_{tc}/{v}"></video>')
    out.append("<table><tr><th>Step</th><th>Result</th><th>Detail</th><th>Screenshot</th></tr>")
    for step, s, msg, img in items:
        im = f'<a href="{img}" target="_blank"><img loading="lazy" src="{img}"></a>' if img else ""
        out.append(f'<tr><td>{html.escape(step)}</td><td><span class="b" style="background:{color.get(s, "#333")}">{s}</span></td><td>{html.escape(msg)}</td><td>{im}</td></tr>')
    out.append("</table>")
out.append("</body></html>")
open(os.path.join(root, "report.html"), "w", encoding="utf-8").write("\n".join(out))
EOF
}

########## Environment check: this computer + the device ##########
PF_ERR=0; PF_WARN=0
pf_ok()   { log "  [OK]       $*"; }
pf_warn() { log "  [CẢNH BÁO] $*"; PF_WARN=$((PF_WARN+1)); }
pf_err()  { log "  [LỖI]      $*"; PF_ERR=$((PF_ERR+1)); }

# base64 decode: GNU/Git Bash use -d, old macOS -D
b64d() { local f=-d; printf 'QQ==' | base64 -d >/dev/null 2>&1 || f=-D; base64 "$f" 2>/dev/null; }

# Package name declared in an APK (binary AndroidManifest.xml), read with Python only - no aapt / Android SDK needed
apk_package() {
  [ -f "$1" ] || return 1
  "$PY" -I - "$1" <<'PYEOF' 2>/dev/null
import struct, sys, zipfile
b = zipfile.ZipFile(sys.argv[1]).read("AndroidManifest.xml")
u16 = lambda o: struct.unpack_from("<H", b, o)[0]
u32 = lambda o: struct.unpack_from("<I", b, o)[0]
strings, pos = [], u16(2)
while pos + 8 <= len(b):
    ctype, hsize, csize = u16(pos), u16(pos + 2), u32(pos + 4)
    if ctype == 0x0001:                       # string pool
        count, flags, sstart = u32(pos + 8), u32(pos + 16), u32(pos + 20)
        for i in range(count):
            o = pos + sstart + u32(pos + hsize + 4 * i)
            if flags & 0x100:                 # UTF-8: char length, byte length, bytes
                o += 2 if b[o] & 0x80 else 1
                n = b[o]; o += 1
                if n & 0x80: n = ((n & 0x7f) << 8) | b[o]; o += 1
                strings.append(b[o:o + n].decode("utf-8", "replace"))
            else:                             # UTF-16
                n = u16(o); o += 2
                if n & 0x8000: n = ((n & 0x7fff) << 16) | u16(o); o += 2
                strings.append(b[o:o + 2 * n].decode("utf-16le", "replace"))
    elif ctype == 0x0102 and strings[u32(pos + 20)] == "manifest":   # <manifest package="...">
        astart, asize, acount = u16(pos + 24), u16(pos + 26), u16(pos + 28)
        for i in range(acount):
            a = pos + hsize + astart + i * asize
            if strings[u32(a + 4)] == "package": print(strings[u32(a + 8)]); sys.exit(0)
        sys.exit(1)
    pos += csize
sys.exit(1)
PYEOF
}

# Command that installs a missing tool on this OS
PKG_MGR=""; for m in apt-get dnf yum pacman zypper brew; do command -v "$m" >/dev/null 2>&1 && { PKG_MGR=$m; break; }; done
install_hint() {
  case "$(uname -s 2>/dev/null)" in MINGW*|MSYS*|CYGWIN*)
    case "$1" in
      adb) echo "tải Android SDK Platform-Tools (https://developer.android.com/tools/releases/platform-tools), giải nén, thêm thư mục đó vào PATH" ;;
      python3) echo "cài Python 3 từ https://www.python.org/downloads/ (tích 'Add python.exe to PATH'), tắt alias 'python' của Microsoft Store" ;;
      pillow) echo "$PY -m pip install --user pillow" ;;
      *) echo "cài Git for Windows bản đầy đủ (Git Bash có sẵn lệnh $1)" ;;
    esac; return ;;
  esac
  case "$1:$PKG_MGR" in
    adb:apt-get) echo "sudo apt-get install -y adb" ;;
    adb:dnf|adb:yum) echo "sudo $PKG_MGR install -y android-tools" ;;
    adb:pacman) echo "sudo pacman -S android-tools" ;;
    adb:zypper) echo "sudo zypper install android-tools" ;;
    adb:brew) echo "brew install --cask android-platform-tools" ;;
    adb:*) echo "tải Android SDK Platform-Tools (https://developer.android.com/tools/releases/platform-tools) và thêm vào PATH" ;;
    python3:apt-get) echo "sudo apt-get install -y python3" ;;
    python3:dnf|python3:yum|python3:zypper) echo "sudo $PKG_MGR install -y python3" ;;
    python3:pacman) echo "sudo pacman -S python" ;;
    python3:brew) echo "brew install python" ;;
    python3:*) echo "cài Python 3 (https://www.python.org/downloads/)" ;;
    pillow:apt-get) echo "sudo apt-get install -y python3-pil  (hoặc: $PY -m pip install --user pillow)" ;;
    pillow:dnf|pillow:yum) echo "sudo $PKG_MGR install -y python3-pillow" ;;
    pillow:pacman) echo "sudo pacman -S python-pillow" ;;
    pillow:zypper) echo "sudo zypper install python3-Pillow" ;;
    pillow:*) echo "$PY -m pip install --user pillow" ;;
    *:apt-get) echo "sudo apt-get install -y coreutils gawk sed grep" ;;
    *:brew) echo "brew install coreutils gawk gnu-sed grep" ;;
    *) echo "cài gói chứa lệnh $1 (coreutils / awk / sed / grep)" ;;
  esac
}

check_host() {
  log "Kiểm tra máy tính: $(uname -s 2>/dev/null) $(uname -m 2>/dev/null), bash $BASH_VERSION"
  local t
  for t in adb awk sed grep tr od base64 cut head tail sort wc date mkdir; do
    command -v "$t" >/dev/null 2>&1 || pf_err "thiếu lệnh '$t' -> $(install_hint "$t")"
  done
  command -v adb >/dev/null 2>&1 && pf_ok "adb: $(adb version 2>/dev/null | head -1) ($(command -v adb))"
  if ! command -v "$PY" >/dev/null 2>&1; then pf_err "thiếu Python 3 (dùng để tìm nút, đọc Toast, tạo cử chỉ 3 ngón, viết report) -> $(install_hint python3)"
  elif ! "$PY" -c 'import sys; sys.exit(sys.version_info < (3, 6))' >/dev/null 2>&1; then
    pf_err "'$PY' là $("$PY" --version 2>&1 | head -1), cần Python >= 3.6 -> $(install_hint python3)"
  else
    pf_ok "Python: $("$PY" --version 2>&1) ($(command -v "$PY"))"
    if "$PY" -c 'import PIL' >/dev/null 2>&1; then pf_ok "Pillow (vẽ khung app + lỗi lên ảnh FAIL)"
    else pf_warn "thiếu Pillow: ảnh FAIL không được vẽ khung/chữ lỗi (test vẫn chạy) -> $(install_hint pillow)"; fi
  fi
  [ "$(printf 'QQ==' | b64d)" = A ] || pf_err "lệnh base64 không giải mã được (cần 'base64 -d' hoặc 'base64 -D')"
  if [ "$VIDEO" != none ]; then
    if command -v ffmpeg >/dev/null 2>&1; then pf_ok "ffmpeg (ghép video TC dài hơn 180s thành 1 file)"
    else log "  [INFO]     không có ffmpeg: video TC dài hơn 180s được giữ thành nhiều phần (TC_x.mp4, TC_x_part2.mp4...)"; fi
  fi
}

# adb connection: exactly one usable device (or the one given with -s)
check_adb() {
  command -v adb >/dev/null 2>&1 || return 1
  adb start-server >/dev/null 2>&1
  local list n st
  list=$(adb devices 2>/dev/null | tr -d '\r' | awk 'NR > 1 && NF >= 2 { s = $2; if (s == "no") s = "no_permissions"; print $1, s }')
  if [ -n "$SERIAL" ]; then
    st=$(awk -v s="$SERIAL" '$1 == s { print $2 }' <<<"$list")
    [ -z "$st" ] && { pf_err "không thấy thiết bị '$SERIAL' (adb devices: $(echo $list))"; return 1; }
  else
    n=$(grep -c . <<<"$list")
    [ "$n" = 0 ] && { pf_err "không có thiết bị adb nào -> cắm cáp USB (hoặc 'adb connect <ip>:5555') và bật USB debugging"; return 1; }
    [ "$n" -gt 1 ] && { pf_err "có $n thiết bị adb, chọn một bằng -s SERIAL: $(awk '{printf "%s (%s)  ", $1, $2}' <<<"$list")"; return 1; }
    st=$(awk '{ print $2 }' <<<"$list")
  fi
  case "$st" in
    device) pf_ok "thiết bị adb: $(awk -v s="$SERIAL" 's == "" || $1 == s { print $1; exit }' <<<"$list")" ;;
    unauthorized) pf_err "thiết bị chưa cho phép máy này debug -> mở màn hình thiết bị, chấp nhận 'Allow USB debugging' (tích 'Always allow'), rồi chạy lại"; return 1 ;;
    offline) pf_err "thiết bị offline -> rút/cắm lại cáp, hoặc 'adb kill-server && adb start-server'"; return 1 ;;
    no_permissions) pf_err "Linux không cho user $(id -un 2>/dev/null) mở USB của thiết bị -> 'sudo apt-get install -y android-sdk-platform-tools-common' (udev rules) hoặc tạo /etc/udev/rules.d/51-android.rules, 'sudo usermod -aG plugdev $(id -un 2>/dev/null)', đăng nhập lại, cắm lại cáp"; return 1 ;;
    *) pf_err "thiết bị đang ở trạng thái '$st' (cần 'device')"; return 1 ;;
  esac
}

# --adb-root: restart adbd as root (userdebug / eng builds only)
adb_root_if_asked() {
  [ "$ADB_ROOT" = 1 ] || return 0
  [ "$(sh_ id -u 2>/dev/null)" = 0 ] && { pf_ok "adbd đã chạy với quyền root"; return 0; }
  log "  adb root ..."; "${ADB[@]}" root 2>&1 | tr -d '\r' | tee -a "$LOG" >/dev/null
  sleep 2; "${ADB[@]}" wait-for-device; sleep 3
  if [ "$(sh_ id -u 2>/dev/null)" = 0 ]; then pf_ok "adbd chạy với quyền root"
  else pf_warn "không chuyển được adbd sang root (bản build user không cho phép) - các TC 3 ngón có thể bị BLOCKED"; fi
}

# 3rd party Map: the default package, or the package of the APK (FakeMap.apk ships its own package name).
# An APK chosen with --map3p-apk always wins: its own package is used even when the default Fake Map is installed.
resolve_m3p() {
  [ -n "$M3P" ] && return 0
  local p; p=$(apk_package "${M3P_APK:-$M3P_APK_DEFAULT}")
  if [ "$M3P_APK_GIVEN" = 1 ] && [ -n "$p" ]; then installed "$p" && M3P=$p; return 0; fi
  if installed "${M3P_DEFAULT%%/*}"; then M3P=$M3P_DEFAULT; return 0; fi
  [ -n "$p" ] && installed "$p" && M3P=$p
  return 0
}

# Install an APK when it is needed and its package is missing (prints nothing on success)
install_apk() {   # <apk> <what>
  local out verify
  log "  Cài $2: $1"
  # "Verify apps over USB" can show a confirmation on the device: switch it off for the install, then restore it
  verify=$(sh_ settings get global verifier_verify_adb_installs 2>/dev/null)
  sh_ settings put global verifier_verify_adb_installs 0 >/dev/null 2>&1
  out=$("${ADB[@]}" install -r -d -g "$1" 2>&1 | tr -d '\r' | tail -1); log "    $out"
  case "$verify" in ''|null) ;; *) sh_ settings put global verifier_verify_adb_installs "$verify" >/dev/null 2>&1 ;; esac
  case "$out" in *Success*) return 0 ;; esac
  pf_warn "cài $2 thất bại ($out)"; return 1
}

# Grant every runtime permission an app requests, so no permission dialog covers the screen during a TC
grant_runtime_perms() {   # <pkg>
  [ -z "$1" ] || ! installed "$1" && return 0
  local perms
  perms=$(sh_ dumpsys package "${1%%/*}" | awk '/^ *requested permissions:/{f=1; next} f && /:$/{f=0} f && NF {print $1}' | tr '\n' ' ')
  [ -z "${perms// /}" ] && return 0
  sh_ "for p in $perms; do pm grant --user $USER_ID ${1%%/*} \$p >/dev/null 2>&1; done"
  log "  Cấp quyền runtime cho ${1%%/*}"
}

# Keep the screen on and unlocked during the run (a sleeping / locked screen breaks screenshots, taps and uiautomator)
STAYON_OLD=""
keep_screen_on() {
  STAYON_OLD=$(sh_ settings get global stay_on_while_plugged_in 2>/dev/null)
  case "$STAYON_OLD" in ''|null) STAYON_OLD=0 ;; esac
  { sh_ svc power stayon true; sh_ input keyevent KEYCODE_WAKEUP; sh_ wm dismiss-keyguard; } >/dev/null 2>&1
}
restore_screen() { [ -n "$STAYON_OLD" ] && sh_ settings put global stay_on_while_plugged_in "$STAYON_OLD" >/dev/null 2>&1; STAYON_OLD=""; }

# 3-finger gestures are written to the touchscreen: on userdebug/eng builds restart adbd as root by itself when needed
auto_root_for_touch() {
  local t need=0
  for t in "${TCS[@]}"; do [ "${t%%_*}" = "$FAMILY" ] && needs_touch "$t" && { need=1; break; }; done
  [ $need = 1 ] && [ "$NO_ADB_ROOT" = 0 ] && [ "$BUILD_TYPE" != user ] || return 0
  touch_ok && return 0
  if [ "$CHECK_ONLY" = 1 ]; then log "  [INFO]     chưa ghi được vào touchscreen: khi chạy thật script sẽ tự 'adb root' (build $BUILD_TYPE)"; return 0; fi
  log "Cử chỉ 3 ngón cần root -> tự chuyển adbd sang root"
  ADB_ROOT=1; adb_root_if_asked; TOUCH_OK=""
}

check_device() {
  log "Kiểm tra thiết bị"
  local uid miss g gp mp
  uid=$(sh_ id -u 2>/dev/null)
  if [ "$FAMILY" = NONE ]; then pf_err "ro.product.name='$PRODUCT' không phải Connect Wide / Standard / Lite: không có TC nào chạy được"
  else pf_ok "platform $PLATFORM ($PRODUCT), $DRIVE, xe $EV_TYPE, build $BUILD_TYPE, user $USER_ID, adbd uid=$uid"; fi
  if [ -n "$(sh_ pidof "$HOME_PKG" 2>/dev/null)" ]; then pf_ok "HomeScreen ($HOME_PKG) đang chạy"
  else pf_err "HomeScreen ($HOME_PKG) không chạy - bật màn hình / đợi thiết bị khởi động xong"; fi
  if [ -n "${CELL1:-}" ] && [ -n "${CELL2:-}" ]; then pf_ok "HomeScreen provider: 1-Cell=${CELL1}px 2-Cell=${CELL2}px"
  else pf_err "không đọc được getSlotConfig từ $PROVIDER (adb shell không có quyền 'content call' hoặc HomeScreen chưa sẵn sàng)"; fi
  if [ -n "${S2_L:-}" ]; then pf_ok "vùng app S2: x=$S2_L..$S2_R y=$S2_T..$S2_B (màn hình ${DISP_W}x${DISP_H})"
  else pf_err "không thấy cửa sổ HomeActivity trên màn hình (màn hình tắt, hoặc app khác đang che toàn màn hình)"; fi
  miss=$(sh_ 'for t in am pm cmd content input uiautomator screencap dumpsys getevent sendevent; do command -v $t >/dev/null 2>&1 || echo $t; done' | tr '\n' ' ')
  [ -z "${miss// /}" ] && pf_ok "lệnh trên thiết bị: am pm cmd content input uiautomator screencap dumpsys getevent sendevent" \
    || pf_err "thiết bị thiếu lệnh: $miss"
  if [ "$VIDEO" != none ]; then
    sh_ 'command -v screenrecord >/dev/null 2>&1 && echo ok' | grep -q ok && pf_ok "screenrecord (video từng TC)" \
      || pf_warn "thiết bị không có screenrecord -> không có video (dùng --video none để tắt cảnh báo)"
  fi
  sh_ 'touch /sdcard/.tc_w && rm /sdcard/.tc_w && echo ok' | grep -q ok && pf_ok "ghi được /sdcard (ảnh chụp, uiautomator, video)" \
    || pf_err "không ghi được /sdcard -> không chụp ảnh / dump UI / quay video được"
  sh_ 'touch /data/local/tmp/.tc_w && rm /data/local/tmp/.tc_w && echo ok' | grep -q ok && pf_ok "ghi được /data/local/tmp (script cử chỉ 3 ngón)" \
    || pf_warn "không ghi được /data/local/tmp -> các TC 3 ngón sẽ BLOCKED"
  if touch_ok; then pf_ok "ghi được sự kiện vào touchscreen $TOUCH_DEV (cử chỉ 3 ngón)"
  elif [ "$BUILD_TYPE" = user ]; then pf_warn "không ghi được vào $TOUCH_DEV và build user không có adb root -> các TC 3 ngón sẽ BLOCKED"
  elif [ "$CHECK_ONLY" = 1 ] && [ "$NO_ADB_ROOT" = 0 ]; then log "  [INFO]     chưa ghi được vào $TOUCH_DEV - khi chạy thật script tự 'adb root' nếu có TC 3 ngón"
  else pf_warn "không ghi được vào $TOUCH_DEV kể cả sau adb root -> các TC 3 ngón sẽ BLOCKED"; fi
  [ "$BUILD_TYPE" = user ] && pf_warn "build user: lệnh homescreen_dev_mode bị bỏ qua -> TC full screen (trừ SL_1.0.18-20) sẽ N/A"
  if sh_ dumpsys activity service CarService 2>&1 | head -3 | grep -qi 'no services\|not found\|bad activity'; then
    pf_warn "không thấy CarService -> không giả lập được gear / safety mode (TC full screen, camera)"
  else pf_ok "CarService (giả lập gear / safety mode qua inject-vhal-event)"; fi
  # apps shipped next to the script
  g=${APK:-$GUIDE_APK_DEFAULT}
  if installed "$GUIDE_PKG"; then pf_ok "HomeScreenGuide ($GUIDE_PKG) đã cài"
  elif [ -f "$g" ]; then
    gp=$(apk_package "$g")
    if [ "$gp" = "$GUIDE_PKG" ]; then pf_ok "HomeScreenGuide chưa cài - sẽ tự cài từ $g khi chạy TC full screen"
    else pf_warn "$g có package '${gp:-?}', không phải $GUIDE_PKG -> TC full screen sẽ BLOCKED"; fi
  else pf_warn "chưa cài HomeScreenGuide và không có $g -> TC full screen sẽ BLOCKED"; fi
  if [ "$M3P_APK_GIVEN" = 0 ] && installed "${M3P_DEFAULT%%/*}"; then pf_ok "3rd party Map (${M3P_DEFAULT%%/*}) đã cài"
  elif [ -f "${M3P_APK:-$M3P_APK_DEFAULT}" ]; then
    mp=$(apk_package "${M3P_APK:-$M3P_APK_DEFAULT}")
    if [ -z "$mp" ]; then pf_warn "không đọc được package trong ${M3P_APK:-$M3P_APK_DEFAULT}"
    elif [ "$M3P_APK_GIVEN" = 1 ]; then pf_ok "3rd party Map: $mp - cài (đè) từ $M3P_APK khi chạy W_1.0.38 / SL_1.0.47"
    elif installed "$mp"; then pf_ok "3rd party Map đã cài: $mp (từ ${M3P_APK:-$M3P_APK_DEFAULT})"
    else pf_ok "3rd party Map chưa cài - sẽ tự cài $mp từ ${M3P_APK:-$M3P_APK_DEFAULT} khi chạy W_1.0.38 / SL_1.0.47"; fi
    [ -n "$mp" ] && [ "$mp" != "${M3P_DEFAULT%%/*}" ] && log "             (package trong APK là $mp, khác mặc định ${M3P_DEFAULT%%/*} - script dùng $mp)"
  else pf_warn "không có 3rd party Map (${M3P_APK:-$M3P_APK_DEFAULT}) -> W_1.0.38 / SL_1.0.47 sẽ N/A"; fi
}

########## Main ##########
check_host
check_adb
if [ $PF_ERR -gt 0 ]; then
  log "Môi trường chưa đủ để chạy: $PF_ERR lỗi - sửa theo hướng dẫn [LỖI] ở trên rồi chạy lại"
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
[ -z "$APP1" ] && installed "$APP1_DEFAULT" && APP1=$APP1_DEFAULT
[ -z "$M3P_APK" ] && M3P_APK=$M3P_APK_DEFAULT
resolve_m3p
[ -z "$AX1" ] && installed "$AX1_DEFAULT" && AX1=$AX1_DEFAULT
[ -z "$AX2" ] && installed "$AX2_DEFAULT" && AX2=$AX2_DEFAULT
if [ -z "$LAPP" ]; then for c in "${LANDSCAPE_CANDIDATES[@]}"; do installed "$c" && { LAPP=$c; break; }; done; fi

if [ "$CHECK_ONLY" = 1 ]; then log "== Kiểm tra môi trường trên $("${ADB[@]}" get-serialno 2>/dev/null) (${#TCS[@]} TC) =="
else log "== HomeScreen full screen tests on $("${ADB[@]}" get-serialno 2>/dev/null): ${TCS[*]} =="; fi
log "Device: product=$PRODUCT platform=$PLATFORM drive=$DRIVE vehicle=$EV_TYPE build=$BUILD_TYPE user=$USER_ID display=${DISP_W}x${DISP_H} density=$DENS"
log "Layout: 1-Cell=${CELL1:-?}px 2-Cell=${CELL2:-?}px app area S2: x ${S2_L:-?}..${S2_R:-?} y ${S2_T:-?}..${S2_B:-?} tolerance=${TOL}px"
log "Apps: Map=${MAP_PKG:-?} App1=${APP1:-?} App1(close/launch)=${AX1:-?} App2=${AX2:-?} Landscape=${LAPP:-?} 3rdMap=${M3P:-?}${PHONE:+ Phone=$PHONE}${VC:+ VehicleControl=$VC}${CAM:+ Camera=$CAM}"

auto_root_for_touch
check_device
log "Kết quả kiểm tra môi trường: $PF_ERR lỗi, $PF_WARN cảnh báo"
if [ "$CHECK_ONLY" = 1 ]; then [ $PF_ERR = 0 ] && exit 0; exit 4; fi
[ $PF_ERR -gt 0 ] && { log "Dừng: sửa các mục [LỖI] ở trên rồi chạy lại (xem thêm: $0 --check)"; exit 4; }

make_result_dir   # checks passed: from here on the run keeps its results

# Install the APKs shipped next to the script when a requested TC needs them and the app is missing
needs_guide=0; needs_3p=0
for t in "${TCS[@]}"; do is_fullscreen_tc "$t" && needs_guide=1; case "$t" in W_1.0.38|SL_1.0.47) needs_3p=1 ;; esac; done
if [ -n "$APK" ]; then install_apk "$APK" "APK (--apk)"
elif [ $needs_guide = 1 ] && ! installed "$GUIDE_PKG" && [ -f "$GUIDE_APK_DEFAULT" ]; then install_apk "$GUIDE_APK_DEFAULT" "HomeScreenGuide"; fi
# an APK chosen with --map3p-apk is (re)installed every time, like --apk: it may be a new build of the same package
if [ $needs_3p = 1 ] && [ -f "$M3P_APK" ] && { [ -z "$M3P" ] || [ "$M3P_APK_GIVEN" = 1 ]; }; then
  [ "$M3P_GIVEN" = 0 ] && M3P=""   # a package named with --map3p is kept
  install_apk "$M3P_APK" "3rd party Map" && resolve_m3p
  log "  3rd party Map: ${M3P:-<không có>}"
fi
[ $needs_guide = 1 ] && grant_runtime_perms "$GUIDE_PKG"
[ $needs_3p = 1 ] && grant_runtime_perms "$M3P"

applicable=0; for TC in "${TCS[@]}"; do [ -z "$(not_applicable "$TC")" ] && applicable=1; done
if [ $applicable = 1 ] && { [ -z "${CELL1:-}" ] || [ -z "${S2_L:-}" ]; }; then
  log "BLOCKED: không đọc được bố cục từ HomeScreen (provider getSlotConfig / HomeActivity). $(provider getHomeScreenStatus)"
  exit 3
fi

# Ctrl+C / kill in the middle of a TC: stop the recording and give the vehicle signals back (gear P, safety/stay mode ON,
# dev mode on) so the bench is not left in a test state
on_abort() {
  ABORTING=1
  trap - INT TERM
  OUT="$ROOT"; log "Bị dừng giữa chừng (TC_${TC:-?}) -> trả lại trạng thái xe"
  [ -n "$REC_PID" ] && { sh_ pkill -INT screenrecord >/dev/null 2>&1; kill "$REC_PID" 2>/dev/null; }
  vhal $P_GEAR 0 0
  case "$EV_TYPE" in HEV|PHEV) vhal $P_STAY 0 1 ;; *) vhal $P_SAFETY 0 1 ;; esac
  dev enable; dev fullscreen_available:available
  restore_screen
  exit 130
}
trap on_abort INT TERM
keep_screen_on

ROWS="$ROOT/.rows.tsv"; : > "$ROWS"
for TC in "${TCS[@]}"; do
  fn="tc_${TC//./_}"
  OUT="$ROOT/TC_$TC"; mkdir -p "$OUT"; FRESH_BOOT=0
  log "================ TC_$TC ================"
  declare -F "$fn" >/dev/null || { record "-" N/A "không có TC_$TC trong $TC_FILE"; continue; }
  why=$(not_applicable "$TC")
  if [ -n "$why" ]; then record "-" N/A "$why"; continue; fi
  [ -z "$MAP_PKG" ] && { record "-" BLOCKED "không xác định được app Map (dùng --map-pkg)"; continue; }
  [ "$FAMILY" = SL ] && [ -z "$APP1" ] && { record "-" BLOCKED "không có App 1 (dùng --app1)"; continue; }
  [ "$FAMILY" = W ] && [ -z "$APP1" ] && needs_app1_w "$TC" && { record "-" BLOCKED "không có app media mặc định (${APP1_DEFAULT%%/*}) - dùng --app1"; continue; }
  if needs_touch "$TC" && ! touch_ok; then
    record "-" BLOCKED "không ghi được sự kiện vào $TOUCH_DEV (build $BUILD_TYPE không cho adb root)"; continue
  fi
  if is_fullscreen_tc "$TC" && ! installed "$GUIDE_PKG"; then
    record "-" BLOCKED "chưa cài được HomeScreenGuide ($GUIDE_PKG) cho user $USER_ID (thiếu $GUIDE_APK_DEFAULT hoặc cài thất bại, xem result.log)"; continue
  fi
  if [ -n "$(camera_overlay_frame)" ] && ! case "$TC" in SL_1.0.3[89]|SL_1.0.4[0-3]|W_1.0.4[1-3]) true ;; *) false ;; esac; then
    record "-" BLOCKED "Camera đang hiển thị (CameraLayout) nên Window bar bị ẩn - tắt Camera rồi chạy lại"; continue
  fi
  start_record
  if reset_for; then "$fn"; else record "-" BLOCKED "không dựng được trạng thái ban đầu của test case"; fi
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
    case "$stt" in PASS|N/A) ;; *) [ -n "$img" ] && printf '  %-21s ảnh: %s\n' "" "$img" | tee -a "$LOG" ;; esac
  done
  st=$(tc_status "$tc")
  for f in "$ROOT/TC_$tc/TC_$tc.mp4" "$ROOT/TC_$tc/TC_${tc}"_part*.mp4; do [ -f "$f" ] && printf '  %-21s video: %s\n' "" "$f" | tee -a "$LOG"; done
  log "TC_$tc: $st"
  case "$st" in PASS) n_pass=$((n_pass+1)) ;; FAIL) n_fail=$((n_fail+1)) ;; BLOCKED) n_blocked=$((n_blocked+1)) ;; *) n_na=$((n_na+1)) ;; esac
done
# N/A TCs (other driver side / other platform) do not make the run fail: PASS = nothing failed or blocked and at least one PASS
if [ $n_fail -gt 0 ]; then final=FAIL; elif [ $n_blocked -gt 0 ]; then final=BLOCKED; elif [ $n_pass -gt 0 ]; then final=PASS; else final=N/A; fi
for w in ${WARNINGS[@]+"${WARNINGS[@]}"}; do log "WARNING $w"; done
write_report "$final"
log "RESULT: $final   PASS=$n_pass FAIL=$n_fail BLOCKED=$n_blocked N/A=$n_na   (report: $ROOT/report.html)"
[ $final = PASS ]
exit $?

