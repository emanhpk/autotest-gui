# shellcheck shell=bash
# lib/state.sh - Keyword layer: pre-conditions and the reset to each test case's starting state.
# Sourced by auto-test.sh (not run on its own); uses the settings and state variables it defines.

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

# Give the vehicle back as it was before the run: no screen recording, gear P, safety mode ON (EV) / stay mode ON
# (HEV/PHEV), dev mode on with fullscreen_available, the "stay awake" setting of before the run.
restore_vehicle() {
  sh_ pkill -INT screenrecord >/dev/null 2>&1
  vhal $P_GEAR 0 0
  case "$EV_TYPE" in HEV|PHEV) vhal $P_STAY 0 1 ;; *) vhal $P_SAFETY 0 1 ;; esac
  dev enable; dev fullscreen_available:available
  restore_screen
}

leave_fullscreen() {
  local fs; fs=$(fullscreen_status)
  if [ -n "$fs" ] && [ "$fs" != NONE ]; then tap_node 'id/immersive_mode_off$' reset_show >/dev/null; hs_drop; settle 2; fi
}

# CW: close Guide, Map back to its default 2-Cell on the driver side
# The HomeScreen state is read once per stage (hs_snap) and read again after anything that changes the screen.
reset_W() {
  hs_snap
  leave_fullscreen
  [ "$(task_weight "$MAP_PKG")" = 1 ] && [ -n "$(frame "$GUIDE_PKG")" ] && swipe_window_bar toward_other "$GUIDE_PKG" >/dev/null
  hs_drop
  sh_ am force-stop --user "$USER_ID" "$GUIDE_PKG"
  [ -n "$LAPP" ] && sh_ am force-stop --user "$USER_ID" "${LAPP%%/*}"
  [ -n "$M3P" ] && sh_ am force-stop --user "$USER_ID" "${M3P%%/*}"; [ -n "$M3P2" ] && sh_ am force-stop --user "$USER_ID" "${M3P2%%/*}"
  for c in "$BTM" "$CALL" "$MAN" "$GLEO" "$AA" "$WEBOS" "$VDC"; do [ -n "$c" ] && sh_ am force-stop --user "$USER_ID" "${c%%/*}"; done
  [ -n "$AX1" ] && sh_ am force-stop --user "$USER_ID" "${AX1%%/*}"; [ -n "$AX2" ] && sh_ am force-stop --user "$USER_ID" "${AX2%%/*}"
  settle 2
  hs_snap
  if [ "$(task_weight "$MAP_PKG")" = 1 ]; then
    local o; o=$(task_positions | awk -v p="$MAP_PKG" '$1 != p { print $1; exit }')
    [ -n "$o" ] && { swipe_window_bar toward_other "$o" >/dev/null; hs_drop; }
  fi
  [ -z "$(frame "$MAP_PKG")" ] && { launch "$MAP_PKG"; hs_drop; }   # HMG Navi back in the Map slot after a 3rd party Map was stopped
  # default home: Map 2-Cell on the driver side + media 1-Cell (relaunch media if the other app went away)
  if [ -z "$(task_weight "${APP1%%/*}")" ] && [ -n "$APP1" ]; then launch "$APP1"; hs_drop; fi
  # Map must sit on the driver side (a previous TC may have swapped the apps): compare it with the other app
  local o m ml ol; o=$(other_pkg)
  if [ -n "$o" ]; then
    m=$(frame "$MAP_PKG"); ol=$(frame "$o"); ml=${m%% *}; ol=${ol%% *}
    if [ -n "$ml" ] && [ -n "$ol" ]; then
      if { [ "$DRIVE" = LHD ] && [ "$ml" -gt "$ol" ]; } || { [ "$DRIVE" = RHD ] && [ "$ml" -lt "$ol" ]; }; then
        log "  $(msg state.map_wrong_side)"
        swipe3 "$MAP_PKG" $([ "$DRIVE" = LHD ] && echo left || echo right) >/dev/null
      fi
    fi
  fi
  hs_drop
}

# CSL: App 1 1-Cell (passenger side) + Map 1-Cell (driver side)
reset_SL() {
  leave_fullscreen
  ensure_camera_off
  local c; for c in "$GUIDE_PKG" "${LAPP%%/*}" "${AX2%%/*}" "${M3P%%/*}" "${PHONE%%/*}" "${VC%%/*}" "${AA%%/*}" "${WEBOS%%/*}" "$VDC"; do
    [ -n "$c" ] && sh_ am force-stop --user "$USER_ID" "$c"
  done
  first_boot
  launch "$APP1"
  hs_snap
  if [ "$(task_positions | wc -l)" -lt 2 ]; then pull_edge_bar "${APP1%%/*}"; hs_snap; fi
  local pos; pos=$(task_positions | tr '\n' ' ')
  if [ "$(task_weight "$MAP_PKG")" != 1 ] || [ "$(task_weight "${APP1%%/*}")" != 1 ]; then
    hs_drop; log "  $(msg state.cannot_set_up_sl tasks "$pos")"; return 1
  fi
  hs_drop
  log "  Initial: ${APP1%%/*} 1-Cell + $MAP_PKG 1-Cell"
}

reset_SL_boot() {   # Connect S/L after "vehicle first boots": only Map, 2-Cell, no Window bar
  leave_fullscreen
  ensure_camera_off
  local c; for c in "$GUIDE_PKG" "${LAPP%%/*}" "${APP1%%/*}" "${AX2%%/*}" "${M3P%%/*}" "${PHONE%%/*}" "${VC%%/*}" "${AA%%/*}" "${WEBOS%%/*}" "$VDC"; do
    [ -n "$c" ] && sh_ am force-stop --user "$USER_ID" "$c"
  done
  first_boot; FRESH_BOOT=1
}
reset_for() {
  case "$FAMILY" in
    W) reset_W ;;
    SL) if [ "$(tc_meta "$TC" start)" = first_boot ]; then reset_SL_boot; else reset_SL; fi ;;   # "start:" in the YAML
  esac
}
