#!/usr/bin/env bash
# s23-ultra-tweaks installer. Runs on your computer (macOS or Linux) with the phone on USB:
#   curl -fsSL https://raw.githubusercontent.com/dtechterminal/s23-ultra-tweaks/main/install.sh | bash
# It asks which tweaks you want, then pushes them to the phone and applies them. Everything it
# does on the phone is undone by a reboot. Run it again after each reboot (it offers your last picks).
# To run it without questions, answer them up front (put these before "bash"):
#   S23T_PICKS="A 16 battery"  what you'd type at the menu: category letters, numbers, tweak names, or "all"
#   S23T_AUTO=on|off           re-apply the picks at every boot, or not
#   S23T_YES=1                 take the default at each yes/no question (apply your last picks; continue;
#                              autostart as the phone has it now)
set -euo pipefail
# The whole script is inside main(), so a partial download can't run half a script and nothing
# below can read the rest of the script from stdin (curl | bash).
main() {
REPO=dtechterminal/s23-ultra-tweaks
VERSION=v1.8.38
AIRDROP_KBASE=5.15.197-android13-8-34343818-ab; AIRDROP_FW="S918WVLU8GZIF S918BXXUAGZIF S918U1UEU8GZIF S918USQU8GZIF S918NKSU8GZIF S9180ZHU8GZIF S918BXXSAGZK4 S918NKSS8GZK3 SC52DOMS1FZK7 S9180ZHS8GZK4 S918U1UES8GZK4 S918USQS8GZK4"   # as in device/tweaks.sh
PHONE_DIR=/data/adb/s23tweaks          # state (and the code, when the module isn't installed)
MODULE_DIR=/data/adb/modules/s23_ultra_tweaks
APPLY_LOCK=/dev/s23tweaks_apply.lock   # holds the pid of the apply that is running (as in device/tweaks.sh)

say()  { printf '\033[1m%s\033[0m\n' "$*"; }
info() { printf '  %s\n' "$*"; }
# die exits with DIED, so the exit trap knows the reason was given already. A flag wouldn't do: inside
# $(...) die ends only that subshell, and the script then stops on the failed assignment.
DIED=86
die()  { printf '\033[31mError:\033[0m %s\n' "$*" >&2; exit $DIED; }
# Any other way out than the end, a die or Ctrl-C is a command that failed under "set -e": say so, and
# where, instead of stopping without a word. The ERR trap notes the place (-E: also inside functions).
# The report goes to a copy of stderr, as bash 3.2 runs the exit trap with the failed command's redirections.
# adb isn't given that copy (3>&-): the adb server its first call starts lives on, and holding the copy
# it would keep "bash install.sh 2>&1 | tee log" waiting after the installer has finished.
W=""; failed_at=""; exec 3>&2
on_exit() {
  [ -z "$W" ] || rm -rf "$W"
  case $1 in
    0|129|130|143) ;;
    "$DIED") exit 1 ;;
    *) printf '\033[31mError:\033[0m the installer stopped unexpectedly (exit code %s)%s\n' "$1" "${failed_at:+ at $failed_at}" >&3
       printf '  Please report it with the lines above: https://github.com/%s/issues\n' "$REPO" >&3 ;;
  esac
}
trap 'on_exit $?' EXIT
trap 'exit 130' INT; trap 'exit 143' TERM; trap 'exit 129' HUP   # stopped from outside: no report
set -E; trap 'failed_at="line $LINENO (from ${BASH_LINENO[*]}): $BASH_COMMAND"' ERR
# A closed input (EOF) must not count as Enter, which means "all tweaks" and "yes". The answer is in $ans.
ask()  {
  [ -r /dev/tty ] || die "needs an interactive terminal (it asks questions). To run without one, set S23T_PICKS, S23T_AUTO and S23T_YES=1"
  read -r -p "$1" ans </dev/tty || die "no answer (no terminal, or the input was closed). To run without questions, set S23T_PICKS, S23T_AUTO and S23T_YES=1"
}
# yesno QUESTION y|n: true for yes. Enter takes the default (the second argument), and so does S23T_YES=1.
yesno() {
  if [ "${S23T_YES:-}" = 1 ]; then info "$1 $([ "$2" = y ] && echo yes || echo no) (S23T_YES)"; ans=""
  elif [ "$2" = y ]; then ask "$1 [Y/n] "; else ask "$1 [y/N] "; fi
  case "$ans" in [Yy]*) return 0 ;; [Nn]*) return 1 ;; esac
  [ "$2" = y ]
}

command -v adb >/dev/null || die "adb not found. Install Android platform-tools: https://developer.android.com/tools/releases/platform-tools"
command -v curl >/dev/null || die "curl not found"
command -v tar >/dev/null || die "tar not found"
if command -v sha256sum >/dev/null; then sha() { sha256sum "$1" | cut -d' ' -f1; }; else sha() { shasum -a 256 "$1" | cut -d' ' -f1; }; fi
case "${S23T_AUTO:-}" in ''|on|off) ;; *) die "S23T_AUTO is on or off, not '$S23T_AUTO'" ;; esac
[ -z "${S23T_SRC:-}" ] || [ -f "$S23T_SRC/device/tweaks.sh" ] || die "S23T_SRC: there is no device/tweaks.sh in $S23T_SRC"

