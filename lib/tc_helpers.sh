# shellcheck shell=bash
# lib/tc_helpers.sh - Keyword layer: helpers used by the test cases of auto-test.yaml (Connect S/L Window bar, camera, first boot, ...).
# Sourced by auto-test.sh (not run on its own); uses the settings and state variables it defines.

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
  log "  tap Window bar tại ($x,$y)"; settle 3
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
  sh_ am force-stop "$HOME_PKG"
  local i need=2; [ "$FAMILY" = SL ] && need=1
  if [ "$FIXED_WAITS" = 1 ]; then
    sleep 10
    for i in 1 2 3 4 5 6 7 8; do [ "$(task_positions | wc -l)" -ge $need ] && break; sleep 3; done
    sleep 2
  else
    # HomeScreen restarts by itself: poll until its apps are back (each read takes ~1 s), then let the screen settle
    sleep 5
    for i in $(seq 1 16); do [ "$(task_positions | wc -l)" -ge $need ] && break; sleep 1; done
    settle 3 1
  fi
  log "  first boot: $(task_positions | tr '\n' ' ')"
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
