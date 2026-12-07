# shellcheck shell=bash
# lib/core.sh - Core of the runner: log lines (+ the --stop-file check), --events output for the GUI, small helpers.
# Sourced by auto-test.sh (not run on its own); uses the settings and state variables it defines.

log()  { echo "[$(date +%H:%M:%S)] $*" | tee -a "$LOG"; check_stop; }
# --stop-file: checked on every log line. In a $(...) subshell on_abort only ends the subshell, but the stop file stays,
# so the very next log line of the main shell stops the run too.
check_stop() {
  [ -n "$STOP_FILE" ] && [ -f "$STOP_FILE" ] && [ -z "${ABORTING:-}" ] || return 0
  ABORTING=1
  declare -F on_abort >/dev/null && on_abort
  echo "[$(date +%H:%M:%S)] Đã dừng theo yêu cầu"; exit 130
}
# --events: "@event {...}" lines on stdout only (see --help). emit <event> [key value]...
json_str() {   # quoted patterns / replacements: taken literally by every bash (3.2 .. 5.2+)
  local s=$1 b='\' q='"'
  s=${s//"$b"/"$b$b"}; s=${s//"$q"/"$b$q"}; s=${s//$'\t'/"${b}t"}; s=${s//$'\n'/"${b}n"}; s=${s//$'\r'/}
  printf '"%s"' "$s"
}
emit() {
  [ "$EVENTS" = 1 ] || return 0
  local out; out="{\"ev\":$(json_str "$1")"; shift
  while [ $# -ge 2 ]; do out="$out,$(json_str "$1"):$(json_str "$2")"; shift 2; done
  printf '@event %s}\n' "$out"
}
join_why() { local out="$1"; shift; for w in "$@"; do out="$out; $w"; done; echo "$out"; }
abs() { echo $(( $1 < 0 ? -$1 : $1 )); }
near() { [ "$(abs $(( $1 - $2 )))" -le "${3:-$TOL}" ]; }
