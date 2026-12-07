# shellcheck shell=bash
# lib/environment.sh - Runner: environment check of this computer and the device (--check), APK installs, screen kept on.
# Sourced by auto-test.sh (not run on its own); uses the settings and state variables it defines.

########## Environment check: this computer + the device ##########
PF_ERR=0; PF_WARN=0
pf_ok()   { log "  [OK]       $*"; }
pf_warn() { log "  [CẢNH BÁO] $*"; PF_WARN=$((PF_WARN+1)); }
pf_err()  { log "  [LỖI]      $*"; PF_ERR=$((PF_ERR+1)); }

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
      adb) echo "tải Android SDK Platform-Tools (https://developer.android.com/tools/releases/platform-tools), giải nén, thêm thư mục đó vào PATH" ;;
      python3) echo "cài Python 3 từ https://www.python.org/downloads/ (tích 'Add python.exe to PATH'), tắt alias 'python' của Microsoft Store" ;;
      pillow) echo "$PY -m pip install --user pillow" ;;
      *) echo "cài Git for Windows bản đầy đủ (Git Bash có sẵn lệnh $1)" ;;
    esac; return ;;
  esac
  case "$1:$PKG_MGR" in
    adb:apt-get) echo "sudo apt-get install -y adb" ;;
    adb:dnf|adb:yum) echo "sudo $PKG_MGR install -y android-tools" ;;
    adb:pacman) echo "sudo pacman -S android-tools" ;;
    adb:zypper) echo "sudo zypper install android-tools" ;;
    adb:brew) echo "brew install --cask android-platform-tools" ;;
    adb:*) echo "tải Android SDK Platform-Tools (https://developer.android.com/tools/releases/platform-tools) và thêm vào PATH" ;;
    python3:apt-get) echo "sudo apt-get install -y python3" ;;
    python3:dnf|python3:yum|python3:zypper) echo "sudo $PKG_MGR install -y python3" ;;
    python3:pacman) echo "sudo pacman -S python" ;;
    python3:brew) echo "brew install python" ;;
    python3:*) echo "cài Python 3 (https://www.python.org/downloads/)" ;;
    pillow:apt-get) echo "sudo apt-get install -y python3-pil  (hoặc: $PY -m pip install --user pillow)" ;;
    pillow:dnf|pillow:yum) echo "sudo $PKG_MGR install -y python3-pillow" ;;
    pillow:pacman) echo "sudo pacman -S python-pillow" ;;
    pillow:zypper) echo "sudo zypper install python3-Pillow" ;;
    pillow:*) echo "$PY -m pip install --user pillow" ;;
    *:apt-get) echo "sudo apt-get install -y coreutils gawk sed grep" ;;
    *:brew) echo "brew install coreutils gawk gnu-sed grep" ;;
    *) echo "cài gói chứa lệnh $1 (coreutils / awk / sed / grep)" ;;
  esac
}