# ---- pick the phone ----
devs=(); while read -r d; do devs+=("$d"); done < <(adb devices </dev/null 3>&- | awk 'NR>1 && $2=="device" {print $1}')
[ ${#devs[@]} -gt 0 ] || die "no phone found. Plug it in over USB, enable USB debugging and accept the prompt on the phone."
if [ ${#devs[@]} -gt 1 ]; then
  SERIAL=""; for d in "${devs[@]}"; do if [ "$d" = "${ANDROID_SERIAL:-}" ]; then SERIAL=$d; fi; done   # adb's own way to name the phone
  if [ -z "$SERIAL" ]; then
    say "Several devices are connected:"; for i in "${!devs[@]}"; do info "$((i+1))) ${devs[$i]}"; done
    ask "Which one? "; n=$ans; [[ "$n" =~ ^[0-9]+$ ]] && [ "$n" -ge 1 ] && [ "$n" -le ${#devs[@]} ] || die "no device picked"
    SERIAL=${devs[$((n-1))]}
  fi
else SERIAL=${devs[0]}; fi
a() { adb -s "$SERIAL" "$@" </dev/null 3>&-; }
# sh_ COMMAND: what the command prints on the phone. One that fails there (a grep that finds nothing, a
# file that isn't there) just prints nothing; under "set -e" and pipefail it must not end the installer.
sh_() { a shell "$@" | tr -d '\r' || true; }

model=$(sh_ getprop ro.product.model); build=$(sh_ getprop ro.build.PDA); csc=$(sh_ getprop ro.csc.sales_code)
kernel=$(sh_ uname -r); android=$(sh_ getprop ro.build.version.release)
[ -n "$model" ] || die "the phone didn't answer. Unlock it, check the USB debugging prompt, and run this again."
say "Phone: $model, firmware $build ($csc), Android $android"
case "$model" in SM-S918*|SC-52D) ;; *) die "this is for the Galaxy S23 Ultra (SM-S918*), not $model" ;; esac

# ---- root ----
root_ok() { [ "$(sh_ 'su -c id -u' 2>/dev/null)" = 0 ]; }
if ! root_ok; then
  info "No root for adb yet. Restarting adb on the phone (a shell started before KernelSU never gets root)..."
  a usb >/dev/null 2>&1 || true; sleep 3; a wait-for-device; sleep 2
fi
root_ok || die "no root. On the phone: open DFRoot and tap LAUNCH ROOT, then in KernelSU > Superuser allow Shell. Then run this again. See https://github.com/$REPO#before-you-start"

# pre-release builds lived in /data/local/tmp/s23tweaks: carry the picks and the Play services backup over
sh_ "su -c '[ -d /data/local/tmp/s23tweaks ] && [ ! -e $PHONE_DIR/choices ] && mkdir -p $PHONE_DIR && cp -r /data/local/tmp/s23tweaks/choices /data/local/tmp/s23tweaks/backup $PHONE_DIR/ 2>/dev/null; true'" >/dev/null
# With the KernelSU module installed (and active), drive its copy instead of installing a second one.
# The check answers yes or no: no answer is adb failing, and taking that for "no module" would install
# a second copy (and its own autostart) next to the module.
TW=$PHONE_DIR/tweaks.sh; use_module=0
case "$(sh_ "su -c '[ -f $MODULE_DIR/tweaks.sh ] && [ ! -e $MODULE_DIR/remove ] && [ ! -e $MODULE_DIR/disable ] && echo yes || echo no'")" in
  yes) TW=$MODULE_DIR/tweaks.sh; use_module=1
       info "The S23 Ultra Tweaks KernelSU module is installed; using it (no download needed)." ;;
  no)  ;;
  *)   die "the phone stopped answering. Check the cable and run this again." ;;
esac

# ---- the tweaks ----
# Grouped in categories. A category letter picks every available tweak in it.
# One line per tweak, in menu order: id|category|gate|opt-in|description (no "|" in the description).
#   The number in the menu is the line's position here, and docs/GUIDE.md uses those numbers: add new
#   tweaks at the end.
#   gate    "-", or the name of the can_<gate>/why_<gate> pair below that says whether this phone can
#           take the tweak (used only when the phone's tweaks.sh can't say so itself, see "probe")
#   opt-in  1 = not part of "all" or of a category pick; it has to be picked by its number or name
# tools/check.py reads the lines between the two marker lines.
cats=(A B C D E F)
catname=("Connectivity" "Camera" "Display and graphics" "Galaxy AI and Samsung apps" "Battery and settings" "Carrier")
ids=(); cat=(); gate=(); optin=(); desc=()
while IFS='|' read -r t_id t_cat t_gate t_optin t_text; do
  case "$t_id" in '#'*) continue ;; esac
  case " ${cats[*]} /$t_optin" in *" $t_cat "*/[01]) ;; *) die "bad line in the tweak list: $t_id" ;; esac
  [ -n "$t_gate" ] && [ -n "$t_text" ] || die "bad line in the tweak list: $t_id"
  ids+=("$t_id"); cat+=("$t_cat"); gate+=("$t_gate"); optin+=("$t_optin"); desc+=("$t_text")
