# shellcheck shell=bash
# lib/device.sh - Driver layer: adb shell / VHAL / dev mode, screenshots, and readers of the device state (frames, HomeScreen provider, packages, device model).
# Sourced by auto-test.sh (not run on its own); uses the settings and state variables it defines.

sh_()  { "${ADB[@]}" shell "$@" | tr -d '\r'; }
vhal() { sh_ dumpsys activity service CarService inject-vhal-event "$@" >> "$OUT/adb.log" 2>&1; }
dev()  { sh_ am broadcast -a homescreen_dev_mode --es value "$1" >> "$OUT/adb.log" 2>&1; }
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