check_host() {
  log "Kiểm tra máy tính: $(uname -s 2>/dev/null) $(uname -m 2>/dev/null), bash $BASH_VERSION"
  local t
  for t in adb awk sed grep tr od base64 cut head tail sort wc date mkdir; do
    command -v "$t" >/dev/null 2>&1 || pf_err "thiếu lệnh '$t' -> $(install_hint "$t")"
  done
  command -v adb >/dev/null 2>&1 && pf_ok "adb: $(adb version 2>/dev/null | head -1) ($(command -v adb))"
  if ! command -v "$PY" >/dev/null 2>&1; then pf_err "thiếu Python 3 (dùng để tìm nút, đọc Toast, tạo cử chỉ 3 ngón, viết report) -> $(install_hint python3)"
  elif ! "$PY" -c 'import sys; sys.exit(sys.version_info < (3, 6))' >/dev/null 2>&1; then
    pf_err "'$PY' là $("$PY" --version 2>&1 | head -1), cần Python >= 3.6 -> $(install_hint python3)"
  else
    pf_ok "Python: $("$PY" --version 2>&1) ($(command -v "$PY"))"
    if "$PY" -c 'import PIL' >/dev/null 2>&1; then pf_ok "Pillow (vẽ khung app + lỗi lên ảnh FAIL)"
    else pf_warn "thiếu Pillow: ảnh FAIL không được vẽ khung/chữ lỗi (test vẫn chạy) -> $(install_hint pillow)"; fi
  fi
  [ "$(printf 'QQ==' | b64d)" = A ] || pf_err "lệnh base64 không giải mã được (cần 'base64 -d' hoặc 'base64 -D')"
  if [ "$VIDEO" != none ]; then
    if command -v ffmpeg >/dev/null 2>&1; then pf_ok "ffmpeg (ghép video TC dài hơn 180s thành 1 file)"
    else log "  [INFO]     không có ffmpeg: video TC dài hơn 180s được giữ thành nhiều phần (TC_x.mp4, TC_x_part2.mp4...)"; fi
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
    [ -z "$st" ] && { pf_err "không thấy thiết bị '$SERIAL' (adb devices: $(echo $list))"; return 1; }
  else
    n=$(grep -c . <<<"$list")
    [ "$n" = 0 ] && { pf_err "không có thiết bị adb nào -> cắm cáp USB (hoặc 'adb connect <ip>:5555') và bật USB debugging"; return 1; }
    [ "$n" -gt 1 ] && { pf_err "có $n thiết bị adb, chọn một bằng -s SERIAL: $(awk '{printf "%s (%s)  ", $1, $2}' <<<"$list")"; return 1; }
    st=$(awk '{ print $2 }' <<<"$list")
  fi
  case "$st" in
    device) pf_ok "thiết bị adb: $(awk -v s="$SERIAL" 's == "" || $1 == s { print $1; exit }' <<<"$list")" ;;
    unauthorized) pf_err "thiết bị chưa cho phép máy này debug -> mở màn hình thiết bị, chấp nhận 'Allow USB debugging' (tích 'Always allow'), rồi chạy lại"; return 1 ;;
    offline) pf_err "thiết bị offline -> rút/cắm lại cáp, hoặc 'adb kill-server && adb start-server'"; return 1 ;;
    no_permissions) pf_err "Linux không cho user $(id -un 2>/dev/null) mở USB của thiết bị -> 'sudo apt-get install -y android-sdk-platform-tools-common' (udev rules) hoặc tạo /etc/udev/rules.d/51-android.rules, 'sudo usermod -aG plugdev $(id -un 2>/dev/null)', đăng nhập lại, cắm lại cáp"; return 1 ;;
    *) pf_err "thiết bị đang ở trạng thái '$st' (cần 'device')"; return 1 ;;
  esac
}

# --adb-root: restart adbd as root (userdebug / eng builds only)
adb_root_if_asked() {
  [ "$ADB_ROOT" = 1 ] || return 0
  [ "$(sh_ id -u 2>/dev/null)" = 0 ] && { pf_ok "adbd đã chạy với quyền root"; return 0; }
  log "  adb root ..."; "${ADB[@]}" root 2>&1 | tr -d '\r' | tee -a "$LOG" >/dev/null
  sleep 2; "${ADB[@]}" wait-for-device; sleep 3
  if [ "$(sh_ id -u 2>/dev/null)" = 0 ]; then pf_ok "adbd chạy với quyền root"
  else pf_warn "không chuyển được adbd sang root (bản build user không cho phép) - các TC 3 ngón có thể bị BLOCKED"; fi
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
  log "  Cài $2: $1"
  # "Verify apps over USB" can show a confirmation on the device: switch it off for the install, then restore it
  verify=$(sh_ settings get global verifier_verify_adb_installs 2>/dev/null)
  sh_ settings put global verifier_verify_adb_installs 0 >/dev/null 2>&1
  out=$("${ADB[@]}" install -r -d -g "$1" 2>&1 | tr -d '\r' | tail -1); log "    $out"
  case "$verify" in ''|null) ;; *) sh_ settings put global verifier_verify_adb_installs "$verify" >/dev/null 2>&1 ;; esac
  case "$out" in *Success*) return 0 ;; esac
  pf_warn "cài $2 thất bại ($out)"; return 1
}

