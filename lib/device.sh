# shellcheck shell=bash
# lib/device.sh - Driver layer: adb shell / VHAL / dev mode, screenshots, and readers of the device state (frames, HomeScreen provider, packages, device model).
# Sourced by auto-test.sh (not run on its own); uses the settings and state variables it defines.

sh_()  { "${ADB[@]}" shell "$@" | tr -d '\r'; }
vhal() { sh_ dumpsys activity service CarService inject-vhal-event "$@" >> "$OUT/adb.log" 2>&1; }
dev()  { sh_ am broadcast -a homescreen_dev_mode --es value "$1" >> "$OUT/adb.log" 2>&1; }
MAIN_DISPLAY=""
main_display() { [ -z "$MAIN_DISPLAY" ] && MAIN_DISPLAY=$(sh_ dumpsys SurfaceFlinger --display-id | awk '/^Display /{print $2; exit}'); }
shot() {
  main_display
  "${ADB[@]}" exec-out screencap -p ${MAIN_DISPLAY:+-d "$MAIN_DISPLAY"} > "$OUT/$1.png" 2>/dev/null
}
# Screenshot and HomeScreen snapshot at the same time (the screenshot takes ~0.4 s, the snapshot ~1 s)
shot_and_snap() {
  main_display
  shot "$1" & local p=$!
  hs_snap; wait "$p"
}

