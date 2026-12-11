# shellcheck shell=bash
# lib/environment.sh - Runner: environment check of this computer and the device (--check), APK installs, screen kept on.
# Sourced by auto-test.sh (not run on its own); uses the settings and state variables it defines.

########## Environment check: this computer + the device ##########
PF_ERR=0; PF_WARN=0
pf_line() { local tag=$1 pad='          '; shift; log "  $tag${pad:${#tag}} $*"; }   # tag padded to 10 characters
pf_ok()   { pf_line "[OK]" "$@"; }
pf_info() { pf_line "[INFO]" "$@"; }
pf_warn() { pf_line "$(msg env.tag_warn)" "$@"; PF_WARN=$((PF_WARN+1)); }
pf_err()  { pf_line "$(msg env.tag_err)" "$@"; PF_ERR=$((PF_ERR+1)); }

# base64 decode: GNU/Git Bash use -d, old macOS -D
b64d() { local f=-d; printf 'QQ==' | base64 -d >/dev/null 2>&1 || f=-D; base64 "$f" 2>/dev/null; }

# Package name declared in an APK (binary AndroidManifest.xml), read with Python only - no aapt / Android SDK needed
apk_package() {
  [ -f "$1" ] || return 1
  "$PY" -I - "$1" <<'PYEOF' 2>/dev/null
import struct, sys, zipfile
b = zipfile.ZipFile(sys.argv[1]).read("AndroidManifest.xml")
u16 = lambda o: struct.unpack_from("<H", b, o)[0]
u32 = lambda o: struct.unpack_from("<I", b, o)[0]
strings, pos = [], u16(2)
while pos + 8 <= len(b):
    ctype, hsize, csize = u16(pos), u16(pos + 2), u32(pos + 4)
    if ctype == 0x0001:                       # string pool
        count, flags, sstart = u32(pos + 8), u32(pos + 16), u32(pos + 20)
        for i in range(count):
            o = pos + sstart + u32(pos + hsize + 4 * i)
            if flags & 0x100:                 # UTF-8: char length, byte length, bytes
                o += 2 if b[o] & 0x80 else 1
                n = b[o]; o += 1
                if n & 0x80: n = ((n & 0x7f) << 8) | b[o]; o += 1
                strings.append(b[o:o + n].decode("utf-8", "replace"))
            else:                             # UTF-16
                n = u16(o); o += 2
                if n & 0x8000: n = ((n & 0x7fff) << 16) | u16(o); o += 2
                strings.append(b[o:o + 2 * n].decode("utf-16le", "replace"))
    elif ctype == 0x0102 and strings[u32(pos + 20)] == "manifest":   # <manifest package="...">
        astart, asize, acount = u16(pos + 24), u16(pos + 26), u16(pos + 28)
        for i in range(acount):
            a = pos + hsize + astart + i * asize
            if strings[u32(a + 4)] == "package": print(strings[u32(a + 8)]); sys.exit(0)
        sys.exit(1)
    pos += csize
sys.exit(1)
PYEOF
}