done <<'EOF'
# >>> TWEAKS
airdrop|A|airdrop|0|AirDrop: Quick Share > Share with Apple devices (S24 Wi-Fi driver + Google's Mosey; 20 MB download)
wifi7|A|airdrop|0|Wi-Fi 7 multi-link (MLO) with Wi-Fi 7 routers: S24 wpa_supplicant + driver MLO settings (adds AirDrop)
hotspot6g|A|-|0|6 GHz hotspot: Mobile Hotspot > Band offers 6 GHz (Wi-Fi 6E, 160 MHz); the country isn't changed, so Samsung Wallet keeps working
logvideo|B|-|0|Log video: Log recording in Camera > Pro video
camextras|B|-|0|Camera extras: Director's view (front + back at once) and Super steady horizontal lock
camerahdr|B|-|0|Camera HDR processing: puts back the multi-frame and low-light HDR steps One UI 9 removed (untested; 21 MB download)
hdr2023|B|-|1|2023 ArcSoft HDR: the HDR engines of One UI 6 instead of today's (hybrid + bracketed HDR; 28 MB download; pick it by number)
autoframe|B|-|1|4K auto framing: the S24's UHD auto framing in video (reported to make the camera fail; pick it by number)
tenbit|B|-|0|Front-camera 10-bit: apps can record 10-bit HDR (HLG10) video with the selfie cameras (patches a copy of the camera driver)
wideflash|B|-|0|Flash on 0.6x ultrawide: Photo flash and Video torch on the ultrawide lens, plus its Camera Assistant menu
prowbtint|B|-|0|White-balance tint in Pro: the Tint slider next to the colour temperature in Pro and Pro video
zoomrocker|B|-|0|Video zoom rocker: the smooth zoom rocker/slider in the standard Video mode
videosoftening|B|-|0|Video softening: Camera Assistant's Off / Medium / High video softening, which reduces over-sharpening
afcontrol|B|-|0|Autofocus controls: Camera Assistant's AF speed and AF sensitivity
aelimit|B|-|0|Auto exposure limit: Camera Assistant's cap on how far the camera raises ISO or slows the shutter
slowmoaf|B|-|0|Touch focus in Slow motion: tap the viewfinder to focus while recording a slow-motion video
extstorage|B|-|0|Record to USB-C storage: record straight to a USB-C SSD or drive in every video mode
anamorphic|B|-|0|Anamorphic desqueeze: Camera Assistant's 1.33x / 1.55x / 2.0x anamorphic lens desqueeze
profps|B|-|0|Frame-rate unlocks: 24 fps in standard Video (FHD, UHD and 8K, rear and front); Pro video 4K/21:9 25/48/50/100/120, FHD 25/48/50/100, 8K 25 and the 10x super tele at 25/48/50; and Slow motion 4K120/FHD120 with the FHD240 menu entry rebuilt (24 fps and the 10x need a stock Samsung Camera the patch knows; the other rates are XML-only and work anywhere)
uhd60lenses|B|-|0|4K60 on all lenses in Video: keeps the 0.6x, 1x, 3x and 10x lens buttons available at UHD 60 fps instead of a remosaic crop (experimental: no stabilization at 3x/10x, can freeze while zooming)
display|C|-|0|Always On Display: lock screen wallpaper, and AOD brightness that follows the room light
colortone|C|ct|0|Adaptive color tone: Settings > Display, the screen's colour follows the room light (1 MB download)
vulkan|C|-|0|Vulkan rendering: apps draw with Vulkan instead of OpenGL
weather|C|-|0|Lock screen weather effect: rain, snow, fog or sun over the lock screen wallpaper, following Samsung Weather (installs a 12 KB AI Core stub app)
galaxyai|D|-|0|Galaxy AI apps: the S24's Now Brief, Creative Studio and Call Assist (219 MB download)
highlights|D|-|0|Notification highlights: Galaxy AI sorts important notifications to the top of the panel and summarizes long or repeated chats, on the phone; needs a Samsung account, and summaries appear with the screen off
audioeraser|D|-|0|Audio Eraser: remove wind, noise, music or voices from videos in Gallery (34 MB download)
settingssearch|D|-|0|Settings search: the S24's new Settings search bar; natural-language answers stay off (10 MB download)
callscreen|D|lc|0|Call screening: installs Samsung Language Core; screening, greeting, voice messages and the AI summary work; AI replies untested (persistent; 3.1 GB download)
bargein|D|-|0|Bixby barge-in: talk over Bixby while it answers (untested)
battery|E|-|0|Battery health page: Settings > Battery > Battery information shows health and cycles
features|E|-|0|Extra settings: louder VoIP calls (and Auto power on/off on Chinese models)
hideksu|E|ksu|0|HideKSU: hide the KernelSU root manager from apps, so root-aware apps like CRED stop crashing (patched services.jar; 12 MB download; needs the KernelSU manager installed)
wearretry|E|-|0|Watch battery fix: Play services stops retrying a Galaxy Watch every few seconds while it's away or not answering (needs the AirDrop download; untested)
callrec|F|rec|0|Call recording in the Samsung Phone app
india|F|csc|0|India carrier config for Airtel/Jio SIMs: 'Use 5G standalone networks' switch, call recording, Smart IVR, message cards, plus Samsung Wallet India (UPI, DigiLocker, transit) and the 6 GHz hotspot by reporting the phone as the Indian model; reverts on reboot, the sales code on disk is untouched
dual5g|F|-|0|Dual SIM 5G: 5G standalone on both SIMs at once instead of only the data SIM (adds your SIMs' country to the modem's 5G+5G list; stays until un-picked; the original is backed up first)
nronly|F|-|0|Network mode: 'LTE only' and '5G only' for both SIMs (Settings > Connections > Mobile networks > Network mode; 5G only means standalone 5G, with no signal where there is none)
natroam|F|-|0|India: no 'R' roaming icon on national roaming (an Airtel or Jio SIM from another circle counts as home; roaming abroad still shows)
rambler|D|-|0|Gboard Rambler: the Pixel 10/11's Gemini voice typing that drops filler words and takes spoken edits (Gboard settings > Voice typing > Dictation type > Rambler)
chargewatts|C|cw|1|Charging watts: the lock screen and Always On Display charging lines show the power going into the battery and what holds it back, e.g. 'Super fast charging 2.0: 63% • 10.8 W (phone warm)' (patched SystemUI, checked by MD5; AOD needs the built-in Always On Display 8.9.65.90; 9 MB download; pick it by number)
wifi7icon|A|cw|1|Wi-Fi 7 status icon: a Wi-Fi 7 (802.11be) connection shows Samsung's own Wi-Fi 7 icon in the status bar instead of the Wi-Fi 6 one (the drawables and icon are already in SystemUI; this just lets WifiRepositoryImpl reach them). Same patched SystemUI as Charging watts, checked by MD5; experimental; pick it by number)
nowbriefnews|D|nb|0|Now Brief news: Now Brief's News card (top stories for the SIM's country). Now Brief shows it only when Samsung News is installed, and the S23 has none, so this installs Samsung's own Samsung News from the Galaxy Store (36 MB; kept only if signed by Samsung). Stays after a reboot; unpicking uninstalls it. Audio Brief needs no tweak: Now Brief settings > Show Audio Brief button
camlab|B|-|1|Camera lab (experimental): Super steady and Night hyperlapse in Hyperlapse, and Camera Assistant's DOF adapter correction (newer models' camera switches the S23's own Camera app has)
usbncm|A|-|1|USB tethering for Macs: USB tethering uses CDC-NCM instead of Samsung's RNDIS, which macOS (and Linux, and Windows 11) drives without extra drivers; Windows 7/8 and many Windows 10 PCs need RNDIS, so leave it off there. While it's on, Samsung's USB tethering switch greys out with a MirrorLink note; unplug the cable to stop. The computer sees the phone under its own name (Settings > About phone > Name, read at each apply) from the next replug, not SAMSUNG_Android. Stays after a reboot; unpicking puts RNDIS back (tested with a Mac; pick it by number)
applehotspot|A|-|1|Hotspot as an iPhone Personal Hotspot: the Mobile Hotspot adds Apple's Personal Hotspot element to its beacons, so a Mac (and iPhones and iPads) treats it as an iPhone hotspot: macOS marks the connection expensive and uses Low Data Mode, so less background traffic. Not Instant Hotspot (that needs an iPhone on your Apple Account). A small helper adds it at each hotspot start; turn the hotspot off and on once after applying (tested with a Mac; pick it by number)
lmkfix|E|-|1|Fewer app reloads: Android's memory killer stops closing background apps every few seconds. Samsung's lmkd counts zram as if it held only as much as it uses (ratio 1), so it thinks swap is nearly full with gigabytes free; this sets its own swap_compression_ratio to 3 (zram measured at about 3x). Lasts until a reboot
netspeed|C|-|1|Network speed in the status bar: shows how fast data is moving (Samsung's own speed meter, which SystemUI has but Settings hides on most S23 firmware). Stays after a reboot until you unpick it
nosecure|E|-|1|Screenshots everywhere: apps can no longer block screenshots, screen recording or Circle to Search (Android's own developer switch; lasts until a reboot, set again at boot; streaming apps' DRM video can still be black; protected screens also show in Recents; pick it by number)
wifilog|E|-|1|Stop the Wi-Fi debug logger: stops Qualcomm's cnss_diag, which writes the Wi-Fi firmware's debug logs to /data/vendor/log/wifi all day (about 13 GB a day measured on an S918W) for bug reports only; Wi-Fi doesn't use it. Deletes the logs it left (about 220 MB). Lasts until a reboot, stopped again at boot; unpicking starts it again (pick it by number)
uiprotect|E|-|1|Smoother UI when memory is full: keeps the status bar, home screen, keyboard, live wallpaper and system_server out of swap (cgroup memory.low on their memory groups), so the shade and app switching stop stuttering on swap-ins; background apps can still be swapped out or closed. The first apply restarts Android once; with the boot apply on, it's set up before Android starts. Lasts until a reboot (pick it by number)
aptxhd|A|-|1|aptX HD: the aptX HD codec Samsung disables, for compatible receivers (48 kHz / 24-bit; exact firmware and Bluetooth library hash required; select aptX HD in Developer options if needed; pick it by number)
photoopts|B|-|1|Motion Photo extras: automatic trimming and shutter-sound options for Motion Photo, colour enhance in document scan, and portrait distortion correction (the S24's switches; pick it by number)
aa60|C|-|0|Android Auto at 60 fps on Always On Display: with the phone on AOD, Samsung caps every display at 30 Hz, the car screen too; while Android Auto projects, a small helper holds a 60 Hz minimum (Samsung's RefreshRateMinLimitToken). Costs a little battery: while Android Auto is connected the AOD runs at 60 Hz instead of 30 Hz. On by default (the module picks it when installed, and starts it at every boot); an apply without it turns it off for good. Needs Android Auto; no restart
aaextras|E|-|1|Android Auto extras: keeps YouTube in Android Auto's app list (YouTube turns its car entry off at every start; a helper turns it back on without closing YouTube), and keeps Android Auto's voice, key and video logs in /data/adb/s23tweaks/aa-logs (about 16 MB at most). Replaces the separate aa_extras module. Needs Android Auto; no restart (pick it by number)
aanewui|C|-|1|Android Auto's new look: turns on the redesign Google is rolling out (expressive design, new launcher and dashboard) and lets video apps such as YouTube onto older head units, with eleven of Android Auto's flags in Play services; stays until you unpick it. Needs Android Auto and AirDrop's download (its sqlite3); experimental (pick it by number)
# <<< TWEAKS
EOF
avail=(); why=()

# ---- what can this phone take? ----
# The module's own tweaks.sh answers that with "probe": one line of JSON with each tweak's availability
# and the reason, the saved picks, autostart and the SIM. Its values never hold quotes or backslashes,
# so awk can take it apart. Without it (no module yet, or one from before probe) the checks below are
# made from here instead.
probe=""
if [ $use_module = 1 ]; then probe=$(sh_ "su -c 'sh $TW probe'" 2>/dev/null | grep '^{"version":.*"tweaks":\[' | tail -n 1) || true; fi
if [ -n "$probe" ]; then
  last=""; auto_now=off; sim=""
  for i in "${!ids[@]}"; do avail[$i]=0; why[$i]="not in the installed module yet (comes with the next release)"; done
  while IFS='|' read -r k v1 v2 v3; do
    case "$k" in
      picked) last=$v1 ;;
      autostart) if [ "$v1" = true ]; then auto_now=on; fi ;;
      sim) sim=$v1 ;;
      t) for i in "${!ids[@]}"; do if [ "${ids[$i]}" = "$v1" ]; then avail[$i]=$v2; why[$i]=$v3; fi; done ;;
    esac
  done < <(printf '%s\n' "$probe" | awk '
    function str(s, k,   i, r) {          # the text of "k":"..." in s
      i = index(s, "\"" k "\":\""); if (!i) return ""
      r = substr(s, i + length(k) + 4); sub(/".*/, "", r); return r
    }
    { print "picked|" str($0, "picked"); print "sim|" str($0, "sim")
      print "autostart|" (index($0, "\"autostart\":true") ? "true" : "false")
      n = split($0, o, /[{]"id":"/)
      for (i = 2; i <= n; i++) { id = o[i]; sub(/".*/, "", id)
        print "t|" id "|" (index(o[i], "\"available\":true") ? 1 : 0) "|" str(o[i], "why") } }')
else
  gms=$(sh_ 'dumpsys package com.google.android.gms | grep -m1 versionCode' | grep -oE 'versionCode=[0-9]+' | cut -d= -f2) || true
  can_airdrop=1; why_airdrop=""
  k_ok=0; for f in $AIRDROP_FW; do if [ "$kernel" = "$AIRDROP_KBASE$f" ]; then k_ok=1; fi; done
  # the custom-kernel opt-in (kernel_override in device/tweaks.sh)
  case "$kernel" in 5.15.*-android13-*) if [ "$(sh_ 'su -c "[ -f /data/adb/s23tweaks/allow-any-kernel ] && echo y"')" = y ] && [[ " $AIRDROP_FW " == *" $build "* ]]; then k_ok=1; fi ;; esac
  if [ $k_ok = 0 ] && [[ " $AIRDROP_FW " == *" $build "* ]]; then
    can_airdrop=0; why_airdrop="this kernel ($kernel) isn't Samsung's stock kernel for $build; for a custom kernel, see allow-any-kernel in the guide (untested)"
  elif [ $k_ok = 0 ]; then can_airdrop=0; why_airdrop="needs firmware ${AIRDROP_FW// /, } (this phone runs $build)"; fi
  [ "${gms:-0}" -ge 261125000 ] || { can_airdrop=0; why_airdrop="needs Google Play services 26.11 or newer"; }
  # callrec edits the phone's own carrier config (any sales code); india swaps in the INS files of One UI 9
  can_rec=1; why_rec=""
  can_csc=1; why_csc=""; oneui=$(sh_ getprop ro.build.version.oneui)
  [ "${oneui:0:1}" = 9 ] || { can_csc=0; why_csc="needs One UI 9 (the INS files come from One UI 9 firmware)"; }
  # INS that the india tweak itself reports (its marker file is there) doesn't count
  if [ "$csc" = INS ] && [ "$(sh_ "su -c '[ -e $PHONE_DIR/india_identity ] && echo y'")" != y ]; then can_csc=0; why_csc="this phone's sales code is INS already"; fi
  can_ct=1; why_ct=""; case "$build" in S918WVLU8GZIF|S918BXXUAGZIF|S918U1UEU8GZIF|S918U1UES8GZK4|S918BXXSAGZK4) ;; *) can_ct=0; why_ct="needs firmware S918WVLU8GZIF, S918BXXUAGZIF, S918U1UEU8GZIF, S918U1UES8GZK4 or S918BXXSAGZK4 (it patches that build's Settings app)" ;; esac   # SETTINGS_EAD in device/tweaks.sh
  # hideksu goes by the framework file, not the firmware: stock and patched services.jar md5s as in HIDEKSU_JARS (device/tweaks.sh),
  # and older patched ones (f4c59669: S918W before -2; f4918c74: S918U1 before -2; db2a7e5f: S918U1 -2), still bound while a phone updates
  HKS_MD5="30d17f5d60b0d42585b97a94412f6e12 fb5a27141c0ed605264460c5aba0cd53 d5c7137d150af41dc934594278ebb8a4 f4c5966939637df194bb465478234fc3 7dc62286f9f0675f84459943cdc397b6 8f6160871ad23edf01b823d939a61884 a5449f73103be635f03fb6fdaf9f7d98 c438dd27a76486855d01e74379e13b5d 163e0c3bcae291cd4ad08df1e5ec2fb5 f4918c7454965788ecc0c9003cbea941 db2a7e5f53df80f357ede496f7af95c3 80e4e864af2fb04dc0290a00d639821d 72c99ea2a9a640c9f8a31a710fd7a40a 5555d2bd3636300e066c91298d9b391d c88be23ed6cc382db0fb6e29727ae11b c1384c86ca46dd1e9d946b56f23e74b4 f8133741eddde37f1421ae5b65b31513 e8abde9aafab90d6bed1a81006922289 811b97e4b5deb371224c29a0d1a521ad 75c8485bd538c7a38887a89d5ba73d9d effdf7126b80fe9a563268972e759823 85308b827e10fa588d273db14f40a0d4 2507a9b64bb19d835336198b6a42d35d 76a2aac498d87278539f9b4eeb90bba0 20ca79369d3faddedab94f27f3d13ab3"
  jar_md5=$(sh_ md5sum /system/framework/services.jar 2>/dev/null | cut -d' ' -f1)
  can_ksu=0; why_ksu="this phone's services.jar isn't one a patch was made from (S918W S918WVLU8GZIF and S918WVLS8GZK4, S918B INS AGZIF and AGZK4, S918U1 GZIF and GZK4, S918U S918USQS8GZK4, S9180 S9180ZHS8GZK4, S918N S918NKSS8GZK3, SC-52D SC52DOMS1FZK7)"
  case " $HKS_MD5 " in *" ${jar_md5:-none} "*) can_ksu=1; why_ksu="" ;; esac
  # chargewatts patches SystemUI.apk: stock and patched md5s as in CW_ROWS (device/tweaks.sh)
  CW_MD5="adcea3e330bb75ab20c8a3602d5a3a65 030c2e854baf05a2ad929da5aed96418 d5ffd6967577b1ffc82f0b868fc9e0d7 9bc0cf1d101f349005cb972315db1267 862403fe30111e6378fa5fddfd4362c0 1b209734db41e94efb6e2b7d4f37d442 fbd2cd7e81ccce52bf1f4720f973ddb7 e11054e2fc01140485fd3eaeeb09a775 beb45e2b83ef4f62378348eb001f3567 278897720fab3434c5578b8d93c544cf 5c72e31d1075b721fa97acc35c629db1 9d3a90880399e5cba90b0d7bb29982ef ce8b3fe0d263283323b52578393efbb4 91aa54cbf49180ff57763abd70ea01ce 8bc81d9b913434066398ca7993ef5444 45c6131582e61a90d1896a9e6feac730 4b31dec8daa8819d8347ab3f9c79306d 4dde6aee86f7b10948017953c60fe97e 37a72a1da1ab3084bd33ef87c82081b0"   # stock + patched (current systemui 030c2e85/e11054e2, and older patched still bound during the update)
  sysui_md5=$(sh_ md5sum /system_ext/priv-app/SystemUI/SystemUI.apk 2>/dev/null | cut -d' ' -f1)
  can_cw=0; why_cw="this phone's SystemUI.apk (md5 ${sysui_md5:-unknown}) isn't one a patch was made from (so far S918WVLU8GZIF's and S918BXXUAGZIF's)"
  case " $CW_MD5 " in *" ${sysui_md5:-none} "*) can_cw=1; why_cw="" ;; esac
  # Language Core for callscreen: a 3.1 GB download, so the phone needs about 7 GB free while it installs
  can_lc=1; why_lc=""
  free_kb=$(sh_ "df -k /data | tail -n 1" | awk '{print $4}')
  lc_have=$(sh_ "dumpsys package com.samsung.android.offline.languagemodel 2>/dev/null | grep -m1 -oE 'versionCode=[4-9][0-9]{8}'")
  if [ -z "$lc_have" ] && [ "${free_kb:-0}" -lt 7340032 ]; then can_lc=0; why_lc="needs about 7 GB free on the phone for its 3.1 GB download"; fi
  # Now Brief news installs Samsung News, which Now Brief needs to show News
  can_nb=1; why_nb=""
  case "$(sh_ "pm path com.samsung.android.smartsuggestions")" in *package:*) ;; *) can_nb=0; why_nb="this phone has no Now Brief (com.samsung.android.smartsuggestions)" ;; esac
  for i in "${!ids[@]}"; do
    if [ "${gate[$i]}" = - ]; then avail[$i]=1; why[$i]=""; else c=can_${gate[$i]}; w=why_${gate[$i]}; avail[$i]=${!c}; why[$i]=${!w}; fi
  done
  sim=$(sh_ getprop gsm.sim.operator.numeric | cut -d, -f1)
  last=$(sh_ "su -c 'cat $PHONE_DIR/choices 2>/dev/null'")
  auto_now=off; case "$(sh_ "su -c 'sh $TW autostart 2>/dev/null'")" in "autostart on"*) auto_now=on ;; esac
