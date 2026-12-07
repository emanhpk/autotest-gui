# shellcheck shell=bash
# lib/record.sh - Screen recording of each test case (segments of 180 s, joined with ffmpeg when installed).
# Sourced by auto-test.sh (not run on its own); uses the settings and state variables it defines.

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
    # ends with stop_record, with the run's stop file (force stop), or when the run itself is gone (killed)
    while [ ! -f "$REC_STOP" ] && { [ -z "$STOP_FILE" ] || [ ! -f "$STOP_FILE" ]; } && kill -0 $$ 2>/dev/null; do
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
  local j
  for k in 1 2 3 4 5; do   # the next segment may still be starting on the device: interrupt until the loop has ended
    sh_ pkill -INT screenrecord >/dev/null 2>&1
    for j in 1 2 3 4 5; do sleep 0.2; kill -0 "$REC_PID" 2>/dev/null || break 2; done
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