# Command that installs a missing tool on this OS
PKG_MGR=""; for m in apt-get dnf yum pacman zypper brew; do command -v "$m" >/dev/null 2>&1 && { PKG_MGR=$m; break; }; done
install_hint() {
  case "$(uname -s 2>/dev/null)" in MINGW*|MSYS*|CYGWIN*)
    case "$1" in
      adb) msg env.hint_adb_win; echo ;;
      python3) msg env.hint_python_win; echo ;;
      pillow) echo "$PY -m pip install --user pillow" ;;
      *) msg env.hint_git cmd "$1"; echo ;;
    esac; return ;;
  esac
  case "$1:$PKG_MGR" in
    adb:apt-get) echo "sudo apt-get install -y adb" ;;
    adb:dnf|adb:yum) echo "sudo $PKG_MGR install -y android-tools" ;;
    adb:pacman) echo "sudo pacman -S android-tools" ;;
    adb:zypper) echo "sudo zypper install android-tools" ;;
    adb:brew) echo "brew install --cask android-platform-tools" ;;
    adb:*) msg env.hint_adb; echo ;;
    python3:apt-get) echo "sudo apt-get install -y python3" ;;
    python3:dnf|python3:yum|python3:zypper) echo "sudo $PKG_MGR install -y python3" ;;
    python3:pacman) echo "sudo pacman -S python" ;;
    python3:brew) echo "brew install python" ;;
    python3:*) msg env.hint_python; echo ;;
    pillow:apt-get) msg env.hint_pillow_apt py "$PY"; echo ;;
    pillow:dnf|pillow:yum) echo "sudo $PKG_MGR install -y python3-pillow" ;;
    pillow:pacman) echo "sudo pacman -S python-pillow" ;;
    pillow:zypper) echo "sudo zypper install python3-Pillow" ;;
    pillow:*) echo "$PY -m pip install --user pillow" ;;
    *:apt-get) echo "sudo apt-get install -y coreutils gawk sed grep" ;;
    *:brew) echo "brew install coreutils gawk gnu-sed grep" ;;
    *) msg env.hint_cmd cmd "$1"; echo ;;
  esac
}

check_host() {
  log "$(msg env.host os "$(uname -s 2>/dev/null)" arch "$(uname -m 2>/dev/null)" bash "$BASH_VERSION")"
  local t
  for t in adb awk sed grep tr od base64 cut head tail sort wc date mkdir; do
    command -v "$t" >/dev/null 2>&1 || pf_err "$(msg env.missing_cmd cmd "$t" hint "$(install_hint "$t")")"
  done
  command -v adb >/dev/null 2>&1 && pf_ok "adb: $(adb version 2>/dev/null | head -1) ($(command -v adb))"
  if ! command -v "$PY" >/dev/null 2>&1; then pf_err "$(msg env.missing_python hint "$(install_hint python3)")"
  elif ! "$PY" -c 'import sys; sys.exit(sys.version_info < (3, 6))' >/dev/null 2>&1; then
    pf_err "$(msg env.old_python py "$PY" version "$("$PY" --version 2>&1 | head -1)" hint "$(install_hint python3)")"
  else
    pf_ok "Python: $("$PY" --version 2>&1) ($(command -v "$PY"))"
    if "$PY" -c 'import PIL' >/dev/null 2>&1; then pf_ok "$(msg env.pillow_ok)"
    else pf_warn "$(msg env.pillow_missing hint "$(install_hint pillow)")"; fi
  fi
  [ "$(printf 'QQ==' | b64d)" = A ] || pf_err "$(msg env.base64)"
  if [ "$VIDEO" != none ]; then
    if command -v ffmpeg >/dev/null 2>&1; then pf_ok "$(msg env.ffmpeg_ok)"
    else pf_info "$(msg env.ffmpeg_missing)"; fi
  fi
}

# adb connection: exactly one usable device (or the one given with -s)
check_adb() {
  command -v adb >/dev/null 2>&1 || return 1
  adb start-server >/dev/null 2>&1
  local list n st
  list=$(adb devices 2>/dev/null | tr -d '\r' | awk 'NR > 1 && NF >= 2 { s = $2; if (s == "no") s = "no_permissions"; print $1, s }')
  if [ -n "$SERIAL" ]; then
    st=$(awk -v s="$SERIAL" '$1 == s { print $2 }' <<<"$list")
    [ -z "$st" ] && { pf_err "$(msg env.no_serial serial "$SERIAL" list "$(echo $list)")"; return 1; }
  else
    n=$(grep -c . <<<"$list")
    [ "$n" = 0 ] && { pf_err "$(msg env.no_device)"; return 1; }
    [ "$n" -gt 1 ] && { pf_err "$(msg env.many_devices n "$n" list "$(awk '{printf "%s (%s)  ", $1, $2}' <<<"$list")")"; return 1; }
    st=$(awk '{ print $2 }' <<<"$list")
  fi
  case "$st" in
    device) pf_ok "$(msg env.device serial "$(awk -v s="$SERIAL" 's == "" || $1 == s { print $1; exit }' <<<"$list")")" ;;
    unauthorized) pf_err "$(msg env.unauthorized)"; return 1 ;;
    offline) pf_err "$(msg env.offline)"; return 1 ;;
    no_permissions) pf_err "$(msg env.no_permissions user "$(id -un 2>/dev/null)")"; return 1 ;;
    *) pf_err "$(msg env.bad_state state "$st")"; return 1 ;;
  esac
}