fi
# an Indian SIM (MCC 404/405/406) makes the carrier picks take the India config instead of plain call recording
sim_india=0; carrier_skip=india
case "$sim" in 404*|405*|406*) sim_india=1; carrier_skip=callrec ;; esac

# This script (from main) can list tweaks newer than the tweaks.sh that will run (the module's, or $VERSION's):
# offer only the ones that tweaks.sh knows, or apply would stop at "unknown tweak". The same file names
# the tweaks that download something (PAYLOADS). awk reads it to its end: a reader that stops at the
# first match breaks the pipe, and with pipefail that ended the installer (curl exit 23).
tw_facts() {
  awk '/^TWEAK_IDS="/ && !k { k = 1; ids = $0; sub(/^TWEAK_IDS="/, "", ids); sub(/".*/, "", ids) }
       /^PAYLOADS="/ && !p { p = 1; sub(/^PAYLOADS="/, "") }
       p == 1 { if ($0 ~ /"/) p = 2; t = $1; sub(/[:"].*/, "", t); if (t != "" && !seen[t]++) dl = dl " " t }
       END { print "known=" ids; print "dl=" dl }'
}
if [ $use_module = 1 ]; then facts=$(sh_ "su -c 'cat $TW'" | tw_facts) || true; from="the installed module"
elif [ -n "${S23T_SRC:-}" ]; then facts=$(tw_facts < "$S23T_SRC/device/tweaks.sh") || true; from="$S23T_SRC"
else facts=$(curl -fsL "https://raw.githubusercontent.com/$REPO/$VERSION/device/tweaks.sh" 2>/dev/null | tw_facts) || true; from=$VERSION; fi
known=""; dl_ids=""
while IFS='=' read -r k v; do case "$k" in known) known=$v ;; dl) dl_ids=$v ;; esac; done <<< "$facts"
if [ -n "$known" ]; then
  for i in "${!ids[@]}"; do
    case " $known " in *" ${ids[$i]} "*) ;; *) avail[$i]=0; why[$i]="not in $from yet (comes with the next release)" ;; esac
  done
