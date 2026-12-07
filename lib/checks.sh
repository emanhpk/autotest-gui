# shellcheck shell=bash
# lib/checks.sh - Keyword layer: expectations (expect_layout, expect_full, expect_popup, ...) that record PASS / FAIL.
# Sourced by auto-test.sh (not run on its own); uses the settings and state variables it defines.

########## Expectations ##########
cells() {   # on-screen width -> cell count
  local w=$1
  if near "$w" "$CELL1"; then echo 1; elif near "$w" "$CELL2"; then echo 2; elif [ "$w" -gt "$CELL2" ]; then echo 3; else echo "?"; fi
}
cell_px() { [ "$1" = 1 ] && echo "$CELL1" || echo "$CELL2"; }

# An app can be shown at the right place and still be cut off: when it is given a bigger size than the area it is shown
# in (e.g. 2490 px wide in a 2470 px full screen S2), it lays its content out to that size and the part outside is not
# visible, while HomeScreen and the on-screen frame look right. So the size it lays out to - its window frame
# (dumpsys window), and its task bounds (dumpsys activity) - must be the size it really has on screen (SurfaceFlinger).
# Prints why not (nothing when it fits).
layout_cut() {   # <pkg> <on-screen frame "l t r b">
  local pkg="$1" l t r b w h s lw lh src
  read -r l t r b <<<"$2"; w=$((r-l)); h=$((b-t))
  for src in window task; do
    if [ "$src" = window ]; then s=$(app_window_size "$pkg"); else s=$(task_bounds "$pkg" | awk 'NF == 4 { print $3 - $1, $4 - $2 }'); fi
    [ -z "$s" ] && continue
    read -r lw lh <<<"$s"
    if ! near "$lw" "$w" "$EDGE" || ! near "$lh" "$h" "$EDGE"; then
      msg checks.content_cut app "${pkg##*.}" lw "$lw" lh "$lh" w "$w" h "$h" dw $((lw-w)) dh $((lh-h)) src "$src"; echo
      return
    fi
  done
}