# Grant every runtime permission an app requests, so no permission dialog covers the screen during a TC
grant_runtime_perms() {   # <pkg>
  [ -z "$1" ] || ! installed "$1" && return 0
  local perms
  perms=$(sh_ dumpsys package "${1%%/*}" | awk '/^ *requested permissions:/{f=1; next} f && /:$/{f=0} f && NF {print $1}' | tr '\n' ' ')
  [ -z "${perms// /}" ] && return 0
  sh_ "for p in $perms; do pm grant --user $USER_ID ${1%%/*} \$p >/dev/null 2>&1; done"
  log "  Cấp quyền runtime cho ${1%%/*}"
}

# Keep the screen on and unlocked during the run (a sleeping / locked screen breaks screenshots, taps and uiautomator)
STAYON_OLD=""
keep_screen_on() {
  STAYON_OLD=$(sh_ settings get global stay_on_while_plugged_in 2>/dev/null)
  case "$STAYON_OLD" in ''|null) STAYON_OLD=0 ;; esac
  { sh_ svc power stayon true; sh_ input keyevent KEYCODE_WAKEUP; sh_ wm dismiss-keyguard; } >/dev/null 2>&1
}
restore_screen() { [ -n "$STAYON_OLD" ] && sh_ settings put global stay_on_while_plugged_in "$STAYON_OLD" >/dev/null 2>&1; STAYON_OLD=""; }

# 3-finger gestures are written to the touchscreen: on userdebug/eng builds restart adbd as root by itself when needed
auto_root_for_touch() {
  local t need=0
  for t in "${TCS[@]}"; do [ "${t%%_*}" = "$FAMILY" ] && tc_has "$t" needs touch && { need=1; break; }; done
  [ $need = 1 ] && [ "$NO_ADB_ROOT" = 0 ] && [ "$BUILD_TYPE" != user ] || return 0
  touch_ok && return 0
  if [ "$CHECK_ONLY" = 1 ]; then log "  [INFO]     chưa ghi được vào touchscreen: khi chạy thật script sẽ tự 'adb root' (build $BUILD_TYPE)"; return 0; fi
  log "Cử chỉ 3 ngón cần root -> tự chuyển adbd sang root"
  ADB_ROOT=1; adb_root_if_asked; TOUCH_OK=""
}