fi
# cam24fps and slowmo4k120 are part of profps now; map a saved list from an older version
if [ -n "$last" ]; then
  l2=""; read -r -a words <<< "$last" || true; for x in ${words[@]+"${words[@]}"}; do
    case "$x" in *[!a-z0-9]*) continue ;; cam24fps|slowmo4k120) x=profps ;; esac
    case " $l2 " in *" $x "*) ;; *) l2="$l2${l2:+ }$x" ;; esac
  done
  last=$l2
fi

# ---- which tweaks ----
add() { case " $sel " in *" $1 "*) ;; *) sel="$sel $1" ;; esac; }
# what "all" and a category letter take: the available ones, minus the opt-ins and the carrier pick that isn't for this SIM
in_bulk() { [ "${avail[$1]}" = 1 ] && [ "${optin[$1]}" = 0 ] && [ "${ids[$1]}" != "$carrier_skip" ]; }
# choose ANSWER: the tweaks an answer names, in $sel. An answer is category letters, menu numbers and
# tweak names; nothing, or "all", is every available tweak. False with the reason in $bad when a part
# of it isn't an option here (nothing is picked then, so the question can be asked again).
choose() {
  local n u i hit s2 x words
  sel=""; bad=""
  read -r -a words <<< "$1" || true     # split into words; a "*" stays a "*"
  [ ${#words[@]} -gt 0 ] || words=(all)
  for n in "${words[@]}"; do
    u=$(printf '%s' "$n" | tr '[:lower:]' '[:upper:]')
    if [ "$u" = ALL ]; then
      for i in "${!ids[@]}"; do if in_bulk "$i"; then add "${ids[$i]}"; fi; done; continue
    fi
    case " ${cats[*]} " in *" $u "*)
      for i in "${!ids[@]}"; do if [ "${cat[$i]}" = "$u" ] && in_bulk "$i"; then add "${ids[$i]}"; fi; done; continue ;;
    esac
    hit=""
    if [[ "$n" =~ ^[1-9][0-9]{0,2}$ ]]; then if [ "$n" -le ${#ids[@]} ]; then hit=$((n-1)); fi
    else for i in "${!ids[@]}"; do if [ "${ids[$i]}" = "$n" ]; then hit=$i; fi; done; fi
    [ -n "$hit" ] || { bad="not an option: $n"; return 1; }
    [ "${avail[$hit]}" = 1 ] || { bad="${ids[$hit]} is unavailable on this phone: ${why[$hit]}"; return 1; }
    add "${ids[$hit]}"
  done
  [ -n "$sel" ] || { bad="none of that is available on this phone"; return 1; }
  case " $sel " in *" india "*) s2=""; for x in $sel; do if [ "$x" != callrec ]; then s2="$s2 $x"; fi; done; sel=$s2 ;; esac   # india carries call recording
  case " $sel " in *" wifi7 "*) case " $sel " in *" airdrop "*) ;; *) info "wifi7 runs on the AirDrop Wi-Fi driver, so airdrop is added too."; sel="airdrop $sel" ;; esac ;; esac
  sel=$(echo $sel)
}
picked=""
if [[ "${S23T_PICKS:-}" =~ [^[:space:]] ]]; then      # a blank value isn't "all": that has to be said
  choose "$S23T_PICKS" || die "S23T_PICKS: $bad"
  picked=$sel