# --adb-root: restart adbd as root (userdebug / eng builds only)
adb_root_if_asked() {
  [ "$ADB_ROOT" = 1 ] || return 0
  [ "$(sh_ id -u 2>/dev/null)" = 0 ] && { pf_ok "$(msg env.root_already)"; return 0; }
  log "  adb root ..."; "${ADB[@]}" root 2>&1 | tr -d '\r' | tee -a "$LOG" >/dev/null
  sleep 2; "${ADB[@]}" wait-for-device; sleep 3
  if [ "$(sh_ id -u 2>/dev/null)" = 0 ]; then pf_ok "$(msg env.root_ok)"
  else pf_warn "$(msg env.root_failed)"; fi
}

# 3rd party Map: the default package, or the package of the APK (FakeMap.apk ships its own package name).
# An APK chosen with --map3p-apk always wins: its own package is used even when the default Fake Map is installed.
resolve_m3p() {
  [ -n "$M3P" ] && return 0
  local p; p=$(apk_package "${M3P_APK:-$M3P_APK_DEFAULT}")
  if [ "$M3P_APK_GIVEN" = 1 ] && [ -n "$p" ]; then installed "$p" && M3P=$p; return 0; fi
  if installed "${M3P_DEFAULT%%/*}"; then M3P=$M3P_DEFAULT; return 0; fi
  [ -n "$p" ] && installed "$p" && M3P=$p
  return 0
}

# Install an APK when it is needed and its package is missing (prints nothing on success)
install_apk() {   # <apk> <what>
  local out verify
  log "  $(msg env.installing what "$2" apk "$1")"
  # "Verify apps over USB" can show a confirmation on the device: switch it off for the install, then restore it
  verify=$(sh_ settings get global verifier_verify_adb_installs 2>/dev/null)
  sh_ settings put global verifier_verify_adb_installs 0 >/dev/null 2>&1
  out=$("${ADB[@]}" install -r -d -g "$1" 2>&1 | tr -d '\r' | tail -1); log "    $out"
  case "$verify" in ''|null) ;; *) sh_ settings put global verifier_verify_adb_installs "$verify" >/dev/null 2>&1 ;; esac
  case "$out" in *Success*) return 0 ;; esac
  pf_warn "$(msg env.install_failed what "$2" out "$out")"; return 1
}