check_device() {
  log "Kiểm tra thiết bị"
  local uid miss g gp mp
  uid=$(sh_ id -u 2>/dev/null)
  if [ "$FAMILY" = NONE ]; then pf_err "ro.product.name='$PRODUCT' không phải Connect Wide / Standard / Lite: không có TC nào chạy được"
  else pf_ok "platform $PLATFORM ($PRODUCT), $DRIVE, xe $EV_TYPE, build $BUILD_TYPE, user $USER_ID, adbd uid=$uid"; fi
  if [ -n "$(sh_ pidof "$HOME_PKG" 2>/dev/null)" ]; then pf_ok "HomeScreen ($HOME_PKG) đang chạy"
  else pf_err "HomeScreen ($HOME_PKG) không chạy - bật màn hình / đợi thiết bị khởi động xong"; fi
  if [ -n "${CELL1:-}" ] && [ -n "${CELL2:-}" ]; then pf_ok "HomeScreen provider: 1-Cell=${CELL1}px 2-Cell=${CELL2}px"
  else pf_err "không đọc được getSlotConfig từ $PROVIDER (adb shell không có quyền 'content call' hoặc HomeScreen chưa sẵn sàng)"; fi
  if [ -n "${S2_L:-}" ]; then pf_ok "vùng app S2: x=$S2_L..$S2_R y=$S2_T..$S2_B (màn hình ${DISP_W}x${DISP_H})"
  else pf_err "không thấy cửa sổ HomeActivity trên màn hình (màn hình tắt, hoặc app khác đang che toàn màn hình)"; fi
  miss=$(sh_ 'for t in am pm cmd content input uiautomator screencap dumpsys getevent sendevent; do command -v $t >/dev/null 2>&1 || echo $t; done' | tr '\n' ' ')
  [ -z "${miss// /}" ] && pf_ok "lệnh trên thiết bị: am pm cmd content input uiautomator screencap dumpsys getevent sendevent" \
    || pf_err "thiết bị thiếu lệnh: $miss"
  if [ "$VIDEO" != none ]; then
    sh_ 'command -v screenrecord >/dev/null 2>&1 && echo ok' | grep -q ok && pf_ok "screenrecord (video từng TC)" \
      || pf_warn "thiết bị không có screenrecord -> không có video (dùng --video none để tắt cảnh báo)"
  fi
  sh_ 'touch /sdcard/.tc_w && rm /sdcard/.tc_w && echo ok' | grep -q ok && pf_ok "ghi được /sdcard (ảnh chụp, uiautomator, video)" \
    || pf_err "không ghi được /sdcard -> không chụp ảnh / dump UI / quay video được"
  sh_ 'touch /data/local/tmp/.tc_w && rm /data/local/tmp/.tc_w && echo ok' | grep -q ok && pf_ok "ghi được /data/local/tmp (script cử chỉ 3 ngón)" \
    || pf_warn "không ghi được /data/local/tmp -> các TC 3 ngón sẽ BLOCKED"
  if touch_ok; then pf_ok "ghi được sự kiện vào touchscreen $TOUCH_DEV (cử chỉ 3 ngón)"
  elif [ "$BUILD_TYPE" = user ]; then pf_warn "không ghi được vào $TOUCH_DEV và build user không có adb root -> các TC 3 ngón sẽ BLOCKED"
  elif [ "$CHECK_ONLY" = 1 ] && [ "$NO_ADB_ROOT" = 0 ]; then log "  [INFO]     chưa ghi được vào $TOUCH_DEV - khi chạy thật script tự 'adb root' nếu có TC 3 ngón"
  else pf_warn "không ghi được vào $TOUCH_DEV kể cả sau adb root -> các TC 3 ngón sẽ BLOCKED"; fi
  [ "$BUILD_TYPE" = user ] && pf_warn "build user: lệnh homescreen_dev_mode bị bỏ qua -> TC full screen (trừ SL_1.0.18-20) sẽ N/A"
  if sh_ dumpsys activity service CarService 2>&1 | head -3 | grep -qi 'no services\|not found\|bad activity'; then
    pf_warn "không thấy CarService -> không giả lập được gear / safety mode (TC full screen, camera)"
  else pf_ok "CarService (giả lập gear / safety mode qua inject-vhal-event)"; fi
  # apps shipped next to the script
  g=${APK:-$GUIDE_APK_DEFAULT}
  if installed "$GUIDE_PKG"; then pf_ok "HomeScreenGuide ($GUIDE_PKG) đã cài"
  elif [ -f "$g" ]; then
    gp=$(apk_package "$g")
    if [ "$gp" = "$GUIDE_PKG" ]; then pf_ok "HomeScreenGuide chưa cài - sẽ tự cài từ $g khi chạy TC full screen"
    else pf_warn "$g có package '${gp:-?}', không phải $GUIDE_PKG -> TC full screen sẽ BLOCKED"; fi
  else pf_warn "chưa cài HomeScreenGuide và không có $g -> TC full screen sẽ BLOCKED"; fi
  if [ "$M3P_APK_GIVEN" = 0 ] && installed "${M3P_DEFAULT%%/*}"; then pf_ok "3rd party Map (${M3P_DEFAULT%%/*}) đã cài"
  elif [ -f "${M3P_APK:-$M3P_APK_DEFAULT}" ]; then
    mp=$(apk_package "${M3P_APK:-$M3P_APK_DEFAULT}")
    if [ -z "$mp" ]; then pf_warn "không đọc được package trong ${M3P_APK:-$M3P_APK_DEFAULT}"
    elif [ "$M3P_APK_GIVEN" = 1 ]; then pf_ok "3rd party Map: $mp - cài (đè) từ $M3P_APK khi chạy W_1.0.38 / SL_1.0.47"
    elif installed "$mp"; then pf_ok "3rd party Map đã cài: $mp (từ ${M3P_APK:-$M3P_APK_DEFAULT})"
    else pf_ok "3rd party Map chưa cài - sẽ tự cài $mp từ ${M3P_APK:-$M3P_APK_DEFAULT} khi chạy W_1.0.38 / SL_1.0.47"; fi
    [ -n "$mp" ] && [ "$mp" != "${M3P_DEFAULT%%/*}" ] && log "             (package trong APK là $mp, khác mặc định ${M3P_DEFAULT%%/*} - script dùng $mp)"
  else pf_warn "không có 3rd party Map (${M3P_APK:-$M3P_APK_DEFAULT}) -> W_1.0.38 / SL_1.0.47 sẽ N/A"; fi
}