########## Waiting for the screen ##########
# FIXED_WAITS=1 (--fixed-waits): always wait the full time after an action (the behaviour of older versions)
# What is on the main display: every layer with its frame and crop (one dumpsys SurfaceFlinger, ~50 ms)
screen_sig() {
  sh_ dumpsys SurfaceFlinger 2>/dev/null | awk '
    /^Display [0-9]+ \(physical/ { n++; insec = (n == 1); next }
    /^Display [0-9]+ / && n > 0 { insec = 0 }
    insec && /- Output Layer/ { s=$0; sub(/.*Output Layer [0-9a-fx]+\(/, "", s); print s }
    insec && /displayFrame=\[/ { s=$0; sub(/.*displayFrame=/, "", s); sub(/ bufferTransform.*/, "", s); print s }'
}
# settle <max s> [<min s>]: wait after an action until the screen stops moving - at least <min> (default 0.5 s), then
# until 3 reads in a row (~0.3 s apart) show the same layers at the same place; never longer than <max>, the fixed
# wait used before.
settle() {
  local max="$1" min="${2:-0.5}" left prev="" cur same=0
  if [ "$FIXED_WAITS" = 1 ]; then sleep "$max"; return; fi
  left=$(awk -v a="$max" -v b="$min" 'BEGIN { if (b > a) b = a; printf "%d %s", (a - b) * 1000, b }')
  sleep "${left#* }"; left=${left%% *}
  while [ "$left" -gt 0 ]; do
    cur=$(screen_sig)
    if [ -n "$cur" ] && [ "$cur" = "$prev" ]; then same=$((same+1)); [ "$same" -ge 2 ] && return 0; else same=0; fi
    prev=$cur; sleep 0.25; left=$((left-300))
  done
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

# SystemUI's TaskDisplayArea (the area the app tasks are put in) from its last HmgRootDisplayAreaController log lines:
# "l t r b crop_w crop_h" (resizeTDA bounds, resizeTDASurface setWindowCrop). Empty when the build does not log it or
# the log was cleared (logcat -c) since the last resize.
tda_state() {
  sh_ logcat -d -s HmgRootDisplayAreaController:D 2>/dev/null | awk '
    /resizeTDA(Surface)?: (bounds|skip due to same bound)=Rect\(/ {
      s = $0; sub(/.*Rect\(/, "", s); sub(/\).*/, "", s); gsub(/[,-]/, " ", s); split(s, a, " "); b = a[1] " " a[2] " " a[3] " " a[4] }
    /setWindowCrop sc=/ { s = $0; sub(/.*sc= */, "", s); split(s, a, " "); cw = a[1]; ch = a[4] }
    END { if (b != "") print b, cw, ch }'
}

# Size "w h" the app lays its content out to: the frame of its window in dumpsys window
app_window_size() {
  sh_ dumpsys window windows 2>/dev/null | awk -v p=" $1/" '
    /Window #[0-9]+ Window\{/ { inw = index($0, p) > 0; next }
    inw && match($0, / frame=\[[-0-9]+,[-0-9]+\]\[[-0-9]+,[-0-9]+\]/) {
      s = substr($0, RSTART + 7, RLENGTH - 7); gsub(/[][,]/, " ", s); split(s, a, " "); print a[3] - a[1], a[4] - a[2]; exit }'
}

# Task bounds "l t r b" as reported by dumpsys activity (may be shifted, see header)
task_bounds() {
  sh_ dumpsys activity activities | awk -v pkg="$1" '
    /\* Task\{/ { hit = index($0, ":" pkg " ") > 0; next }
    hit && /mBounds=Rect\(/ { s=$0; sub(/.*mBounds=Rect\(/, "", s); gsub(/[(),-]/, " ", s); split(s, a, " "); print a[1], a[2], a[3], a[4]; exit }'
}

provider() { sh_ content call --user "$USER_ID" --uri "$PROVIDER" --method "$1" 2>/dev/null; }
parse_fs() { sed -n 's/.*fullscreenStatus=\([A-Z0-9]*\).*/\1/p'; }
parse_positions() { grep -o '\[[^],[]*, *[0-9]*\]' | sed -E 's#\[([^/]*)/[^,]*, *([0-9]+)\]#\1 \2#'; }
# Each "content call" starts a new process on the device (~1 s). A check reads the HomeScreen state many times while
# nothing moves, so hs_snap reads it once (both methods in parallel) and the readers below use that copy until
# hs_drop. Take a snapshot only where nothing acts on the device until hs_drop.
HS_SNAP=0; HS_POS=""; HS_FS=""
hs_snap() {
  local out
  out=$(sh_ "(content call --user $USER_ID --uri $PROVIDER --method getTaskPosition 2>/dev/null | sed 's/^/P:/') &
    (content call --user $USER_ID --uri $PROVIDER --method getFullscreenStatus 2>/dev/null | sed 's/^/F:/'); wait")
  HS_POS=$(sed -n 's/^P://p' <<<"$out" | parse_positions)
  HS_FS=$(sed -n 's/^F://p' <<<"$out" | parse_fs)
  HS_SNAP=1
}
hs_drop() { HS_SNAP=0; HS_POS=""; HS_FS=""; }
fullscreen_status() { if [ "$HS_SNAP" = 1 ]; then echo "$HS_FS"; else provider getFullscreenStatus | parse_fs; fi; }
# "pkg weight" per visible app, physical left-to-right
task_positions() {
  if [ "$HS_SNAP" = 1 ]; then [ -n "$HS_POS" ] && printf '%s\n' "$HS_POS"; return 0; fi
  provider getTaskPosition | parse_positions
}
task_weight() { task_positions | awk -v p="$1" '$1 == p { print $2; exit }'; }
installed() { sh_ pm list packages --user "$USER_ID" | grep -q "^package:${1%%/*}$"; }
requested_orientation() {
  sh_ dumpsys activity activities | awk -v p=" $1/" '/\* Hist/ { hit = index($0, p) > 0 } hit && /requestedOrientation=/ { sub(/.*requestedOrientation=SCREEN_ORIENTATION_/, ""); print; exit }'
}

# Launch a component, or a package's launcher activity
launch() {
  local c="$1"
  case "$c" in */*) ;; *) c=$(sh_ cmd package resolve-activity --brief --user "$USER_ID" -a android.intent.action.MAIN -c android.intent.category.LAUNCHER "$c" | tail -1) ;; esac
  # webOS asks its service whether it may open and closes itself at once when the answer is no (toast "Media Home
  # has stopped"), e.g. "display is in Standard Mode (1층)": webOS needs the display in extend mode
  local webos=""; [ -n "${WEBOS:-}" ] && [ "${c%%/*}" = "${WEBOS%%/*}" ] && { webos=1; sh_ logcat -c >/dev/null 2>&1; }
  local out; out=$(sh_ am start -W --user "$USER_ID" -n "$c" 2>&1 | grep -E '^(Status|Error|Warning|java\.lang\.[A-Za-z]*Exception)' | cut -c1-300)
  [ -n "$out" ] && echo "$out" | sed "s#^#  launch $c: #" >> "$LOG"
  # a start that did not go well is shown in the run log too (an "ok" one only in result.log)
  # (e.g. "SecurityException: Permission Denial ... not exported": the app cannot be started from adb shell without root)
  if [ -z "$c" ] || grep -qE '^(Error|Status: (error|timeout)|java\.lang\.)' <<<"$out"; then
    log "  $(msg device.launch_failed comp "${c:-$1}" out "$(echo "${out:-<no answer>}" | tr '\n' ' ')")"
  fi
  settle 2
  if [ -n "$webos" ]; then
    local why; why=$(sh_ logcat -d 2>/dev/null | sed -n 's/.*launchWebosProjection() blocked: //p' | tr -d '\r' | head -1)
    [ -n "$why" ] && log "  $(msg device.webos_blocked why "$why")"
  fi
  return 0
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
  EDGE=$(( DENS * 2 / 160 )); [ "$EDGE" -lt 2 ] && EDGE=2   # 2dp: a full screen window matches its area to the pixel
}
