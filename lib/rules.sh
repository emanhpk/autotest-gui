# shellcheck shell=bash
# lib/rules.sh - Runner: whether a test case applies to this device (from its platform / drive / requires / needs in the YAML).
# Sourced by auto-test.sh (not run on its own); uses the settings and state variables it defines.

# <word> listed in a TC's <field> of the YAML file (requires / needs)?
tc_has() { case " $(tc_meta "$1" "$2") " in *" $3 "*) return 0 ;; esac; return 1; }
# "requires:" key -> the variable holding that app, and how it is named / passed in messages
app_var() {
  case "$1" in
    app1) echo APP1 ;; ax1) echo AX1 ;; ax2) echo AX2 ;; lapp) echo LAPP ;; camera) echo CAM ;; map3p) echo M3P ;;
    phone) echo PHONE ;; vc) echo VC ;; btm) echo BTM ;; call) echo CALL ;; man) echo MAN ;; gleo) echo GLEO ;;
    guide_pkg) echo GUIDE_PKG ;;
  esac
}
app_label() {
  case "$1" in
    app1) echo "App 1 (media, --app1)" ;; ax1) echo "App 1 (appmarket, --app1-close)" ;; ax2) echo "App 2 (radio, --app2)" ;;
    lapp) echo "landscape-only (--landscape-app)" ;; camera) echo "Camera (--camera)" ;;
    map3p) echo "3rd party Navi/Map (--map3p / --map3p-apk)" ;; phone) echo "Phone (--phone)" ;;
    vc) echo "Vehicle control (--vehicle-control)" ;; btm) echo "Bluetooth music (--bt-music)" ;; call) echo "Call (--call)" ;;
    man) echo "Manual (--manual)" ;; gleo) echo "Gleo (--gleo)" ;; guide_pkg) echo "HomeScreenGuide (--apk)" ;;
  esac
}

# Why a test case cannot run on this device (empty = applicable). Everything comes from the TC's entry in the YAML:
# platform, drive, requires (apps), needs (vehicle / build).
not_applicable() {
  local fam=${1%%_*} side key var c
  [ "$fam" = "$FAMILY" ] || { echo "platform $PLATFORM không thuộc bộ TC_$fam ($([ "$fam" = W ] && echo "Connect Wide" || echo "Connect Standard/Lite"))"; return; }
  side=$(tc_meta "$1" drive)
  [ -n "$side" ] && [ "$side" != "$DRIVE" ] && { echo "TC dành cho $side, máy là $DRIVE"; return; }
  for key in $(tc_meta "$1" requires); do
    case "$key" in app1|guide_pkg) continue ;; esac   # checked in the main loop (BLOCKED) / installed from the APK first
    var=$(app_var "$key"); c=${!var}
    [ -z "$c" ] && { echo "không có app $(app_label "$key") trên máy (xem dòng 'Apps:' trong log)"; return; }
    installed "${c%%/*}" || { echo "thiếu app ${c%%/*}"; return; }
  done
  if tc_has "$1" needs s1s2; then
    case "$EV_TYPE" in EV|HEV|PHEV) ;; *) echo "xe $EV_TYPE: HomeScreen không bao giờ cho full S1+S2"; return ;; esac
  fi
  if tc_has "$1" needs safety_popup && [ "$EV_TYPE" != EV ]; then echo "xe $EV_TYPE không có popup safety mode (chỉ EV)"; return; fi
  if tc_has "$1" needs dev_mode && [ "$BUILD_TYPE" = user ]; then
    echo "build user: lệnh homescreen_dev_mode bị bỏ qua, không ép được fullscreen_available"; return
  fi
}
# Can events be injected into the touchscreen? (a lone SYN_REPORT is harmless). Result cached in TOUCH_OK.
TOUCH_OK=""
touch_ok() {
  [ -z "$TOUCH_OK" ] && { sh_ "sendevent $TOUCH_DEV 0 0 0 2>/dev/null && echo ok" | grep -q ok && TOUCH_OK=1 || TOUCH_OK=0; }
  [ "$TOUCH_OK" = 1 ]
}