elif [ -n "$last" ]; then
  if yesno "Apply your last picks again ($last)?" y; then picked=$last; fi
fi
if [ -z "$picked" ]; then
  say "Which tweaks do you want?"
  for c in "${!cats[@]}"; do
    say "  ${cats[$c]}) ${catname[$c]}"
    for i in "${!ids[@]}"; do
      [ "${cat[$i]}" = "${cats[$c]}" ] || continue
      if [ "${avail[$i]}" = 1 ]; then info "  $((i+1))) ${desc[$i]}"; else info "  $((i+1))) (unavailable: ${why[$i]}) ${desc[$i]}"; fi
    done
  done
  info "Pick whole categories by letter and single tweaks by number, e.g. \"A B 16\"."
  ii=0; for i in "${!ids[@]}"; do if [ "${ids[$i]}" = india ]; then ii=$((i+1)); fi; done
  if [ $sim_india = 1 ]; then info "Indian SIM: category F takes India ($ii), which includes call recording."
  else info "Category F takes call recording; $ii (India config, for Indian SIMs) includes it too."; fi
  # a slip of the finger asks again instead of ending the installer
  while :; do
    ask "Letters/numbers separated by spaces, Enter for all available: "
    if choose "$ans"; then break; fi
    info "$bad. Pick again."
  done
  picked=$sel
fi
[ -n "$picked" ] || die "nothing picked"
# The separate aa_extras module ("Android Auto extras") is the aaextras tweak now: it's marked for removal (it goes at
# the next reboot) and aaextras is picked in its place. Until then it keeps running and aaextras waits for it.
aeo=/data/adb/modules/aa_extras
if [ "$(sh_ "su -c '[ -d $aeo ] && [ ! -e $aeo/remove ] && touch $aeo/remove && echo retired'")" = retired ]; then
  info "The aa_extras module is part of S23 Ultra Tweaks now (aaextras): it's removed at the next reboot."
  for i in "${!ids[@]}"; do if [ "${ids[$i]}" = aaextras ] && [ "${avail[$i]}" = 1 ]; then case " $picked " in *" aaextras "*) ;; *) picked="$picked aaextras" ;; esac; fi; done
fi
# aa60 is on by default; an apply that leaves it out turns it off until it's picked again
for i in "${!ids[@]}"; do
  if [ "${ids[$i]}" = aa60 ] && [ "${avail[$i]}" = 1 ]; then case " $picked " in *" aa60 "*) ;; *) info "Android Auto at 60 fps (aa60, $((i+1))) is on by default and isn't picked: this apply turns it off for good. Pick it too to keep it." ;; esac; fi
done
# the tweaks that download their files, as PAYLOADS of the tweaks.sh that will run lists them (if that
# couldn't be read, count on a download)
needs_dl=0; [ -n "$dl_ids" ] || needs_dl=1
for x in $picked; do case " $dl_ids " in *" $x "*) needs_dl=1 ;; esac; done
say "Applying: $picked"
case " $picked " in *" airdrop "*) info "Wi-Fi (and the hotspot) drop for ~30 s while the driver is swapped." ;; esac
case " $picked " in *" callscreen "*) info "Call screening installs Samsung Language Core as an app update; unlike the rest, a reboot doesn't remove it." ;; esac
case " $picked " in *" nowbriefnews "*) info "Now Brief news installs Samsung News from the Galaxy Store (needs internet); a reboot doesn't remove it, unpicking does." ;; esac
if [ $needs_dl = 1 ]; then info "The phone downloads the files of the tweaks that need them from GitHub first (needs internet; Wi-Fi recommended)."; fi
info "The screen goes black for ~20 s while Android restarts its framework. Don't unplug the phone."
yesno "Continue?" y || exit 0
# Autostart: Enter keeps what the phone has now. A phone without saved picks hasn't been asked yet: on.
if [ -n "${S23T_AUTO:-}" ]; then auto=$S23T_AUTO
else
  q="Re-apply these automatically at every boot, with no computer?"; d=y
  if [ -n "$last" ]; then if [ $auto_now = on ]; then q="$q (it is on now)"; else q="$q (it is off now)"; d=n; fi; fi
  if yesno "$q" $d; then auto=on; else auto=off; fi
fi