# Grant every runtime permission an app requests, so no permission dialog covers the screen during a TC
grant_runtime_perms() {   # <pkg>
  [ -z "$1" ] || ! installed "$1" && return 0
  local perms
  perms=$(sh_ dumpsys package "${1%%/*}" | awk '/^ *requested permissions:/{f=1; next} f && /:$/{f=0} f && NF {print $1}' | tr '\n' ' ')
  [ -z "${perms// /}" ] && return 0
  sh_ "for p in $perms; do pm grant --user $USER_ID ${1%%/*} \$p >/dev/null 2>&1; done"
  log "  $(msg env.grant pkg "${1%%/*}")"
}

# Keep the screen on and unlocked during the run (a sleeping / locked screen breaks screenshots, taps and uiautomator)
STAYON_OLD=""
# The setting of before the run is also written next to the stop file (<stop file>.screen): "--restore" (force stop
# from the GUI, after this run was killed) reads it from there.
keep_screen_on() {
  STAYON_OLD=$(sh_ settings get global stay_on_while_plugged_in 2>/dev/null)
  case "$STAYON_OLD" in ''|null) STAYON_OLD=0 ;; esac
  [ -n "$STOP_FILE" ] && echo "$STAYON_OLD" > "$STOP_FILE.screen" 2>/dev/null
  { sh_ svc power stayon true; sh_ input keyevent KEYCODE_WAKEUP; sh_ wm dismiss-keyguard; } >/dev/null 2>&1
}
restore_screen() {
  [ -z "$STAYON_OLD" ] && [ -n "${SCREEN_FILE:-}" ] && [ -f "$SCREEN_FILE" ] && STAYON_OLD=$(tr -dc '0-9' < "$SCREEN_FILE")
  [ -n "$STAYON_OLD" ] && sh_ settings put global stay_on_while_plugged_in "$STAYON_OLD" >/dev/null 2>&1; STAYON_OLD=""
  [ -n "$STOP_FILE" ] && rm -f "$STOP_FILE.screen"; [ -n "${SCREEN_FILE:-}" ] && rm -f "$SCREEN_FILE"
  return 0
}

# 3-finger gestures are written to the touchscreen: on userdebug/eng builds restart adbd as root by itself when needed
auto_root_for_touch() {
  local t need=0
  for t in "${TCS[@]}"; do [ "${t%%_*}" = "$FAMILY" ] && tc_has "$t" needs touch && { need=1; break; }; done
  [ $need = 1 ] && [ "$NO_ADB_ROOT" = 0 ] && [ "$BUILD_TYPE" != user ] || return 0
  touch_ok && return 0
  if [ "$CHECK_ONLY" = 1 ]; then pf_info "$(msg env.touch_later build "$BUILD_TYPE")"; return 0; fi
  log "$(msg env.auto_root)"
  ADB_ROOT=1; adb_root_if_asked; TOUCH_OK=""
}

check_device() {
  log "$(msg env.device_check)"
  local uid miss g gp mp
  uid=$(sh_ id -u 2>/dev/null)
  if [ "$FAMILY" = NONE ]; then pf_err "$(msg env.not_connect product "$PRODUCT")"
  else pf_ok "platform $PLATFORM ($PRODUCT), $DRIVE, xe $EV_TYPE, build $BUILD_TYPE, user $USER_ID, adbd uid=$uid"; fi
  if [ -n "$(sh_ pidof "$HOME_PKG" 2>/dev/null)" ]; then pf_ok "$(msg env.home_running pkg "$HOME_PKG")"
  else pf_err "$(msg env.home_not_running pkg "$HOME_PKG")"; fi
  if [ -n "${CELL1:-}" ] && [ -n "${CELL2:-}" ]; then pf_ok "HomeScreen provider: 1-Cell=${CELL1}px 2-Cell=${CELL2}px"
  else pf_err "$(msg env.no_slot provider "$PROVIDER")"; fi
  if [ -n "${S2_L:-}" ]; then pf_ok "$(msg env.s2 l "$S2_L" r "$S2_R" t "$S2_T" b "$S2_B" w "$DISP_W" h "$DISP_H")"
  else pf_err "$(msg env.no_home_activity)"; fi
  miss=$(sh_ 'for t in am pm cmd content input uiautomator screencap dumpsys getevent sendevent; do command -v $t >/dev/null 2>&1 || echo $t; done' | tr '\n' ' ')
  [ -z "${miss// /}" ] && pf_ok "$(msg env.device_cmds)" \
    || pf_err "$(msg env.device_missing_cmds cmds "$miss")"
  if [ "$VIDEO" != none ]; then
    sh_ 'command -v screenrecord >/dev/null 2>&1 && echo ok' | grep -q ok && pf_ok "$(msg env.screenrecord_ok)" \
      || pf_warn "$(msg env.screenrecord_missing)"
  fi
  sh_ 'touch /sdcard/.tc_w && rm /sdcard/.tc_w && echo ok' | grep -q ok && pf_ok "$(msg env.sdcard_ok)" \
    || pf_err "$(msg env.sdcard_bad)"
  sh_ 'touch /data/local/tmp/.tc_w && rm /data/local/tmp/.tc_w && echo ok' | grep -q ok && pf_ok "$(msg env.tmp_ok)" \
    || pf_warn "$(msg env.tmp_bad)"
  if touch_ok; then pf_ok "$(msg env.touch_ok dev "$TOUCH_DEV")"
  elif [ "$BUILD_TYPE" = user ]; then pf_warn "$(msg env.touch_user dev "$TOUCH_DEV")"
  elif [ "$CHECK_ONLY" = 1 ] && [ "$NO_ADB_ROOT" = 0 ]; then pf_info "$(msg env.touch_later_dev dev "$TOUCH_DEV")"
  else pf_warn "$(msg env.touch_bad dev "$TOUCH_DEV")"; fi
  [ "$BUILD_TYPE" = user ] && pf_warn "$(msg env.user_build)"
  if sh_ dumpsys activity service CarService 2>&1 | head -3 | grep -qi 'no services\|not found\|bad activity'; then
    pf_warn "$(msg env.no_carservice)"
  else pf_ok "$(msg env.carservice_ok)"; fi
  # apps shipped next to the script
  g=${APK:-$GUIDE_APK_DEFAULT}
  if installed "$GUIDE_PKG"; then pf_ok "$(msg env.guide_installed pkg "$GUIDE_PKG")"
  elif [ -f "$g" ]; then
    gp=$(apk_package "$g")
    if [ "$gp" = "$GUIDE_PKG" ]; then pf_ok "$(msg env.guide_will_install apk "$g")"
    else pf_warn "$(msg env.guide_wrong_pkg apk "$g" pkg "${gp:-?}" want "$GUIDE_PKG")"; fi
  else pf_warn "$(msg env.guide_missing apk "$g")"; fi
  if [ "$M3P_APK_GIVEN" = 0 ] && installed "${M3P_DEFAULT%%/*}"; then pf_ok "$(msg env.m3p_installed pkg "${M3P_DEFAULT%%/*}")"
  elif [ -f "${M3P_APK:-$M3P_APK_DEFAULT}" ]; then
    mp=$(apk_package "${M3P_APK:-$M3P_APK_DEFAULT}")
    if [ -z "$mp" ]; then pf_warn "$(msg env.m3p_unreadable apk "${M3P_APK:-$M3P_APK_DEFAULT}")"
    elif [ "$M3P_APK_GIVEN" = 1 ]; then pf_ok "$(msg env.m3p_reinstall pkg "$mp" apk "$M3P_APK")"
    elif installed "$mp"; then pf_ok "$(msg env.m3p_installed_from pkg "$mp" apk "${M3P_APK:-$M3P_APK_DEFAULT}")"
    else pf_ok "$(msg env.m3p_will_install pkg "$mp" apk "${M3P_APK:-$M3P_APK_DEFAULT}")"; fi
    [ -n "$mp" ] && [ "$mp" != "${M3P_DEFAULT%%/*}" ] && log "             $(msg env.m3p_other_pkg pkg "$mp" default "${M3P_DEFAULT%%/*}")"
  else pf_warn "$(msg env.m3p_missing apk "${M3P_APK:-$M3P_APK_DEFAULT}")"; fi
  if installed "$VDC_PKG"; then pf_ok "$(msg env.vdc_installed pkg "$VDC_PKG")"
  elif [ -f "${VDC_APK:-$VDC_APK_DEFAULT}" ]; then pf_ok "$(msg env.vdc_will_install apk "${VDC_APK:-$VDC_APK_DEFAULT}")"
  else pf_warn "$(msg env.vdc_missing apk "${VDC_APK:-$VDC_APK_DEFAULT}")"; fi
}
