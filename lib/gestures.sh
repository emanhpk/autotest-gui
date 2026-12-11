# shellcheck shell=bash
# lib/gestures.sh - Driver layer: interaction - taps on UI nodes, Window bar / edge bar swipes, 3-finger gestures written to the touchscreen, toasts.
# Sourced by auto-test.sh (not run on its own); uses the settings and state variables it defines.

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
  # only the full screen test apps (Guide, VDC) are affected by the shifted-coordinate issue; popups (HomeScreen) are reported correctly
  if [ "$pkg" = "$GUIDE_PKG" ] || { [ -n "${VDC:-}" ] && [ "$pkg" = "$VDC" ]; }; then
    f=$(frame "$pkg"); t=$(task_bounds "$pkg")
    if [ -n "$f" ] && [ -n "$t" ]; then read -r fl ft _ _ <<<"$f"; read -r tl tt _ _ <<<"$t"; dx=$((fl-tl)); dy=$((ft-tt)); fi
  fi
  { [ "$dx" != 0 ] || [ "$dy" != 0 ]; } && log "  ($(msg gestures.ui_offset dx "$dx" dy "$dy"))"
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
  { [ -z "$m" ] || [ -z "$g" ]; } && { log "  $(msg gestures.cannot_swipe app "$2")"; return 1; }
  read -r ml _ mr _ <<<"$m"; read -r gl _ gr _ <<<"$g"
  if [ "$mr" -le "$gl" ]; then x=$(((mr+gl)/2)); dir=1; else x=$(((gr+ml)/2)); dir=-1; fi   # dir=+1: Map on the left
  [ "$1" = toward_map ] && dir=$((-dir))
  y=$(((S2_T+S2_B)/2))
  sh_ input swipe "$x" "$y" $((x + dir*$(SWIPE_DIST))) "$y" 500
  log "  swipe Window bar $1 from ($x,$y) by $((dir*$(SWIPE_DIST)))px"; settle 2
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
  log "  pull edge Window bar from ($x,$y) by $((dir*$(SWIPE_DIST)))px"; settle 3
}