# ---- follow an apply ----
# peek: one look at the phone. $out is the apply log so far and $busy is 1 while an apply runs (its pid
# in the lock is alive, as lock_alive in device/tweaks.sh tests it). False when the phone didn't answer.
peek() {
  out=$(sh_ "su -c 'cat $PHONE_DIR/tweaks.log 2>/dev/null; echo; if kill -0 \$(cat $APPLY_LOCK/pid 2>/dev/null) 2>/dev/null; then echo S23T_BUSY; else echo S23T_IDLE; fi'" 2>/dev/null)
  case "$out" in *S23T_BUSY) busy=1 ;; *S23T_IDLE) busy=0 ;; *) return 1 ;; esac
  out=${out%S23T_*}
}
# follow SECONDS [other]: print the apply log as it grows, until the apply's own last line. That is
# "<uptime> DONE" or "<uptime> FAILED: ...", the last such line anywhere in the log (helpers may add
# lines after it); pm's "Failure [INSTALL_FAILED_...]" inside a tweak's line is not it.
# With "other" it is an apply somebody else started: the log may still be the one before it, so its
# end counts only once that apply is gone. Sets $result: done, failed, stopped (the apply went away
# without either line) or timeout.
follow() {
  local end=$((SECONDS + $1)) other=${2:-} shown=0 seen_busy=0 gone=0 lines n fin
  [ -z "$other" ] || seen_busy=1
  result=timeout
  while [ $SECONDS -lt $end ]; do
    sleep 3
    peek || continue
    lines=$(printf '%s\n' "$out" | grep . || true)
    n=$(printf '%s\n' "$lines" | grep -c . || true)
    if [ "$n" -lt "$shown" ]; then shown=0; fi          # a new apply started the log again
    if [ "$n" -gt "$shown" ]; then printf '%s\n' "$lines" | tail -n +$((shown+1)) | sed 's/^[0-9.]* /  /'; shown=$n; fi
    if [ $busy = 1 ]; then seen_busy=1; gone=0; [ -z "$other" ] || continue; else gone=$((gone+1)); fi
    fin=$(printf '%s\n' "$lines" | grep -E '^[0-9.]+ (DONE$|FAILED:)' | tail -n 1 || true)
    case "$fin" in *" DONE") result=done; return 0 ;; *" FAILED:"*) result=failed; return 0 ;; esac
    # no end line and the apply has been gone for four looks. Only trusted once it was seen running.
    if [ $seen_busy = 1 ] && [ $gone -ge 4 ]; then result=stopped; return 0; fi
  done
  return 0
}
# An apply that is already running (the one at boot, or one started on the module page) is followed to
# its end before anything is copied over its code or started. $theirs is how it ended. That can stand
# for this run's own apply only if the same code made it: $same_code is 0 once this run has changed
# the files on the phone.
theirs=""; same_code=1
follow_theirs() {
  info "The phone is applying tweaks already (started at boot or from the module page). Its progress first:"
  follow 4020 other
  [ $result != timeout ] || die "timed out waiting for it; check $PHONE_DIR/tweaks.log on the phone"
  theirs=$result
}
same_picks() { [ "$(printf '%s\n' $1 | sort -u | tr '\n' ' ')" = "$(printf '%s\n' $2 | sort -u | tr '\n' ' ')" ]; }
# start_apply: true once tweaks.sh has started the apply in the background; 3 when another apply holds
# the lock (tweaks.sh's own exit code, printed on the phone because an old adb doesn't pass it on)
start_apply() {
  local o
  o=$(sh_ "su -c 'sh $TW start \"$picked\" full; echo S23T_RC=\$?.'" 2>&1)   # full: every check (tweaks.sh quick_plan)
  case "$o" in *S23T_RC=0.*) return 0 ;; *S23T_RC=3.*) return 3 ;; esac
  die "the phone didn't start the apply: $(printf '%s' "$o" | sed 's/S23T_RC=[0-9]*\.//' | tr '\n' ' ')"
}

# ---- download ----
if [ $use_module = 0 ]; then
W=$(mktemp -d)
say "Downloading $VERSION..."
mkdir "$W/src"
if [ -n "${S23T_SRC:-}" ]; then cp -R "$S23T_SRC/device" "$W/src/"     # development: local checkout
else
  curl -fsSL "https://github.com/$REPO/archive/refs/tags/$VERSION.tar.gz" -o "$W/src.tar.gz" || die "couldn't download $VERSION from GitHub (the reason is in the line above)"
  tar -xzf "$W/src.tar.gz" -C "$W/src" --strip-components=1 || die "the download of $VERSION can't be unpacked; run this again"
fi

