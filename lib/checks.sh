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
  # every scratch variable is local: bash scope is dynamic, so a1..a4 would overwrite the TC's own a1 / a2 / a3
  local step="$1" saved="$2" why=() e items a1 a2 a3 a4 b1 b2 b3 b4
  shot_and_snap "$step"
  local fs; fs=$(fullscreen_status); { [ "$fs" = NONE ] || [ -z "$fs" ]; } || why+=("$(msg checks.still_fullscreen fs "$fs")")
  IFS='|' read -ra items <<<"$saved"
  # nothing saved: the step that was to measure the layout did not get to it
  [ -z "${saved//|/}" ] && why+=("$(msg checks.no_saved_layout)")
  for e in ${items[@]+"${items[@]}"}; do   # (bash 3.2: an empty array is "unbound" under set -u)
    [ -z "$e" ] && continue
    local pk=${e%%=*} before=${e#*=} now; now=$(frame "$pk")
    read -r a1 a2 a3 a4 <<<"$before"; read -r b1 b2 b3 b4 <<<"${now:-x x x x}"
    { [ -n "$now" ] && near "$a1" "$b1" && near "$a2" "$b2" && near "$a3" "$b3" && near "$a4" "$b4"; } \
      || why+=("$(msg checks.before_after app "${pk##*.}" before "${before:-<none>}" after "${now:-<none>}")")
  done
  if [ ${#why[@]} -eq 0 ]; then record "$step" PASS "$(msg checks.same_layout)"
  else record "$step" FAIL "$(join_why "${why[@]}")"; fi
}

# expect_full <step> S1S2|S2 [<pkg>]: <pkg> (default the Guide) is in full screen S1S2 / S2
expect_full() { _expect_full "$@"; local rc=$?; hs_drop; return $rc; }
_expect_full() {
  local step="$1" want="$2" pkg="${3:-$GUIDE_PKG}" g fs why=() name
  name=$([ "$pkg" = "$GUIDE_PKG" ] && echo Guide || echo "${pkg##*.}")
  shot_and_snap "$step"; g=$(frame "$pkg"); fs=$(fullscreen_status)
  log "  $name on screen: ${g:-<none>}   fullscreen=$fs   S2=$S2_L..$S2_R   display=${DISP_W}x${DISP_H}"
  if [ -z "$g" ]; then
    log "  resumed: $(sh_ dumpsys activity activities 2>/dev/null | grep -m1 -E 'mResumedActivity|topResumedActivity' | sed 's/^ *//')"
    if [ "$pkg" = "$GUIDE_PKG" ]; then record "$step" FAIL "$(msg checks.guide_not_shown)"; else record "$step" FAIL "$(msg checks.not_shown app "${pkg##*.}")"; fi
    return
  fi
  read -r gl gt gr gb <<<"$g"
  [ "$fs" = "$want" ] || why+=("$(msg checks.fullscreen_expected fs "$fs" want "$want")")
  local cut; cut=$(layout_cut "$pkg" "$g"); [ -n "$cut" ] && why+=("$cut")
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
  if [ ${#why[@]} -eq 0 ]; then record "$step" PASS "$name full $want (x=$gl..$gr, y=$gt..$gb)"
  else record "$step" FAIL "$(join_why "${why[@]}")"; fi
  check_reported "$pkg" "$step"
}

expect_popup() {
  local step="$1"; sleep 1; shot "$step"
  if has_nodes 'id/btn_confirm' 'id/btn_cancel'; then
    record "$step" PASS "$(msg checks.popup_shown)"
  else record "$step" FAIL "$(msg checks.popup_missing)"; fi
}

# The apps on screen now, driver side first: "<driver pkg> <weight>" then "<passenger pkg> <weight>" (one line each)
apps_driver_first() {
  if [ "$DRIVE" = LHD ]; then task_positions; else task_positions | awk '{ l[NR] = $0 } END { for (i = NR; i >= 1; i--) print l[i] }'; fi
}

# expect_two <step> <driver cells> <passenger cells>: two apps side by side with these widths, whichever apps they are
expect_two() {
  local step="$1" d p
  d=$(apps_driver_first | sed -n 1p); p=$(apps_driver_first | sed -n 2p)
  [ -z "$p" ] && { shot "$step"; record "$step" FAIL "$(msg checks.two_apps_expected apps "$(task_positions | tr '\n' ' ')")"; return 1; }
  expect_layout "$step" "${d%% *}" "$2" "${p%% *}" "$3"
}

# expect_pair <step> <pkg A> <cells A> <pkg B> <cells B>: A and B side by side, on whichever side each one is
expect_pair() {
  local step="$1" a="$2" ac="$3" b="$4" bc="$5" d
  d=$(apps_driver_first | sed -n 1p); d=${d%% *}
  if [ "$d" = "$b" ]; then expect_layout "$step" "$b" "$bc" "$a" "$ac"; else expect_layout "$step" "$a" "$ac" "$b" "$bc"; fi
}

# expect_now <step>: the layout on screen now is a valid one (apps where HomeScreen says, not full screen) - for
# "layout follows the last change", where the TC does not say which layout
expect_now() {
  local step="$1" d p
  d=$(apps_driver_first | sed -n 1p); p=$(apps_driver_first | sed -n 2p)
  log "  layout now: $(task_positions | tr '\n' ' ')"
  [ -z "$d" ] && { shot "$step"; record "$step" FAIL "$(msg checks.no_app_shown)"; return 1; }
  if [ -n "$p" ]; then expect_layout "$step" "${d%% *}" "${d##* }" "${p%% *}" "${p##* }"; else expect_layout "$step" "${d%% *}" "${d##* }"; fi
}

# expect_shown <step> <pkg>: <pkg> is on screen and nothing is in full screen
expect_shown() {
  local step="$1" pkg="$2" f fs
  shot_and_snap "$step"; f=$(frame "$pkg"); fs=$(fullscreen_status); hs_drop
  log "  ${pkg##*.}: ${f:-<none>}  fullscreen=$fs  tasks: $(task_positions | tr '\n' ' ')"
  if [ -z "$f" ]; then record "$step" FAIL "$(msg checks.not_shown app "${pkg##*.}")"
  elif [ -n "$fs" ] && [ "$fs" != NONE ]; then record "$step" FAIL "$(msg checks.still_fullscreen fs "$fs")"
  else record "$step" PASS "$(msg checks.shown app "${pkg##*.}")"; fi
}

# expect_aa <step>: Android Auto fills the app area S2 (full S2) and there is no Window bar
expect_aa() {
  local step="$1" a="${AA%%/*}" f l t r b why=()
  f=$(frame "$a"); shot "$step"
  log "  AA ($a): ${f:-<none>}   S2=$S2_L..$S2_R"
  if [ -z "$f" ]; then record "$step" FAIL "$(msg checks.not_shown app "$a")"; return 1; fi
  read -r l t r b <<<"$f"
  { near "$l" "$S2_L" $((TOL+BARW)) && near "$r" "$S2_R" $((TOL+BARW)); } || why+=("$(msg checks.aa_not_s2 l "$l" r "$r" sl "$S2_L" sr "$S2_R")")
  if [ ${#why[@]} -eq 0 ]; then record "$step" PASS "AA full S2 (x=$l..$r)"; else record "$step" FAIL "$(join_why "${why[@]}")"; fi
  expect_wbar "$step" none
}