check_reported() {   # warn when dumpsys reports a different position than what is on screen
  local pkg="$1" f t
  f=$(frame "$pkg"); t=$(task_bounds "$pkg"); { [ -z "$f" ] || [ -z "$t" ]; } && return
  read -r fl _ fr _ <<<"$f"; read -r tl _ tr _ <<<"$t"
  if ! near "$fl" "$tl" || ! near "$fr" "$tr"; then
    log "  WARNING: $(msg checks.reported_differs pkg "$pkg" tl "$tl" tr "$tr" fl "$fl" fr "$fr")"
    WARNINGS+=("TC_$TC $2: $(msg checks.reported_differs_short app "${pkg##*.}" tl "$tl" tr "$tr" fl "$fl" fr "$fr")")
  fi
}

LAST_LAYOUT=""
# expect_layout <step> <driver pkg> <cells> [<passenger pkg> <cells>]
#   apps side by side in the app area, driver-side app on the driver side, Window bar between them,
#   cell widths from HomeScreen slot config, not in full screen.
# The checks read the HomeScreen state once (shot_and_snap) and drop that copy when they end.
expect_layout() { _expect_layout "$@"; local rc=$?; hs_drop; return $rc; }
_expect_layout() {
  local step="$1" dp="$2" dc="$3" pp="${4:-}" pc="${5:-}" why=() fs d p l t r b dl dr pl pr
  shot_and_snap "$step"; fs=$(fullscreen_status)
  d=$(frame "$dp"); [ -n "$pp" ] && p=$(frame "$pp")
  log "  ${dp##*.}: ${d:-<none>}  ${pp:+${pp##*.}: ${p:-<none>}}  fullscreen=$fs  tasks: $(task_positions | tr '\n' ' ')"
  { [ "$fs" = NONE ] || [ -z "$fs" ]; } || why+=("$(msg checks.still_fullscreen fs "$fs")")
  [ -z "$d" ] && why+=("$(msg checks.not_shown app "${dp##*.}")")
  [ -n "$pp" ] && [ -z "$p" ] && why+=("$(msg checks.not_shown app "${pp##*.}")")
  if [ -z "$pp" ] && [ "$(task_positions | wc -l | tr -d ' ')" -gt 1 ]; then why+=("$(msg checks.other_app_shown apps "$(task_positions | awk '{printf "%s ", $1}')")"); fi
  if [ ${#why[@]} -eq 0 ] || { [ -n "$d" ] && { [ -z "$pp" ] || [ -n "$p" ]; }; }; then
    local a; for a in "$dp:$dc:$d" ${pp:+"$pp:$pc:$p"}; do
      local pk=${a%%:*} rest=${a#*:}; local ec=${rest%%:*} fr=${rest#*:}
      [ -z "$fr" ] && continue
      read -r l t r b <<<"$fr"
      local c; c=$(cells $((r-l)))
      [ "$c" = "$ec" ] || why+=("$(msg checks.width_cells app "${pk##*.}" w "$((r-l))" c "$c" ec "$ec")")
      local w; w=$(task_weight "$pk"); [ -z "$w" ] || [ "$w" = "$ec" ] || why+=("$(msg checks.weight app "${pk##*.}" w "$w" ec "$ec")")
      { [ "$l" -ge $((S2_L-TOL)) ] && [ "$r" -le $((S2_R+TOL)) ]; } || why+=("$(msg checks.outside_s2 app "${pk##*.}" l "$S2_L" r "$S2_R")")
      local cut; cut=$(layout_cut "$pk" "$fr"); [ -n "$cut" ] && why+=("$cut")
    done
    if [ -n "$pp" ] && [ -n "$d" ] && [ -n "$p" ]; then
      read -r dl _ dr _ <<<"$d"; read -r pl _ pr _ <<<"$p"
      local left right; if [ "$DRIVE" = LHD ]; then left=$dr; right=$pl; else left=$pr; right=$dl; fi
      local gap=$((right-left)) room=$(( S2_R - S2_L - $(cell_px "$dc") - $(cell_px "$pc") ))
      if [ "$gap" -lt 0 ]; then why+=("$(msg checks.not_driver_side app "${dp##*.}" drive "$DRIVE")")
      else { [ "$gap" -gt 0 ] && [ "$gap" -le $((room > BARW ? room : BARW)) ]; } || why+=("$(msg checks.bad_gap gap "$gap")"); fi
    fi
  fi
  local desc="${dp##*.} ${dc}-Cell"; [ -n "$pp" ] && desc="$desc + ${pp##*.} ${pc}-Cell ($(msg checks.driver_side drive "$DRIVE" app "${dp##*.}"))"
  if [ ${#why[@]} -eq 0 ]; then record "$step" PASS "$desc"; else record "$step" FAIL "$(join_why "${why[@]}")"; fi
  LAST_LAYOUT="$dp=$d|${pp:+$pp=$p}"
  check_reported "$dp" "$step"; [ -n "$pp" ] && check_reported "$pp" "$step"
}

# expect_same_layout <step> <saved LAST_LAYOUT>: apps are back at exactly the same position as before
expect_same_layout() { _expect_same_layout "$@"; local rc=$?; hs_drop; return $rc; }
_expect_same_layout() {
  local step="$1" saved="$2" why=() e
  shot_and_snap "$step"
  local fs; fs=$(fullscreen_status); { [ "$fs" = NONE ] || [ -z "$fs" ]; } || why+=("$(msg checks.still_fullscreen fs "$fs")")
  IFS='|' read -ra items <<<"$saved"
  for e in "${items[@]}"; do
    [ -z "$e" ] && continue
    local pk=${e%%=*} before=${e#*=} now; now=$(frame "$pk")
    read -r a1 a2 a3 a4 <<<"$before"; read -r b1 b2 b3 b4 <<<"${now:-x x x x}"
    { [ -n "$now" ] && near "$a1" "$b1" && near "$a2" "$b2" && near "$a3" "$b3" && near "$a4" "$b4"; } \
      || why+=("$(msg checks.before_after app "${pk##*.}" before "${before:-<none>}" after "${now:-<none>}")")
  done
  if [ ${#why[@]} -eq 0 ]; then record "$step" PASS "$(msg checks.same_layout)"
  else record "$step" FAIL "$(join_why "${why[@]}")"; fi
}

# expect_full <step> S1S2|S2
expect_full() { _expect_full "$@"; local rc=$?; hs_drop; return $rc; }
_expect_full() {
  local step="$1" want="$2" g fs why=()
  shot_and_snap "$step"; g=$(frame "$GUIDE_PKG"); fs=$(fullscreen_status)
  log "  Guide on screen: ${g:-<none>}   fullscreen=$fs   S2=$S2_L..$S2_R   display=${DISP_W}x${DISP_H}"
  [ -z "$g" ] && { record "$step" FAIL "$(msg checks.guide_not_shown)"; return; }
  read -r gl gt gr gb <<<"$g"
  [ "$fs" = "$want" ] || why+=("$(msg checks.fullscreen_expected fs "$fs" want "$want")")
  local cut; cut=$(layout_cut "$GUIDE_PKG" "$g"); [ -n "$cut" ] && why+=("$cut")
  # SystemUI's TaskDisplayArea: a full screen app fills it, so it is the Guide's area, and its window crop is its size
  local tda xl xt xr xb cw ch; tda=$(tda_state)
  if [ -n "$tda" ]; then
    read -r xl xt xr xb cw ch <<<"$tda"
    log "  TDA (SystemUI): x=$xl..$xr y=$xt..$xb crop=${cw:-?}x${ch:-?}"
    { near "$xl" "$gl" "$EDGE" && near "$xr" "$gr" "$EDGE" && near "$xt" "$gt" "$EDGE" && near "$xb" "$gb" "$EDGE"; } \
      || why+=("$(msg checks.tda_frame l "$xl" r "$xr" t "$xt" b "$xb" gl "$gl" gr "$gr" gt "$gt" gb "$gb")")
    if [ -n "$cw" ] && [ -n "$ch" ]; then
      { near "$cw" $((xr-xl)) "$EDGE" && near "$ch" $((xb-xt)) "$EDGE"; } \
        || why+=("$(msg checks.tda_crop cw "$cw" ch "$ch" w $((xr-xl)) h $((xb-xt)))")
    fi
  else
    log "  TDA (SystemUI): $(msg checks.tda_unknown)"
  fi
  # what is missing on each side compared with the app area S2 (> 0: cut off, < 0: beyond S2)
  local dl=$((gl-S2_L)) dr=$((S2_R-gr)) dt=$((gt-S2_T)) db=$((S2_B-gb))
  if [ "$want" = S2 ]; then
    # exactly the app area S2: a full screen window matches it to the pixel, so EDGE (2dp) and not TOL
    { near "$dl" 0 "$EDGE" && near "$dr" 0 "$EDGE" && near "$dt" 0 "$EDGE" && near "$db" 0 "$EDGE"; } \
      || why+=("$(msg checks.guide_not_s2 gl "$gl" gr "$gr" gt "$gt" gb "$gb" l "$S2_L" r "$S2_R" t "$S2_T" b "$S2_B" \
                  dl "$dl" dr "$dr" dt "$dt" db "$db")")
  else
    # S1+S2: the whole app area (nothing cut off, EDGE) and beyond it over S1 (whole display outside North America)
    { { [ "$gl" -le $((S2_L-TOL)) ] || [ "$gr" -ge $((S2_R+TOL)) ]; } && [ "$dl" -le "$EDGE" ] && [ "$dr" -le "$EDGE" ] \
        && [ "$dt" -le "$EDGE" ] && [ "$db" -le "$EDGE" ]; } \
      || why+=("$(msg checks.guide_not_s1s2 gl "$gl" gr "$gr" gt "$gt" gb "$gb" l "$S2_L" r "$S2_R" w "$DISP_W")")
  fi
  if [ ${#why[@]} -eq 0 ]; then record "$step" PASS "Guide full $want (x=$gl..$gr, y=$gt..$gb)"
  else record "$step" FAIL "$(join_why "${why[@]}")"; fi
  check_reported "$GUIDE_PKG" "$step"
}

expect_popup() {
  local step="$1"; sleep 1; shot "$step"
  if has_nodes 'id/btn_confirm' 'id/btn_cancel'; then
    record "$step" PASS "$(msg checks.popup_shown)"
  else record "$step" FAIL "$(msg checks.popup_missing)"; fi
}