# ---- push and run ----
if peek && [ $busy = 1 ]; then follow_theirs; fi
say "Copying to the phone..."
a shell "su -c 'mkdir -p $PHONE_DIR'"
a push "$W/src/device/." /data/local/tmp/s23tweaks_new >/dev/null
# Does the copy change any file? Only the phone's own "same" says it doesn't; no answer counts as changed.
[ "$(sh_ "su -c 'cd /data/local/tmp/s23tweaks_new && [ -f tweaks.sh ] && for f in \$(find . -type f); do cmp -s \$f $PHONE_DIR/\$f || exit 1; done && echo same'" 2>/dev/null)" = same ] || same_code=0
# cp -F takes each old file away before writing the new one, so a program that is still running from
# the old one (hideksu's files/hidemnt) keeps its file instead of making the copy fail as "text file
# busy". A cp without -F copies as before.
a shell "su -c '{ cp -rF /data/local/tmp/s23tweaks_new/. $PHONE_DIR/ 2>/dev/null || cp -r /data/local/tmp/s23tweaks_new/. $PHONE_DIR/; } && rm -rf /data/local/tmp/s23tweaks_new && chmod 755 $PHONE_DIR/tweaks.sh'"
fi
# Tweaks with files (AirDrop, the S24 apps, Language Core): the phone downloads them from GitHub while
# applying. Development: S23T_PAYLOADS=<folder of release files> pushes local copies instead.
if [ -n "${S23T_PAYLOADS:-}" ]; then
  a shell "su -c 'mkdir -p $PHONE_DIR/dl'"
  for f in "$S23T_PAYLOADS"/*.tar*; do
    b=$(basename "$f"); case " $picked " in *" ${b%%-*} "*) ;; *) continue ;; esac
    a push "$f" /data/local/tmp/ >/dev/null && a shell "su -c 'mv /data/local/tmp/$(basename "$f") $PHONE_DIR/dl/'"
  done
fi

say "Applying (2-3 minutes)..."
wait_s=420; [ $needs_dl = 0 ] || wait_s=$((wait_s + 900))   # downloads
case " $picked " in *" callscreen "*) wait_s=$((wait_s + 2700)) ;; esac   # 3.1 GB download + install
tries=0
while :; do
  # the apply that was running had these very picks and ran this very code: its result is ours, nothing
  # is applied twice
  if [ "$theirs" = done ] || [ "$theirs" = failed ]; then
    if same_picks "$(sh_ "su -c 'cat $PHONE_DIR/choices 2>/dev/null'")" "$picked"; then
      if [ $same_code = 1 ]; then info "That apply had the same picks, so they aren't applied a second time."; result=$theirs; break; fi
      info "The tweak files on the phone were just updated, so the picks are applied again with the new ones."
    fi
  fi
  rc=0; start_apply || rc=$?
  if [ $rc = 0 ]; then follow $wait_s; break; fi
  tries=$((tries+1)); [ $tries -le 3 ] || die "another apply keeps running on the phone; run this again in a few minutes"
  follow_theirs
done
case $result in
  done) ;;
  failed) die "see the line above. Rebooting the phone undoes everything." ;;
  stopped) die "the apply ended without finishing (no DONE line); check $PHONE_DIR/tweaks.log on the phone. Rebooting the phone undoes everything." ;;
  *) die "timed out; check $PHONE_DIR/tweaks.log on the phone" ;;
esac

say "Done."
a shell "su -c 'sh $TW autostart $auto'" | tr -d '\r' | sed 's/^/  /'
case " $picked " in *" airdrop "*)
  info "AirDrop: on the Apple device set AirDrop to 'Everyone for 10 minutes'. On the S23 share something with"
  info "Quick Share and pick 'Share with Apple devices'." ;; esac
case " $picked " in *" battery "*) info "Battery: Settings > Battery > Battery information." ;; esac
case " $picked " in *" wifi7 "*) info "Wi-Fi 7: multi-link works with Wi-Fi 7 routers that have MLO on. Settings > Wi-Fi > (network) shows Wi-Fi 7." ;; esac
case " $picked " in *" hdr2023 "*) info "2023 ArcSoft HDR: bracketed HDR is tested, hybrid HDR (ordinary daylight) isn't. Turn it off if photos look wrong." ;; esac
case " $picked " in *" camerahdr "*) info "Camera HDR: untested. Shoot a bright backlit scene and compare; turn it off if photos look worse." ;; esac
case " $picked " in *" audioeraser "*) info "Audio Eraser: Gallery > a video > Edit > speaker icon > Audio eraser." ;; esac
case " $picked " in *" colortone "*) info "Adaptive color tone: Settings > Display > Adaptive color tone." ;; esac
case " $picked " in *" galaxyai "*) info "Now Brief: turn on Settings > Galaxy AI > Personal data intelligence. Creative Studio is in the app drawer." ;; esac
case " $picked " in *" camextras "*) info "Camera extras: Camera > More > Director's view; Video > Super steady > Horizontal lock." ;; esac
case " $picked " in *" wideflash "*) info "Flash on ultrawide: Camera > Photo flash and Video torch on the 0.6x lens; Camera Assistant shows the wide-flash option." ;; esac
case " $picked " in *" prowbtint "*) info "White-balance tint: Camera > Pro or Pro video > white balance > Tint slider." ;; esac
case " $picked " in *" zoomrocker "*) info "Zoom rocker: the smooth zoom slider in Camera > Video." ;; esac
case " $picked " in *" camlab "*) info "Camera lab: Hyperlapse > quick controls: Super steady and Night hyperlapse; Camera Assistant > DOF adapter correction." ;; esac
case " $picked " in *" photoopts "*) info "Motion Photo extras: Camera > Photo > Motion Photo options (auto trim, shutter-sound timing/type); document scan gains colour enhance; Portrait gains distortion correction." ;; esac
case " $picked " in *" usbncm "*) info "USB tethering for Macs: plug the phone into the Mac, then Settings > Connections > Mobile Hotspot and Tethering > USB tethering. The Mac shows a new Ethernet-type interface (System Settings > Network). Samsung's switch then greys out and mentions MirrorLink: tethering is on. Unplug the cable to stop." ;; esac
case " $picked " in *" videosoftening "*) info "Video softening: Camera > Settings > Camera Assistant > Video softening (Off / Medium / High)." ;; esac
case " $picked " in *" afcontrol "*) info "Autofocus controls: Camera > Settings > Camera Assistant > AF speed and AF sensitivity." ;; esac
case " $picked " in *" aelimit "*) info "Auto exposure limit: Camera > Settings > Camera Assistant > Auto exposure limit." ;; esac
case " $picked " in *" slowmoaf "*) info "Focus in Slow motion: Camera > Slow motion > tap the viewfinder while recording." ;; esac
case " $picked " in *" extstorage "*) info "USB-C storage: plug an exFAT USB-C SSD/drive; Camera > Settings > Storage > USB storage, then record in any mode." ;; esac
case " $picked " in *" anamorphic "*) info "Anamorphic desqueeze: Camera > Settings > Camera Assistant > anamorphic lens desqueeze (1.33x / 1.55x / 2.0x)." ;; esac
case " $picked " in *" profps "*) info "Frame-rate unlocks: 24 fps in Video (FHD / UHD / 8K, rear and front); Pro video 4K 25/48/50/100/120 (120 on Wide and Ultrawide), FHD 25/48/50/100, 8K 25, 21:9 Cinema 25/48/50/100/120; Slow motion 4K120 and FHD120 (Log works with Log video on). 24 fps and the 10x need the patched Camera APK (the 10x works on S918BXXUAGZIF today); with a Galaxy Store Camera update or an unknown APK those two are skipped and the XML rates still apply." ;; esac
case " $picked " in *" uhd60lenses "*) info "4K60 on all lenses: Camera > Video > UHD 60 fps (0.6x/1x/3x/10x lens buttons stay available). Experimental: no stabilization at 3x/10x and the preview can freeze while zooming." ;; esac
case " $picked " in *" settingssearch "*) info "Settings search: open Settings and tap the search bar." ;; esac
case " $picked " in *" nowbriefnews "*) info "Now Brief news: open Now Brief; the News card shows after it refreshes. For Audio Brief, turn on Now Brief settings > Show Audio Brief button." ;; esac
case " $picked " in *" callscreen "*) info "Call screening: Phone > Settings > Call screening. Screening, greeting, voice messages and the AI summary work (with Language Core 4.0.01.24); AI replies are untested." ;; esac
case " $picked " in *" autoframe "*) info "4K auto framing was reported to make the camera fail (S918B); turn it off if the camera fails to open." ;; esac
case " $picked " in *" weather "*) info "Weather effect: Wallpaper and style > Lock screen > Weather > Done. It animates only for rain, snow, fog or daytime sun." ;; esac
case " $picked " in *" bargein "*) info "Bixby barge-in is untested; turn it off if anything misbehaves." ;; esac
case " $picked " in *" applehotspot "*) info "Hotspot as an iPhone Personal Hotspot: turn Mobile Hotspot off and on once, then join it from the Mac. macOS treats it as an iPhone hotspot (expensive, Low Data Mode). Turning the hotspot off and on drops its clients." ;; esac
case " $picked " in *" aptxhd "*) info "aptX HD: connect an aptX HD device, then Developer options > Bluetooth audio codec > aptX HD. Separate app sound (MultiSound) must be off for hardware offload." ;; esac
case " $picked " in *" hotspot6g "*) info "6 GHz hotspot: Settings > Connections > Mobile Hotspot > Band > 6 GHz (security must be WPA3)." ;; esac
case " $picked " in *" dual5g "*) info "Dual SIM 5G: the modem restarts once (~15 s without signal). Original modem file: Download/s23tweaks-modem-backup. Undo: un-pick it and apply." ;; esac
case " $picked " in *" india "*) info "India config: the phone reports itself as the Indian model so Samsung Wallet India (UPI) and the 6 GHz hotspot work. If Samsung Wallet still says 'not supported', clear its storage (Settings > Apps > Samsung Wallet > Storage > Clear data) and reopen it." ;; esac
if [ "$auto" = on ]; then
  info "At each boot DFRoot roots the phone by itself and the tweaks re-apply about a minute later (the screen"
  info "goes black for ~20 s once). A notification says when they're on. To stop: run this again and answer n."
else
  info "All of this lasts until the next reboot. Run this again after a reboot (it offers your last picks)."
fi
}
main "$@"