# ---- 3-finger gestures: the HomeScreen window swap / close needs 3 pointers, "input swipe" only has 1.
# Written as a type-B multi-touch sequence straight to the touchscreen (needs root/userdebug). One "sendevent" per event
# costs a process each (~270 for a swipe: several seconds, the fingers crawl), so the frames are prebuilt here as binary
# input_event records (one file per frame: fingers down, N moves, fingers up) and replayed with "cat", MT3_FRAME seconds
# apart. They are kept on the device per gesture shape: a gesture made before is replayed without building or pushing.
MT3_FRAME=0.02
mt3_frames() {   # <dir> <x1> <y1> <x2> <y2> <steps> <h|v>: write the frames (h = fingers side by side, v = one above another)
  "$PY" -I - "$@" <<'PYEOF'
import os, struct, sys
d = sys.argv[1]; x1, y1, x2, y2, n = (int(v) for v in sys.argv[2:7])
off = [(-80, 0), (0, 0), (80, 0)] if sys.argv[7] == "h" else [(0, -120), (0, 0), (0, 120)]
ev = lambda t, c, v: struct.pack('<qqHHi', 0, 0, t, c, v)
def frame(i, x, y, first=False):
    b = b''
    for s, (ox, oy) in enumerate(off):
        b += ev(3, 47, s) + (ev(3, 57, 900 + s) if first else b'') + ev(3, 53, x + ox) + ev(3, 54, y + oy)
    b += (ev(1, 330, 1) if first else b'') + ev(0, 0, 0)
    open('%s/f%03d.bin' % (d, i), 'wb').write(b)
os.makedirs(d, exist_ok=True)
frame(0, x1, y1, True)
for i in range(1, n + 1):
    frame(i, x1 + (x2 - x1) * i // n, y1 + (y2 - y1) * i // n)
open('%s/f%03d.bin' % (d, n + 1), 'wb').write(b''.join(ev(3, 47, s) + ev(3, 57, -1) for s in range(3)) + ev(1, 330, 0) + ev(0, 0, 0))
open('%s/ok' % d, 'w').write('')
PYEOF
}
mt3_gesture() {   # <x1> <y1> <x2> <y2> <steps> <h|v>: 3 fingers move from (x1,y1) to (x2,y2)
  local key; key=$(IFS=_; echo "$*"); local dev="/data/local/tmp/mt3/$key" tmp="$ROOT/.mt3/$key"
  local play="[ -f $dev/ok ] || { echo MISSING; exit 0; }; for f in $dev/f*.bin; do cat \$f > $TOUCH_DEV; sleep $MT3_FRAME; done"
  sh_ "$play" | grep -q MISSING || return 0
  rm -rf "$tmp"; mt3_frames "$tmp" "$@" || return 1
  sh_ "mkdir -p /data/local/tmp/mt3; rm -rf $dev"; "${ADB[@]}" push "$tmp" "$dev" >/dev/null 2>&1; rm -rf "$tmp"; rmdir "$ROOT/.mt3" 2>/dev/null
  sh_ "$play" | grep -q MISSING && return 1
  return 0
}
# 3 fingers on <pkg>'s window, swipe physically left|right
swipe3() {
  local pkg="$1" dir="$2" f l r x y dx
  f=$(frame "$pkg"); [ -z "$f" ] && { log "  $(msg gestures.cannot_swipe3 app "$pkg")"; return 1; }
  read -r l _ r _ <<<"$f"; x=$(((l+r)/2)); y=$(((S2_T+S2_B)/2)); dx=$(( DENS * 900 / 160 )); [ "$dir" = left ] && dx=$((-dx))
  [ $((x+dx)) -lt 0 ] && dx=$((-x+20)); [ $((x+dx)) -ge "$DISP_W" ] && dx=$((DISP_W-x-20))
  mt3_gesture "$x" "$y" $((x+dx)) "$y" 20 v || { log "  $(msg gestures.no_mt3)"; return 1; }
  log "  $(msg gestures.swipe3 app "${pkg##*.}" dir "$dir" x "$x" y "$y" dx "$dx")"; settle 3
}

# 3-finger double tap on <pkg>'s window (HomeScreen WindowDoubleTapHandler: 2 taps within TapTuning.doubleTapDurationMs=350ms).
# "sendevent" per event is too slow for that, so the whole down/up frames are prebuilt as binary input_event files
# and replayed with "cat" (same 3 fingers side by side as tests/automation three_finger_double_tap).
dtap3() {
  local pkg="$1" f l r x y tmp="$ROOT/.dtap"
  f=$(frame "$pkg"); [ -z "$f" ] && { log "  $(msg gestures.cannot_dtap app "$pkg")"; return 1; }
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
  log "  $(msg gestures.dtap3 app "${pkg##*.}" x "$x" y "$y")"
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
  if ! toast_shown; then shot "$step"; record "$step" FAIL "$(msg gestures.no_toast)"; return; fi
  shot "$step"; txt=$(toast_text)
  log "  Toast text: '${txt:-$(msg gestures.unreadable)}'"
  if [ -n "$key" ]; then
    sh_ logcat -d | grep -q "ShowToast(messageKey=$key)" || why+=("$(msg gestures.no_toast_log key "$key")")
  fi
  [ -n "$want" ] && [ "$txt" != "$want" ] && why+=("$(msg gestures.toast_text txt "${txt:-$(msg gestures.empty)}" want "$want")")
  [ -z "$txt" ] && why+=("$(msg gestures.toast_unreadable)")
  if [ ${#why[@]} -eq 0 ]; then record "$step" PASS "Toast: \"$txt\"${key:+ ($key)}"; else record "$step" FAIL "$(join_why "${why[@]}")"; fi
}

# 3 fingers (x-80, x, x+80) swipe down on <pkg>'s window -> HomeScreen closes it (needs > 50% progress of the swipe)
swipe3_down() {
  local pkg="$1" w="${2:-3}" f l r x y1 y2 h
  f=$(frame "$pkg"); [ -z "$f" ] && { log "  $(msg gestures.cannot_swipe_down app "$pkg")"; return 1; }
  read -r l _ r _ <<<"$f"; x=$(((l+r)/2)); h=$((S2_B-S2_T)); y1=$((S2_T+h*24/100)); y2=$((S2_T+h*92/100))
  mt3_gesture "$x" "$y1" "$x" "$y2" 16 h || { log "  $(msg gestures.no_mt3)"; return 1; }
  log "  $(msg gestures.swipe3_down app "${pkg##*.}" x "$x" y1 "$y1" y2 "$y2")"; settle "$w"
}

hide_bars() { tap_node 'id/immersive_mode_on$|hide.?system.?bars' hide || { record "$1" FAIL "$(msg gestures.no_hide)"; return 1; }; settle 2; }
show_bars() { tap_node 'id/immersive_mode_off$|show.?system.?bars' show || { record "$1" FAIL "$(msg gestures.no_show)"; return 1; }; settle 2; }
