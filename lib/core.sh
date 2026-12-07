# shellcheck shell=bash
# lib/core.sh - Core of the runner: log lines (+ the --stop-file check), --events output for the GUI, small helpers.
# Sourced by auto-test.sh (not run on its own); uses the settings and state variables it defines.

# ---- Texts: lib/strings/<lang>.strings (--lang), one "key = text" line per text; read without Python (needed before
# Python is checked) and without associative arrays (bash 3.2): every text becomes the variable S_<key, . -> __>.
load_strings() {   # <file>
  local line key text b='\' nl=$'\n' tab=$'\t' one=$'\001'
  [ -f "$1" ] || { echo "[ERROR] $1 is missing (copy the whole lib/ folder with the script)"; return 1; }
  while IFS= read -r line || [ -n "$line" ]; do
    line=${line%$'\r'}; line=${line#"${line%%[! ]*}"}
    case "$line" in ''|'#'*) continue ;; *=*) ;; *) continue ;; esac
    key=${line%%=*}; key=${key%"${key##*[! ]}"}
    text=${line#*=}; text=${text#"${text%%[! ]*}"}; text=${text%"${text##*[! ]}"}
    # escapes: \\ (kept aside first), \n, \t, \s; quoted patterns / replacements are literal in every bash
    text=${text//"$b$b"/"$one"}; text=${text//"${b}n"/"$nl"}; text=${text//"${b}t"/"$tab"}; text=${text//"${b}s"/" "}
    text=${text//"$one"/"$b"}
    printf -v "S_${key//./__}" '%s' "$text"
  done < "$1"
}
# msg <key> [name value]...: the text of <key> in the run's language, {name} replaced by value (the key if unknown)
msg() {
  local v="S_${1//./__}" s; s=${!v:-$1}; shift
  while [ $# -ge 2 ]; do s=${s//"{$1}"/"$2"}; shift 2; done
  printf '%s' "$s"
}

log()  { echo "[$(date +%H:%M:%S)] $*" | tee -a "$LOG"; check_pause; check_stop; }
# --pause-file: while that file exists the run waits at its next log line (= after the action in progress), until the
# file is removed or the stop file appears. The notes go to stderr: a log line may run inside a $(...) capture.
check_pause() {
  [ -n "${PAUSE_FILE:-}" ] && [ -f "$PAUSE_FILE" ] || return 0
  echo "[$(date +%H:%M:%S)] $(msg core.paused)" | tee -a "$LOG" >&2
  while [ -f "$PAUSE_FILE" ]; do
    [ -n "$STOP_FILE" ] && [ -f "$STOP_FILE" ] && return 0
    sleep 0.3
  done
  echo "[$(date +%H:%M:%S)] $(msg core.resumed)" | tee -a "$LOG" >&2
}
# --stop-file: checked on every log line. In a $(...) subshell on_abort only ends the subshell, but the stop file stays,
# so the very next log line of the main shell stops the run too.
check_stop() {
  [ -n "$STOP_FILE" ] && [ -f "$STOP_FILE" ] && [ -z "${ABORTING:-}" ] || return 0
  ABORTING=1
  declare -F on_abort >/dev/null && on_abort
  echo "[$(date +%H:%M:%S)] $(msg core.stopped)"; exit 130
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
