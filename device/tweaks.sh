# s23-ultra-tweaks, phone side. Two ways it gets onto the phone:
#  - the KernelSU module: code in /data/adb/modules/s23_ultra_tweaks (this folder has module.prop)
#  - install.sh (adb): code in /data/adb/s23tweaks
# State (picks, logs, backups) always lives in /data/adb/s23tweaks, so module updates keep it.
# Everything runs as root. "start" runs "apply" detached in init's mount namespace, because the
# framework restart kills the caller (adb shell, KernelSU's WebUI):
#   su -c "sh <this folder>/tweaks.sh start 'airdrop battery'"
# Commands:
#   start "<tweaks>" [full]  apply the listed tweaks in the background; follow tweaks.log in the state folder
#   apply "<tweaks>" [full]  the same in the foreground (what start runs). With no tweaks (or "") both save an empty
#                     list and apply that: what an apply can undo is undone, what's mounted stays until a reboot.
#                     A few slow checks are skipped for tweaks unchanged since the last apply in this boot (see
#                     quick_plan); "full" makes them all, as the apply at boot and the same picks again do
#   probe             one line of JSON: phone, which tweaks it can take and why not, what's active, and
#                     which helper daemons should be running and aren't ("dead")
#   status            print what is active
#   report            write a bug report (phone, tweaks, logs, crash summaries; no personal data) to Download
#                     and print its path (nothing, and exit 1, when it couldn't be written)
#   airdrop-test [S]  record S seconds (default 90) of AirDrop logs while the user tries a share, say which
#                     stage it reached, and save the log (personal data masked) to Download
#   unflag            remove the Play services flag overrides that the airdrop tweak adds (and wearretry's, aanewui's)
#   autostart on|off  re-apply the saved tweaks at every boot. DFRoot roots the phone by itself at
#                     boot, then KernelSU runs the module's service.sh (module) or a script in
#                     /data/adb/service.d (install.sh). Both call "boot".
#   boot              (internal) the automatic apply at boot
#   applying          (internal) prints 1 while an apply is running, else 0
#   appupdates        whether Quick Share has a Galaxy Store update (and the Play services version)
#   storepage qs|gms  open Quick Share in the Galaxy Store or Play services in the Play Store
#   wifi7page         open Samsung's hidden "Wi-Fi 7 mode" settings page (Wi-Fi Labs)
#   loop | guard      (internal) keep mosey_server running / reboot cleanly on a Wi-Fi firmware crash
#   moseyheal         (internal) restart Mosey when its AirDrop network outlives mosey0
#   recorder          (internal) keep the recent Android and kernel log for the next report
#   hotspotie         (internal) add Apple's Personal Hotspot element to the hotspot's beacons (applehotspot)
#   uiwatch           (internal) keep memory.low set on the UI apps' memory groups (uiprotect)
#   aawatch           (internal) run the 60 Hz helper while Android Auto is connected (aa60)
#   aaxwatch          (internal) keep YouTube's Android Auto entry on and capture Android Auto's logs (aaextras)
# Tweaks: airdrop battery features callrec india hotspot6g wifi7 display logvideo vulkan
#         camerahdr hdr2023 audioeraser colortone galaxyai highlights camextras autoframe settingssearch bargein
#         callscreen tenbit hideksu weather wideflash
#         prowbtint zoomrocker videosoftening afcontrol aelimit slowmoaf extstorage
#         anamorphic profps uhd60lenses dual5g nronly natroam rambler wearretry chargewatts wifi7icon nowbriefnews camlab usbncm applehotspot lmkfix netspeed nosecure wifilog uiprotect aptxhd aa60 aaextras aanewui  (see docs/GUIDE.md; the categories they're grouped in are in install.sh and the WebUI)
#
# Nothing here writes to a partition. Every change is a module load, an overlay, a bind mount or a
# runtime setting, so a reboot always returns the phone to stock. The files themselves stay on storage
# (/data/adb/s23tweaks), not in RAM: the kernel won't build an overlay from /data, so each overlay holds
# only empty placeholders in tmpfs and the real file is bind-mounted over its placeholder (pbind). The one exception is
# the airdrop tweak's Play services flag overrides, stored in Play services' own database
# (harmless without the rest; "unflag" removes them; wearretry's and aanewui's are there too), camextras' camera app setting, callscreen,
# which installs Samsung Language Core as an ordinary app (undo: pm uninstall <package>), and weather,
# which installs a 12 KB AI Core stub app and turns Samsung's live wallpaper app back on if it was off,
# natroam, which writes a carrier config override file in the Phone app's storage (removed on undo),
# rambler, which writes Gboard's local flag override file (the original is put back on undo), usbncm, which sets
# Android's global setting tether_force_usb_functions (deleted on undo), and netspeed, which sets Settings.System
# network_speed (put back as it was on undo).
# dual5g is the one change inside the modem: it edits one policy file in the modem's own storage (EFS),
# which stays across reboots and module removal until it's put back. The original is backed up before
# the first write (state folder and Download/s23tweaks-modem-backup); un-picking dual5g, removing the
# module, or "dual5g-restore" puts it back.
# Never touched: the sales code (mps_code.dat, sales_code.dat, omc.info, persist.sys.matched_code).
# Changing those can factory-reset the phone.

# KernelSU runs boot scripts in BusyBox standalone mode; make sure every tool here is Android's own
unset ASH_STANDALONE; export PATH=/system/bin:/system/xbin:/vendor/bin:$PATH
D=$(cd "$(dirname "$0")" && pwd)            # code: this script and files/
V=${S23T_STATE:-/data/adb/s23tweaks}         # state: choices, logs, backups, autostart flag
mkdir -p $V; L=$V/tweaks.log; R=$V/run
[ -f $D/module.prop ] && MODULE=1 || MODULE=0
APPLY_LOCK=/dev/s23tweaks_apply.lock         # /dev is tmpfs: locks never survive a reboot
# The apply lock is a directory holding the owner's pid. A lock whose owner is gone (killed apply)
# counts as free, so a crash can't block every later apply until the next reboot.
lock_alive() { lp=$(cat $APPLY_LOCK/pid 2>/dev/null); [ -n "$lp" ] && kill -0 "$lp" 2>/dev/null; }
# "applying": 1 while an apply holds the lock, else 0, and nothing more. The module page asks this every second
# or two while it follows an apply (it used to run a whole probe for the one answer), so it's answered here,
# before the rest of the script is read.
[ "$1" = applying ] && { if lock_alive; then echo 1; else echo 0; fi; exit 0; }
STAYS_TILL_REBOOT="airdrop wifi7 battery india callrec vulkan audioeraser hdr2023 colortone highlights tenbit galaxyai settingssearch hideksu profps"
TWEAK_IDS="airdrop battery features wearretry callrec india hotspot6g wifi7 display logvideo vulkan camerahdr hdr2023 audioeraser colortone galaxyai highlights camextras autoframe settingssearch bargein callscreen tenbit hideksu weather wideflash prowbtint zoomrocker videosoftening afcontrol aelimit slowmoaf extstorage anamorphic profps uhd60lenses dual5g nronly natroam rambler chargewatts wifi7icon nowbriefnews camlab usbncm applehotspot lmkfix netspeed nosecure wifilog uiprotect aptxhd photoopts aa60 aaextras aanewui"
GMS_MIN=261125000                            # Play services 26.11, the first with Mosey support
QS_PKG=com.samsung.android.app.sharelive      # Quick Share: AirDrop is its "Share with Apple devices"
# Firmware the AirDrop/Wi-Fi 7 kernel modules are checked against (one line each, read by customize.sh).
# All run GKI kernel 34343818. The GZIF builds' whole Wi-Fi stack (cnss2, mhi, cfg80211, mac80211, ipa) has the
# same code and symbol CRCs as S918WVLU8GZIF, which the modules are built on. S918BXXSAGZK4 (#123): 0 CRC
# mismatches (tools/kocompat.py on two phones' modules) and AirDrop tested on an S918B; modcmp not run yet.
# S918NKSS8GZK3 (#124): 0 CRC mismatches (kocompat on the phone's modules), amss20.bin same as AGZK4's; untested.
# SC52DOMS1FZK7 (Docomo SC-52D, #127): 0 CRC mismatches (kocompat on the reporter's modules), same amss20.bin as AGZK4.
# S9180ZHS8GZK4 (#142): 0 CRC mismatches (kocompat on the reporter's modules), same amss20.bin as AGZK4; untested.
# S918U1UES8GZK4 (#151): 0 CRC mismatches (kocompat on the phone's modules), same amss20.bin as AGZK4; AirDrop
# tested on an SM-S918U1 (received from an iPhone, Wi-Fi stayed on 5 GHz).
AIRDROP_KBASE=5.15.197-android13-8-34343818-ab
AIRDROP_FW="S918WVLU8GZIF S918BXXUAGZIF S918U1UEU8GZIF S918USQU8GZIF S918NKSU8GZIF S9180ZHU8GZIF S918BXXSAGZK4 S918NKSS8GZK3 SC52DOMS1FZK7 S9180ZHS8GZK4 S918U1UES8GZK4 S918USQS8GZK4"
# KREL: the kernel release, read once (a probe asked uname up to a dozen times). Cleared first: a variable of that
# name in the caller's environment must not stand in for it.
KREL=""; PDA=""   # PDA: the firmware name (ro.build.PDA), set by phone_facts
kernel_stock() { : "${KREL:=$(uname -r)}"; for f in $AIRDROP_FW; do [ "$KREL" = "$AIRDROP_KBASE$f" ] && return 0; done; return 1; }
# Opt-in for custom kernels (issue #10): with the file $V/allow-any-kernel, a 5.15 android13 kernel on one
# of the supported firmwares is let through. The kernel itself still refuses the modules if any symbol CRC
# differs (CONFIG_MODVERSIONS), and airdrop_kernel then puts the stock Wi-Fi driver back.
kernel_override() {
  [ -f $V/allow-any-kernel ] || return 1
  : "${KREL:=$(uname -r)}"; case "$KREL" in 5.15.*-android13-*) ;; *) return 1 ;; esac
  case " $AIRDROP_FW " in *" ${PDA:-$(getprop ro.build.PDA)} "*) return 0 ;; esac; return 1
}
kernel_supported() { kernel_stock || kernel_override; }
# A custom kernel that ships its own Wi-Fi stack (cfg80211.ko built for that kernel, not the stock GKI one)
# lays out cfg80211's structures differently. The S24 driver's modules still load, but wiphy_new/
# wiphy_register reject it (WARNs at core.c:431/772, err -5) and the phone froze during the driver swap
# (issue #21). The stock module's vermagic names the GKI build the airdrop modules are made for.
CFG80211_KO=/vendor_dlkm/lib/modules/cfg80211.ko
cfg80211_vermagic() { grep -a -o -m1 'vermagic=[^ ]*' $CFG80211_KO 2>/dev/null | head -n 1 | cut -d= -f2; }
cfg80211_stock() { case "$(cfg80211_vermagic)" in "$AIRDROP_KBASE"*) return 0 ;; esac; return 1; }
STOCK_KO=/vendor_dlkm/lib/modules/qca_cld3_kiwi_v2.ko
FF=/system/etc/floating_feature.xml
CF=/system/cameradata/camera-feature.xml
# Files made on the phone (edited configs) that binds point at, on storage: one folder per boot, since a
# boot's mounts keep using its files. ly_init deletes the earlier boots' folders the first time in a boot.
LY=$V/layers/$(cat /proc/sys/kernel/random/boot_id)
ly_init() { [ -d $LY ] || { rm -rf $V/layers; mkdir -p $LY; }; }
PL=$V/payload; T24=/dev/s23tweaks_layers    # per-tweak downloads (unpacked in payload/<tweak>/); tmpfs for the layers' placeholders
# pbind <file on storage> <target> <SELinux type> [exec]: bind a downloaded file over a path (over its
# placeholder, for a file an overlay adds). A bind keeps /data's nosuid, which would stop a program
# from entering its own SELinux domain, so for programs BusyBox clears it (toybox mount can't).
pbind() {
  if [ -n "$4" ]; then chmod 755 "$1"; else chmod 644 "$1"; fi; chcon u:object_r:$3:s0 "$1"
  mount -o bind,ro "$1" "$2" || fail "bind $2"
  [ -n "$4" ] || return 0
  for bb in /data/adb/ksu/bin/busybox /data/adb/magisk/busybox; do [ -x $bb ] && { $bb mount -o remount,bind,ro,suid "$2"; break; }; done
  grep " $2 " /proc/mounts | grep -q nosuid && { umount "$2"; fail "couldn't clear nosuid on $2"; }
  return 0
}
AIR=$PL/airdrop                              # the airdrop/wifi7 download: kernel modules, firmware, Mosey, tools
# The module zip holds only scripts. Every tweak that needs files downloads them from the GitHub release
# $PAYLOAD_URL when it's picked: tweak, file, SHA-256. A tweak with several lines is one tar split into
# parts (GitHub caps a file at 2 GB), joined on the phone. A copy in $V/dl/ (the installer can push one)
# is used first. "tweak:md5" lines are per stock file: only the one whose md5 matches this phone's is
# fetched (hideksu: one patched services.jar per stock services.jar, see hks_row).
PAYLOAD_URL=https://github.com/dtechterminal/s23-ultra-tweaks/releases/download/payloads-S918WVLU8GZIF
PAYLOADS="airdrop airdrop-S918WVLU8GZIF-2.tar.gz deed1ee54334dbbf6086d2aa0d194183006826913a662900377f3760d7966e1c
logvideo logvideo-luts.tar.gz ed688855d75d9ff964a2f9f904cb7189b6adb897940fb61fe3a4c8049c73ecbe
hideksu:30d17f5d60b0d42585b97a94412f6e12 hideksu-S918WVLU8GZIF-3.tar.gz f94a5d36888ef9e6d48b79edfab9de494610579c894ceafb3c99497f3bb3add1
hideksu:7dc62286f9f0675f84459943cdc397b6 hideksu-7dc62286-3.tar.gz c8ce76c034193be6688edfcbf2a84dbb526a6117101f3921b6d386eac522c62f
hideksu:c438dd27a76486855d01e74379e13b5d hideksu-c438dd27-3.tar.gz 8613b381d3ce99ed7b7bf3c2ea17522e12e211ebecf4770800db4de95f35b48b
hideksu:80e4e864af2fb04dc0290a00d639821d hideksu-80e4e864-3.tar.gz 8a4e365663cf2afe2baab7dab87911df01e6dd8b8bb007996c770f05550cf4c7
hideksu:5555d2bd3636300e066c91298d9b391d hideksu-5555d2bd-3.tar.gz 0f501f09dc94c5bf09c117d2870405a3132c443d14bd5e9dda27ffb1598f1058
hideksu:c1384c86ca46dd1e9d946b56f23e74b4 hideksu-c1384c86-3.tar.gz d6670e932d068308eafdd0c33979d50d64529619a93c2d29958a586fae484d3b
hideksu:e8abde9aafab90d6bed1a81006922289 hideksu-e8abde9a-3.tar.gz 007e96ddcd1ba4b99c26d2e09ced88a67cbc9668f83a2add5419a75c3df1b874
hideksu:75c8485bd538c7a38887a89d5ba73d9d hideksu-75c8485b-3.tar.gz 977badf9c10fbf9c88a0067df3e465eaba8765235fc6fc587ff33125a36ef620
hideksu:85308b827e10fa588d273db14f40a0d4 hideksu-85308b82-3.tar.gz c30d1fd86342a0202a994a967062370bc1f13edfe4d32bce148725a8cbcc2490
hideksu:76a2aac498d87278539f9b4eeb90bba0 hideksu-76a2aac4-3.tar.gz f7ff932a18d33d54d95e9b4d34dc236775b183f51379db68bca23b9db2604b63
camerahdr camerahdr-S918WVLU8GZIF.tar.gz ed4d9be902918d1d014b91d3fd53cec42512f58744a398ec4e0888be04116bcc
hdr2023 hdr2023-S918WVLU8GZIF.tar.gz 0f31937af2f04e2edcf1a2319298dfb97e3493aea558be6f3e0070fdb9b37eba
audioeraser audioeraser-S918WVLU8GZIF.tar.gz a11d2868b3d8ba0121554ea2a31bb65256e0c141c6033c4e6ddb4770f4d11704
colortone colortone-S918WVLU8GZIF.tar.gz 4be28f16e3631f1e377ecec9ad2b5b78d1abf8c6a9b971435c7ac12604f75e40
galaxyai galaxyai-S918WVLU8GZIF.tar.gz 5619aaee7580b985df300dcfca1fadc56bc774f60ebb2af9db975876dfe01c0e
settingssearch settingssearch-S918WVLU8GZIF.tar.gz bddfa32a08def256b7497730a0e7faecf7b1621655ce0cc85bec423843357042
callscreen callscreen-S918WVLU8GZIF.tar.partaa 6a8d141557050e738b3a805d741463aae46b9322732bdd3039d836c0d116af9a
callscreen callscreen-S918WVLU8GZIF.tar.partab 3335ea84794746040513e4297175736d792a19f378187d7b970c4058bc421025
chargewatts:adcea3e330bb75ab20c8a3602d5a3a65 chargewatts-S918WVLU8GZIF-5.tar.gz e359297b48c69f921f4b54a52f0c018787fd67167402d1272c730a5d954ffc34
chargewatts:fbd2cd7e81ccce52bf1f4720f973ddb7 chargewatts-S918BXXUAGZIF-4.tar.gz cef9e649277c32fc7b300fb701b2b115404cc756d30f0612aa5a4f40d85c70a2
chargewatts:9d3a90880399e5cba90b0d7bb29982ef chargewatts-S918NKSS8GZK3.tar.gz a79fa46cd46a57bc6de0d89387b973e124e5b38c50fc05a322591ddbc15c226b
chargewatts:91aa54cbf49180ff57763abd70ea01ce chargewatts-S918BXXSAGZK4.tar.gz 61615ac813d561b178b13aec4d27feb68da287fb8f0cdea1548bb86d8afce780
chargewatts:45c6131582e61a90d1896a9e6feac730 chargewatts-S918WVLS8GZK4.tar.gz 2c2cfc6d96882af35120d11c5564ce948efdba70ca8ccf0fb771d6c7726b7e16
chargewatts:4dde6aee86f7b10948017953c60fe97e chargewatts-S918USQS8GZK4.tar.gz 82610f4584bf3320e02fb9a432132db17f159772123f1758ea41e7fedc2b52e8"
SETTINGS=/system/priv-app/SecSettings/SecSettings.apk
# colortone: firmware, md5 of its SecSettings.apk, md5 with files/SecSettings-ead-<firmware>.patch applied
# (tools/eadpatch.py makes the patch and prints both for another firmware's APK)
SETTINGS_EAD="S918WVLU8GZIF 5b8afa24f17e090d57380b8ebbd3dcee f499f2e574a47eca0414f470e1ae20e8
S918BXXUAGZIF 5b20b1a68f94d01bba5a776e15ffdc30 de6d142d238849198810dfe70fada8dd
S918U1UEU8GZIF 63b554730654baa0be881306172034bd 59801a6159d3a99d677de04d1c299ee6
S918U1UES8GZK4 8d1e715fb2f1fea11f5da300e4a804f4 dd0612d1cf0e8c6b251c914c495f69f7
S918BXXSAGZK4 266a2103f2785c46266ada298616684a 619945ab496fa2512996b88b229468f8"
ead_row() { echo "$SETTINGS_EAD" | awk -v b="${PDA:-$(getprop ro.build.PDA)}" '$1 == b'; }
ead_builds() { echo "$SETTINGS_EAD" | awk '{print $1}' | tr '\n' ' ' | sed 's/ $//; s/ / or /g'; }
# Patch files hold "<byte offset> <octal value>" lines and are LF in the repo; a CRLF checkout
# would hand read() a trailing CR, so the loops strip it.
# highlights: the Notification highlights page (Settings > Notifications > Advanced settings) is hidden
# while com.android.settings:bool/config_na_enable is false, which no S23 build allows. The patches flip
# SecNotificationIntelligenceController.getAvailabilityStatus()'s early "const/4 p0, 3" to 0. The ead one
# goes on top of the colortone patch, as both touch different bytes of the same APK's stored dex.
# firmware, stock md5, md5 with files/SecSettings-nh-<firmware>.patch, md5 with the colortone patch,
# md5 with both (tools/nhpatch.py makes them)
SETTINGS_NH="S918BXXUAGZIF 5b20b1a68f94d01bba5a776e15ffdc30 9d87d879ce01bd65c98cd7dfcf1063ab de6d142d238849198810dfe70fada8dd 854ca78b2a6c9cd2020d1326a0c5a13a
S918U1UEU8GZIF 63b554730654baa0be881306172034bd d7831402f307b1edafcbf8eb2f92fd49 59801a6159d3a99d677de04d1c299ee6 95a0c103f5f49eb30b547885b1b0da16
S918U1UES8GZK4 8d1e715fb2f1fea11f5da300e4a804f4 4a0e0104b5b2e1958ce324a0d1908542 dd0612d1cf0e8c6b251c914c495f69f7 9c387eee22f385862511ff66dac45d6d
S918BXXSAGZK4 266a2103f2785c46266ada298616684a 1fb01b38b24bc0c43d2f29b264a0260e 619945ab496fa2512996b88b229468f8 0a1c744120d5161ff1df569f38a42600"
nh_row() { echo "$SETTINGS_NH" | awk -v b="${PDA:-$(getprop ro.build.PDA)}" '$1 == b'; }
nh_builds() { echo "$SETTINGS_NH" | awk '{print $1}' | tr '\n' ' ' | sed 's/ $//; s/ / or /g'; }
CAM_APK=/system/priv-app/SamsungCamera/SamsungCamera.apk
# profps, keyed on the Camera APK itself, not the firmware: md5 of a stock SamsungCamera.apk, md5 once
# patched, the patch in files/, and the firmware it came from. Any firmware whose stock Camera APK is listed
# works; tools/cam24patch.py makes the patch and prints both md5s for another APK.
CAMERA_24FPS="174e38e111f53c92eea54fd8b9a8c1c6 b22942b22ec14896bc02277d319b7623 SamsungCamera-24fps-S918BXXUAGZIF.patch S918BXXUAGZIF
e7c89df10d6607ea1ddeedceee961903 650dc854741a92f54be455fc19cd4c89 SamsungCamera-24fps-17.0.00.43.patch S918WVLU8GZIF
44a93141af7fe2d48c10bf424eb9801f abbbd0edd129cbd6a02e9f12a32dee31 SamsungCamera-24fps-S918BXXUAGZIF.patch S918U1UEU8GZIF
8d741e5d958ede8c6b7133e16e5b16f9 c6a31185aa70d89073c4c096dc07d78f SamsungCamera-24fps-S918U1UES8GZK4.patch S918U1UES8GZK4
c4ec2504b31ebe6652c1689b98e5751a 26d5763f0543cf5fea6ae2c79bd636e2 SamsungCamera-24fps-S918BXXSAGZK4.patch S918BXXSAGZK4"
# the row for the Camera APK in place now (stock, or our patched copy bound over it)
cam24_row() { m=$(md5 $CAM_APK); echo "$CAMERA_24FPS" | awk -v m="$m" '$1 == m || $2 == m'; }
# the bound Camera APK is one whose patch also unhides the 10x (the patch header says so)
cam24_profps_on() { bound $CAM_APK || return 1; set -- $(cam24_row); [ -n "$1" ] && grep -q BACK_SECOND_TELE $D/files/$3 2>/dev/null; }
cam24_builds() { echo "$CAMERA_24FPS" | awk '{print $4}' | tr '\n' ' ' | sed 's/ $//; s/ / or /g'; }
# Carrier config (callrec, india), on any sales code. SemCscFeature reads <mdc.system.path>/cscfeature.xml
# (on multi-country firmware also that file's FeatureSet for the CSC country); customer_carrier_feature.json
# sits next to it, customer.xml one folder up, and the prism folder (keystrings, regulatory images) mirrors
# the optics path. Stock files are OMC-encoded; files/omcdec (src/omcdec) prints them as plain XML, which
# the parser also accepts.
csc_paths() {
  SC=$(getprop ro.csc.sales_code); CSYS=$(getprop mdc.system.path)
  CSCF=$CSYS/cscfeature.xml; CCF=$CSYS/customer_carrier_feature.json; CUST=${CSYS%/system}/customer.xml
  case "$CSYS" in /optics/configs/carriers/*/conf/system) _p=${CSYS%/conf/system}; PRISM=/prism/etc/carriers/${_p#/optics/configs/carriers/} ;; *) PRISM="" ;; esac
}
csc_paths
OMCDEC=$D/files/omcdec
# india also makes the phone report itself as the Indian S23 Ultra (SM-S918B / INS / country IN), so
# Samsung Wallet's India features (UPI, DigiLocker, transit) and the 6 GHz hotspot work. These are runtime
# resetprop overrides: they revert on reboot and never write the CSC partition files (mps_code.dat,
# sales_code.dat, omc.info), so there is no factory-reset risk. The reported model changes for every app
# while it's on, and adding bank payment cards may still fail (that path checks the real model by hardware).
IN_MODEL=SM-S918B
IN_MODEL_PROPS="ro.product.model ro.product.vendor.model ro.product.system.model ro.product.odm.model ro.product.product.model ro.product.system_ext.model ro.product.bootimage.model ro.product.system_dlkm.model ro.product.vendor_dlkm.model ro.boot.em.model"
IN_SALES_PROPS="ro.csc.sales_code ro.boot.sales_code persist.audio.sales_code ril.sales_code"
NEARBY_FLAGS="45704091 45723015 sharing_package_whitelist_check_bypass"   # Nearby Sharing: enableExternalProviders + provider-registry gate + GMS 26.46+ source-stamp bypass
# Play services 26.46 guards its own broadcasts (Dqjx.c): an implicit one (no target app) whose action isn't on a
# list throws IllegalStateException and crashes Play services. Incoming AirDrop shares hit it with
# nearby.sharing.TRANSFER_UPDATE (issue #41). The list is flag 45645310 of config package com.google.android.gms: a
# bytes flag holding a repeated string (field 1). The module adds the Nearby transfer actions to whatever list
# Play services already has (BCAST_STOCK is the list seen on a phone, used only when none is found).
# Found by @Ashraf12Nas.
BCAST_FLAG=45645310
BCAST_STOCK="com.ifpdos.systembar.action.HIDE_BAR com.seewo.freeform.TASK_MOVE_NO_RESIZE"
BCAST_NEARBY="com.google.android.gms.nearby.sharing.TRANSFER_UPDATE com.google.android.gms.nearby.sharing.TRANSFER_METADATA com.google.android.gms.nearby.sharing.TRANSFER_FINISHED"
BCAST_ACTIONS="$BCAST_STOCK $BCAST_NEARBY"   # gms_bcast_flag replaces it with the phone's own list plus BCAST_NEARBY

HIST=/dev/s23tweaks.history   # every apply's lines since boot (tweaks.log holds only the last apply)
# Set by cleanup when the module is removed after an apply in this boot. The binds that apply made stay
# until a reboot, but cleanup deleted the files behind them, so a reinstall would take its own binds for
# someone else's and leave them on (a camera driver restart then found no driver). Applying waits for the reboot.
REMOVED=/dev/s23tweaks_removed
REMOVED_MSG="the module was removed earlier in this boot and that install's changes are still mounted; reboot, then apply"
# The framework restart (the ~20 s black screen) is decided in one place in apply, from one mark, $RST_OWED.
# Every apply used to restart the framework when a tweak that needs it was picked, changed or not: the steps
# said "ran", not "changed". Now:
#  - a step that is about to change something the framework reads only when it starts (a mount in /system,
#    /system_ext, /product or the carrier folders, a property) calls owe first, before it touches anything;
#  - a step that finds its file already bound and the same to the byte leaves it alone and owes nothing;
#  - the mark is a file in /dev (gone at a reboot, like the mounts) and is taken off only once restart_framework
#    has come back. An apply that stops between a mount and the restart leaves it, so the next apply restarts
#    although it finds everything in place.
# What can't be known counts as owed: an apply earlier in this boot that kept no account (an older version's:
# this boot's history has more "applying:" lines than $RST_KEPT counts), a bound file with no copy of the phone's
# own to compare with (keep_stock), and a change to the mounts in those folders that no step owned up to (fw_sig,
# taken before the steps and compared after them; $RST_SIG keeps the "before" of an apply that never got to
# compare). A restart too many costs 30 s; one too few leaves a tweak silently off.
RST_OWED=/dev/s23tweaks_restart_owed; RST_KEPT=/dev/s23tweaks_restart_kept; RST_SIG=/dev/s23tweaks_restart_sig
RIL_OWED=/dev/s23tweaks_ril_owed   # the same for the mobile network restart india needs
VK_SET=/dev/s23tweaks_vulkan       # an apply of this boot set the Vulkan renderer (and owed the restart for it)
owe() { restart=1; grep -qxF "$1" $RST_OWED 2>/dev/null || echo "$1" >> $RST_OWED; }   # owe "<what changed>"
# fw_sig: what's mounted where the framework reads its files: each mount's id, device, source and place, and the
# file at each place (inode, size, time), so a file taken off and another put in its place shows too.
# The list goes out with echo, which the shell does itself. printf is a program of its own on the phone, and
# Linux refuses to start one with a single argument over 128 KB: a long list would have come out empty, before
# and after alike, and the compare would have seen no change.
# chargewatts' and wifi7icon's binds (SystemUI and the built-in AOD) aren't in it: only SystemUI has to restart for
# them, and cw_job makes them next to the other steps.
fw_sig() {
  fs_l=$(awk -v s="$SYSUI" -v a="$AOD_SYS" '$5 ~ /^\/(system|system_ext|product|optics|prism)(\/|$)/ && $5 != s && $5 != a { print $1, $3, $4, $5 }' /proc/self/mountinfo 2>/dev/null)
  echo "$fs_l"
  stat -c '%n %i %s %Y' $(echo "$fs_l" | cut -d' ' -f4) 2>/dev/null
}
# mnt_roots PATH: where each mount on PATH comes from (mountinfo's "root" column), the bottom one first
mnt_roots() { awk -v p="$1" '$5 == p { print $4 }' /proc/self/mountinfo 2>/dev/null; }
# on_bind PATH: the last mount on PATH was made on top of another mount on PATH itself (its parent's place is PATH)
on_bind() { awk -v p="$1" '$5 == p { m[$1] = 1; t = $2 } END { exit !(t != "" && (t in m)) }' /proc/self/mountinfo 2>/dev/null; }
# covered PATH: a mount on PATH itself is what PATH shows. One that is only listed can sit hidden under a layer
# mounted later on a folder above it: layers_mount puts a copy of it back on top, and once that copy is taken
# off, PATH shows the phone's own file again while the hidden one stays in the mount table until a reboot. The
# mount that shows is the last one in the table on PATH or on a folder above it (the table is in the order the
# mounts were made). When the table can't be read, a listed mount counts as covering.
covered() {
  bound "$1" || return 1
  cv_m=$(awk -v p="$1" '$5 == p || $5 == "/" || index(p, $5 "/") == 1 { m = $5 } END { print m }' /proc/self/mountinfo 2>/dev/null)
  [ -z "$cv_m" ] || [ "$cv_m" = "$1" ]
}
# keep_stock PATH NAME: STOCK = a file holding the phone's own PATH, so an edited copy can be made again without
# first taking off the one that's bound. With nothing bound on PATH it is PATH's copy in this boot's folder
# (taken again whenever PATH no longer matches it); with something bound it is the copy taken earlier in this
# boot. Returns 1, STOCK empty, when PATH is bound and there is no copy (an older version bound it, or another
# module): what's under the bind can't be read, so the caller takes the bind off, as every apply used to, and
# owes the restart. layers_mount deletes the copies: a new layer can change what shows under a bound file.
# "Bound" here is covered, not just listed: after a layer went on above PATH the old bind is listed for the rest
# of the boot, and going by the list no copy was ever taken again (a framework restart at every apply).
keep_stock() {
  ly_init; mkdir -p $LY/stock; STOCK=$LY/stock/$2
  if covered "$1"; then [ -s $STOCK ] && return 0; STOCK=""; return 1; fi
  cmp -s "$1" $STOCK 2>/dev/null && return 0
  if cp "$1" $STOCK.new 2>/dev/null && cmp -s "$1" $STOCK.new; then mv -f $STOCK.new $STOCK; return 0; fi
  rm -f $STOCK.new $STOCK; STOCK=$1   # no copy could be kept: nothing covers the file now, so build from it
}
# log: one line to the log file, this boot's history and the kernel log. Only the log file is flushed to storage
# (fsync; a whole sync where the phone has no fsync command or it fails): this used to sync every filesystem at
# every line, which holds up everything else that writes. What that sync also kept safe is now synced where it
# matters: the saved picks, a download once it's unpacked, before the Wi-Fi driver swap, before a camera driver
# restart, after each write of Play services' database, before the framework restart, before the modem write and
# the modem restart, and when the apply ends (apply_exit).
log() {
  read -r lg_up lg_x < /proc/uptime; m="$lg_up $*"
  echo "$m" >> $L; echo "$m" >> $HIST 2>/dev/null; echo "s23tweaks: $*" > /dev/kmsg
  fsync $L 2>/dev/null || sync
}
fail() { log "FAILED: $*"; exit 1; }
wait_for() { n=$1; shift; while [ $n -gt 0 ]; do "$@" && return 0; n=$((n-1)); sleep 1; done; return 1; }
# mounted DIR TYPE / bound PATH: is something mounted there? One grep of the mount table itself ("mount | grep"
# started two programs and a pipe for each question, 23 to 29 times a probe). After snap_take (probe and status
# only) the table is in MNT and a question starts no program at all.
mounted() {
  if [ -n "$MNT" ]; then case "$MNT" in *" $1 $2 "*) return 0 ;; esac; return 1; fi
  grep -qF " $1 $2 " /proc/mounts
}
bound() {
  if [ -n "$MNT" ]; then case "$MNT" in *" $1 "*) return 0 ;; esac; return 1; fi
  grep -qF " $1 " /proc/mounts
}
# probe and status only look, and ask the same things over and over: is this path mounted, is that package
# installed (a dozen pm and dumpsys calls a probe), do the two files the camera and flag tweaks edit end the way an
# edit needs (13 greps). snap_take reads the mount table and the package list once and looks at the two files
# once; bound, mounted, pkg_has, pkg_at, pkg_code, cf_ok and ff_ok then answer from that. probe and status call it,
# and an apply only for its closing "on:" round, once every step is through: it mounts and installs as it goes, so
# each of its steps asks afresh (that round has to see the Language Core it installed a minute earlier, so the
# snapshot is taken right before it).
# The package list is "package:<apk>=<name> versionCode:<number>" lines for user 0, the user "pm path" answers
# for. A list that doesn't look like that (another pm, or it failed) is dropped, and every question is asked on
# its own, as before. The variables are cleared here so nothing in the caller's environment can stand in for them.
MNT=""; PKGS=""; CF_OK=""; FF_OK=""; NL='
'
# pkgs_take reads just the package list. An apply takes it for the checks before its first step (phone_facts, why_not:
# about ten pm and dumpsys calls, each an app_process start, 0.2 to 1 s apiece while the phone is busy) and drops it
# right after them.
pkgs_take() {
  PKGS=$(pm list packages -f --show-versioncode --user 0 2>/dev/null)
  case "$PKGS" in *"=android versionCode:"[0-9]*) ;; *) PKGS="" ;; esac
}
snap_take() {
  MNT=$(cat /proc/mounts 2>/dev/null)
  pkgs_take
  CF_OK=""; FF_OK=""
  if cf_ok; then CF_OK=1; else CF_OK=0; fi
  if ff_ok; then FF_OK=1; else FF_OK=0; fi
}
pkg_has() {   # pkg_has PACKAGE: is it installed?
  if [ -n "$PKGS" ]; then case "$PKGS" in *"=$1 versionCode:"*) return 0 ;; esac; return 1; fi
  pm path "$1" >/dev/null 2>&1
}
pkg_at() {    # pkg_at PACKAGE APK: is it installed with APK as its file (no update of it in /data/app)?
  if [ -n "$PKGS" ]; then case "$NL$PKGS" in *"${NL}package:$2=$1 versionCode:"*) return 0 ;; esac; return 1; fi
  pm path "$1" 2>/dev/null | grep -q "^package:$2$"
}
# pkg_code PACKAGE: its versionCode in the list snap_take read (nothing when it isn't in it). echo, not printf:
# the list is 100 KB and more, and as one argument to a program (see fw_sig) a long one came out empty.
pkg_code() {
  echo "$PKGS" | awk -v p="$1" '{ n = $1; sub(/.*=/, "", n); if (n == p) { sub(/^versionCode:/, "", $2); print $2; exit } }'
}
# cf_ok / ff_ok: the file ends the way an edit needs (why_not asks for 13 tweaks)
cf_ok() { case "$CF_OK" in 1) return 0 ;; 0) return 1 ;; esac; grep -q '</resources>' $CF 2>/dev/null; }
ff_ok() { case "$FF_OK" in 1) return 0 ;; 0) return 1 ;; esac; grep -q '</SecFloatingFeatureSet>' $FF 2>/dev/null; }
running() { ps -A -o ARGS | grep -q "[t]weaks.sh $1"; }
# The recorder keeps the recent Android log (8 files of 4 MB) and the kernel's Wi-Fi/AirDrop lines in $REC, so
# a report made after something went wrong already holds what happened: no timed test needed. Root-only files;
# the report takes filtered, masked lines from them. It keeps Warning and up, and Info only from the tags the
# report reads at Info (REC_KEEP: Nearby, Quick Share, Mosey and the activity events). At Info for every tag a
# busy S918W logged ~1.9 MB a minute, mostly Play services, so 32 MB held 10-20 minutes and the phone wrote
# ~100 MB an hour; with REC_KEEP it's ~9 times less. Tags with a colon in them (ShareLive:QuickShare) can't be
# named in a logcat filter: their Warning lines are kept, their Info lines only by airdrop-test.
# It starts at boot when there are saved picks (other than aa60 alone, the default), at every apply and at a report. The file $V/no-recorder turns it
# off: nothing starts it then, and the next apply or report stops one that's running.
REC=$V/rec
REC_CONF="4096 7 keep"   # size KB, files, filter version (a change restarts the recorder and clears old files)
REC_QUIET="View:S SurfaceFlinger:S NotifHistoryProto:S FASModelGlobal:S power_partial_wake_state:S"
REC_KEEP="NearbySharing:I NearbyMediums:I NearbyDiscovery:I NearbyConnections:I NearbyPresence:I QuickShare:I MCFQS:I
  mosey_server:I mosey_daemon:I am_proc_start:I am_proc_died:I am_crash:I am_anr:I am_focused:I wm_on_create_called:I
  wm_on_resume_called:I wm_create_activity:I wm_restart_activity:I wm_resume_activity:I"
for rk in A B C D E F G H I J K L M N O P Q R S T U V W X Y Z; do REC_KEEP="$REC_KEEP Mosey.$rk:I"; done   # the Mosey app's tags
REC_LOCK=/dev/s23tweaks_rec.lock   # holds the running recorder's pid (see "recorder")
rec_off() { [ -e $V/no-recorder ]; }
# daemon_kill NAME...: end the helper daemons of those names (loop, moseyheal, recorder...), each with everything
# in its session (its logcat, dmesg, ip monitor, moseyrun). Only its own session: the guard follows the kernel log
# too. A daemon is a session leader whose command line is "sh <folder>/tweaks.sh NAME", whichever install's
# folder it was started from (the cleanup runs from a copy in /dev).
daemon_kill() {
  for dk_n in "$@"; do
    for dk_s in $(pgrep -f "tweaks.sh $dk_n\$"); do
      [ "$(cut -d' ' -f6 /proc/$dk_s/stat 2>/dev/null)" = $dk_s ] || continue
      case "$(tr '\0' ' ' 2>/dev/null < /proc/$dk_s/cmdline)" in "sh "*"/tweaks.sh $dk_n ") kill $(pgrep -s $dk_s) 2>/dev/null ;; esac
    done
  done
}
# A helper daemon keeps running the code of the module version that started it. After an update, a soft reboot
# doesn't end them and an apply left them running, so the old code ran until the next full restart (#120). dver_set NAME
# records which code started it (code_id; in /dev: gone at a reboot, with the daemons), dver_ok NAME says it's this
# code, and daemon_fresh NAME... ends the ones running other code, for the caller to start again.
dver_set() { code_id > /dev/s23tweaks_dver.$1; }
dver_ok() { [ "$(cat /dev/s23tweaks_dver.$1 2>/dev/null)" = "$(code_id)" ]; }
daemon_fresh() {
  for df_n in "$@"; do
    running $df_n || continue
    dver_ok $df_n && continue
    daemon_kill $df_n; sleep 1
    log "$df_n: restarted: it was started by an older version of the module"
  done
}
rec_start() {
  if rec_off; then running recorder && daemon_kill recorder; return 0; fi
  # a recorder from an older version keeps its old size and its old code until stopped; restart it with the current
  # one. Quietly: the apply calls this before it starts its log (#120).
  if running recorder && { [ "$(cat $REC/conf 2>/dev/null)" != "$REC_CONF" ] || ! dver_ok recorder; }; then
    daemon_kill recorder; sleep 1
  fi
  running recorder && return 0
  # exec, so no shell is left waiting on it with the caller's output open (a report read through a pipe
  # would never end)
  (exec setsid sh $D/tweaks.sh recorder </dev/null >/dev/null 2>&1) & dver_set recorder
}
rec_files() { for i in 7 6 5 4 3 2 1; do [ -f $REC/log.$i ] && echo $REC/log.$i; done; [ -f $REC/log ] && echo $REC/log; }
has() { case " $TWEAKS " in *" $1 "*) return 0 ;; esac; return 1; }
# unpick TWEAK: leave it out of the rest of this apply (the saved choices keep it)
unpick() { up_o=""; for up_x in $TWEAKS; do [ "$up_x" = "$1" ] || up_o="$up_o $up_x"; done; TWEAKS="$up_o "; }
# What an apply puts back however it ends (its EXIT trap; fail exits through here too). hotspot6g_pre sets
# ro.product_ship to false for the framework restart; an apply that stopped before hotspot6g_post left it so.
# Then everything the apply wrote goes to storage (log syncs only its own file), and an apply that start handed
# its lock to (the module page, the action button) says how it ended in a notification: that page closes when the
# framework restarts, minutes before the apply is through. The apply at boot posts its own (see "boot"). The
# notification is posted in the background and given 10 s, so a notification service that doesn't answer can't
# keep the apply, and its lock, from ending.
apply_exit() {
  for ae_j in ${JOBS:-}; do wait ${ae_j#*:} 2>/dev/null; done   # a job still running (the apply stopped next to it) keeps the lock
  [ -n "$H6_SHIP" ] && [ -x /data/adb/ksu/bin/resetprop ] && /data/adb/ksu/bin/resetprop ro.product_ship "$H6_SHIP"
  sync
  if [ "${S23T_LOCKED:-0}" = 1 ]; then
    if [ "${APPLY_END:-}" = done ]; then
      if [ -z "$picks" ]; then ae_t="Applied with nothing picked."
      elif [ -n "$off" ]; then ae_t="Applied:${on:- none}. Not on:$off (the module page says why)."
      else ae_t="Applied:$on"; fi
    else
      ae_t=$(grep ' FAILED: ' $L 2>/dev/null | tail -n 1 | sed 's/^[^ ]* FAILED: //')
      ae_t="Applying the tweaks failed: ${ae_t:-it stopped before the end}. The module page shows the log."
    fi
    timeout 10 cmd notification post -S bigtext -t "S23 tweaks" s23tweaks "$ae_t" </dev/null >/dev/null 2>&1 &
  fi
  rm -rf $APPLY_LOCK
}
# cam24fps and slowmo4k120 were folded into profps (they share the same Camera APK patch and
# camera-feature.xml edit). A saved picks list from an older module may still name them: map both
# to profps and drop duplicates.
migrate_choices() {
  mc_o=""; for mc_x in $1; do
    case "$mc_x" in cam24fps|slowmo4k120) mc_x=profps ;; esac
    case " $mc_o " in *" $mc_x "*) ;; *) mc_o="$mc_o${mc_o:+ }$mc_x" ;; esac
  done
  echo "$mc_o"
}
# md5 FILE: its MD5, remembered until the reboot (/dev is tmpfs). The APKs and jars the tweaks check are
# 20-120 MB each, and one apply hashed the same SystemUI.apk up to 11 times, a probe 2 to 6 times.
# A hash is kept under the file's device, inode, size, modification time and change time, so a bind over the
# path or a rewritten file gets hashed again (the change time is there because cw_bind gives its copy the
# stock file's modification time). A file changed less than 2 s before it's hashed is not remembered: its
# times, in whole seconds, couldn't tell a second quick rewrite apart. If stat can't give the five numbers,
# every call hashes, as before.
# A file on one of the phone's own filesystems (erofs /system and /vendor, f2fs or ext4 /data) is also remembered
# across reboots, in $MD5_KEEP, under the firmware's fingerprint, its path and the same five numbers: the apply at
# boot hashed every stock APK and jar and every patched copy again, some 600 MB while the phone is at its busiest.
# The fingerprint changes with every firmware update (whose files on erofs all carry one fixed time), and on /data
# a rewrite changes the change time, which nothing can set back. Never a file on tmpfs or an overlay (their device
# and inode numbers are handed out afresh at every boot), nor one in /proc. The file keeps its newest 100 lines
# once it passes 200.
MD5_CACHE=/dev/s23tweaks_md5
MD5_KEEP=$V/md5.keep
md5_fs() { case "$(stat -L -f -c %t "$1" 2>/dev/null)" in e0f5e1e2|ef53|f2f52010) return 0 ;; esac; return 1; }
md5() {
  md5_k=$(stat -L -c '%d.%i.%s.%Y.%Z' "$1" 2>/dev/null)
  case "$md5_k" in ''|*[!0-9.]*|.*|*..*|*.) md5_k="" ;; esac
  md5_v=""
  if [ -n "$md5_k" ] && [ -f $MD5_CACHE ]; then
    while read -r md5_ck md5_cv; do
      [ "$md5_ck" = "$md5_k" ] && [ ${#md5_cv} = 32 ] && { md5_v=$md5_cv; break; }
    done < $MD5_CACHE
  fi
  [ -n "$md5_v" ] && { echo "$md5_v"; return 0; }
  md5_p=""   # its key in $MD5_KEEP, when it may be kept there
  if [ -n "$md5_k" ]; then
    case "$1" in /proc/*|*[!A-Za-z0-9._/+-]*) ;; /*) md5_fs "$1" && md5_p=$(getprop ro.build.fingerprint) &&
      case "$md5_p" in ''|*[!A-Za-z0-9._/:+-]*) md5_p="" ;; *) md5_p="$md5_p|$1|$md5_k" ;; esac ;; esac
  fi
  if [ -n "$md5_p" ] && [ -f $MD5_KEEP ]; then
    md5_v=$(awk -v k="$md5_p" '$1 == k && $2 ~ /^[0-9a-f]+$/ && length($2) == 32 { print $2; exit }' $MD5_KEEP 2>/dev/null)
    [ -n "$md5_v" ] && { { echo "$md5_k $md5_v" >> $MD5_CACHE; } 2>/dev/null; echo "$md5_v"; return 0; }
  fi
  md5_t=$(date +%s)   # taken before the hash, which can take seconds
  md5_v=$(md5sum "$1" 2>/dev/null | cut -d' ' -f1)
  if [ -n "$md5_k" ] && [ ${#md5_v} = 32 ] && [ $((md5_t - ${md5_k##*.})) -ge 2 ]; then
    { echo "$md5_k $md5_v" >> $MD5_CACHE; } 2>/dev/null
    if [ -n "$md5_p" ]; then
      { echo "$md5_p $md5_v" >> $MD5_KEEP
        [ "$(grep -c '' $MD5_KEEP)" -le 200 ] || { tail -n 100 $MD5_KEEP > $MD5_KEEP.t && mv -f $MD5_KEEP.t $MD5_KEEP; }; } 2>/dev/null
    fi
  fi
  echo "$md5_v"
}
# set_meta FILE MODE LABEL: chmod and chcon, each only when it differs. A patched APK kept on storage and
# reused at the next boot then keeps its change time, and with it the hash md5 remembers for it.
set_meta() {
  [ "$(stat -c %a "$1" 2>/dev/null)" = "$2" ] || chmod $2 "$1"
  [ -n "$3" ] && [ "$(ls -Z "$1" 2>/dev/null | cut -d' ' -f1)" = "$3" ] || chcon "$3" "$1"
}
# the kernel log. dmesg needs the syslog() system call, which an app's seccomp filter forbids (a root shell
# started from an app, such as a module page, can keep that filter: dmesg dies with SIGSYS and prints
# nothing); /dev/kmsg is read with plain read() calls
klog() { ( dmesg ) 2>/dev/null || timeout 1 cat /dev/kmsg 2>/dev/null | sed 's/^[^;]*;//'; }
# kfollow: the kernel's new lines as they come, for the guard and the recorder. It waits for them (no polling) and
# doesn't come back while its source works. dmesg -W where dmesg runs; where it can't (a guard started by an apply
# from the module page keeps the page's filter, see klog), /dev/kmsg (each record is
# "level,number,microseconds,-;text"; the lines under a record that start with a space are dropped). /dev/kmsg
# always starts at the oldest record, so "from here on" is a line of this script's own, written to the kernel log
# first: the records numbered after it are the new ones. When that line can't be written or isn't found (the
# read up to it is given 5 s) nothing is followed: without it, lines from hours ago would come up as new, and the
# guard would take an old firmware crash line for one that just happened.
# kf_pick chooses the source once, before the pipeline kfollow runs in.
# kf_ended T0 (the uptime, in seconds, when kfollow started), once it's back: back within 10 s means that source
# doesn't work here. dmesg then gives way to /dev/kmsg, and when that ends at once too, twice in a row, nothing
# is left (KF_DEAF=1). Each of the two leaves a line in KF_SAY for the caller to log; neither is said twice.
# A follow that then lasts longer than 10 s clears KF_DEAF again (and says so), so one bad spell early in a boot
# doesn't keep the callers on their one-try-a-minute wait for good.
kf_pick() { if ( dmesg ) >/dev/null 2>&1; then KF_SRC=dmesg; else KF_SRC=kmsg; fi; }
kfollow() {
  if [ "${KF_SRC:-dmesg}" = dmesg ]; then dmesg -W 2>/dev/null; return; fi
  read -r kf_u kf_x < /proc/uptime; kf_m="s23tweaks: following the kernel log from here ($$ $kf_u)"
  echo "$kf_m" 2>/dev/null > /dev/kmsg || return 1
  kf_k0=$(timeout 5 cat /dev/kmsg 2>/dev/null | awk -F, -v m="$kf_m" '/^[0-9]/ && index($0, m) { print $2; exit }')
  case "$kf_k0" in ''|*[!0-9]*) return 1 ;; esac
  cat /dev/kmsg 2>/dev/null | awk -F, -v k0=$kf_k0 '/^[0-9]/ && $2 + 0 > k0 + 0 { sub(/^[^;]*;/, ""); print; fflush() }'
}
kf_ended() {
  KF_SAY=""
  if [ $(( $(cut -d. -f1 /proc/uptime) - $1 )) -gt 10 ]; then
    KF_QUICK=0; [ "${KF_DEAF:-0}" = 1 ] && { KF_DEAF=0; KF_SAY="the kernel log is being followed again"; }
    return 0
  fi
  if [ "${KF_SRC:-dmesg}" = dmesg ]; then KF_SRC=kmsg; KF_QUICK=0; KF_SAY="dmesg -W ended at once here; following /dev/kmsg instead"; return 0; fi
  KF_QUICK=$(( ${KF_QUICK:-0} + 1 ))
  [ $KF_QUICK = 2 ] && [ "${KF_DEAF:-0}" = 0 ] && { KF_DEAF=1; KF_SAY="the kernel log can't be followed from here (neither dmesg -W nor /dev/kmsg works)"; }
  return 0
}
# masks email, MAC addresses, IMEI-length numbers and quoted names (device and contact names in share logs)
scrub() {
  sed -E -e 's/[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}/<email>/g' \
    -e 's/([0-9a-fA-F]{2}:){5}[0-9a-fA-F]{2}/<mac>/g' -e 's/(^|[^0-9])[0-9]{14,17}([^0-9]|$)/\1<number>\2/g' \
    -e 's/((device|account|profile|owner|user)[Nn]ame=|[(, ]name=)[^,)]+/\1<name>/g' -e 's/(account=)[^,)]+/\1<account>/g' |
    if [ -n "$sn" ]; then sed "s/$sn/<serial>/g"; else cat; fi
}
# Play services 26.45 also keeps flag snapshots in a newer store, app_phenotype_shared/<hash>/<hash>.pb
# (an 8-byte header, then the snapshot; flag names hashed, so it can't be patched). When the Nearby one
# exists Play services reads it instead of files/phenotype/shared/...nearby.pb, so the overrides read
# false and Mosey is never bound (#22). Lists those files; their header names the config package.
# pb_grep STRING [REF]: the snapshots in both stores that contain STRING, in one grep (a loop forked head and grep
# per file: minutes with ~3600 snapshots). With REF, only those written since the file REF: the folders hold ~6400
# snapshots (27 MB), which took ~3 s to read through once they had left the page cache.
PB_DIRS="/data/data/com.google.android.gms/app_phenotype_shared /data/user_de/0/com.google.android.gms/app_phenotype_shared"
pb_grep() {
  if [ -n "${2:-}" ]; then find $PB_DIRS -type f -name '*.pb' -newer "$2" -exec grep -laF "$1" {} + 2>/dev/null
  else grep -rlaF "$1" --include='*.pb' $PB_DIRS 2>/dev/null; fi
}
nearby_newstore() {   # [REF]: see pb_grep
  pb_grep 'com.google.android.gms.nearby ' "${1:-}" |
    while read -r f; do head -c 64 "$f" | grep -qaF 'com.google.android.gms.nearby ' && echo "$f"; done
}
# The same newer store also holds Play services' core config (com.google.android.gms, direct-boot aware, so in
# /data/user_de). That copy has no value for the broadcast guard's allowlist (BCAST_FLAG), so the guard used
# its built-in 2-entry default and crashed on every incoming AirDrop share although files/phenotype/shared/
# com.google.android.gms.pb had the list (seen with a hook on the guard: size=2, then size=5 once moved aside).
# A header's first token is its config package; "#" joins two (com.google.android.euicc#com.google.android.gms),
# so only an exact match counts. ~130-byte copies hold no flags and stay. A copy Play services rebuilds after
# the move has the allowlist (seen 2026-11-28, 26.45.31) and stays too, so apply doesn't move and restart
# Play services again for nothing.
gms_newstore() {   # [REF]: see pb_grep
  pb_grep ' com.google.android.gms ' "${1:-}" |
    while read -r f; do
      [ "$(head -c 100 "$f" | grep -aoE ' [A-Za-z0-9_.#]+ -?[0-9]+' | head -1 | cut -d' ' -f2)" = com.google.android.gms ] || continue
      [ "$(wc -c < "$f")" -gt 1024 ] || continue
      grep -qF "$BCAST_FLAG" "$f" && grep -qF nearby.sharing.TRANSFER_UPDATE "$f" && continue
      echo "$f"
    done
}
# Nearby flags in Play services' live config (the snapshot Nearby reads), not just in its database:
# an override can sit in the database and still be missing here, which leaves Mosey unused
nearby_live() {
  f=/data/data/com.google.android.gms/files/phenotype/shared/com.google.android.gms.nearby.pb
  [ -f $f ] || { echo "no Nearby config file yet"; return; }
  [ -n "$(nearby_newstore)" ] && { echo "0 of 3 in effect: Play services reads a newer Nearby snapshot without them; apply again"; return; }
  c=0; t=0; for x in $NEARBY_FLAGS; do t=$((t + 1)); grep -qF "$x" $f && c=$((c + 1)); done
  echo "$c of $t in Play services' live Nearby config$([ $c -lt $t ] && echo "; apply again to put them back")"
}
# ad_verdict LOG KMSG "MOSEY_PIDS" "advice when nothing logged": counts one AirDrop attempt's stages in a
# logcat file (threadtime) and its kernel lines, and sets $v to which stage it reached. rel() then prints the
# relevant lines. Used by airdrop-test and, on the recorder's log, by the report.
ad_verdict() {
  # the Mosey app's processes (it starts only when Quick Share hands it a share). mosey_server is a lazy
  # service that the module's loop restarts every few seconds, so its start-up lines are left out of the counts
  apids=" $3 $(pidof com.google.android.mosey) $(awk '/am_proc_start/ && /com\.google\.android\.mosey[],]/ { sub(/.*am_proc_start[^[]*\[[0-9]+,/, ""); sub(/,.*/, ""); print }' $1 | tr '\n' ' ') "
  rel() { awk -v p="$apids" '{ if (($3 ~ /^[0-9]+$/ && index(p, " " $3 " ")) || $0 ~ /[Mm]osey|[Aa]irdrop|AirDrop|[Aa]wdl|AWDL|NearbySharing|ShareLive|QuickShare|Wonder/) print }' $1 | grep -v '	at '; }
  idle='AidlLazyServiceRegistrar|reset mosey network resources|Interface is gone, nothing to shutdown|Registering service com\.google\.android\.moseyservice'
  # Quick Share: its screens opening (activity events), and its log lines (it also logs in the background)
  nui=$(grep -E 'wm_on_(create|resume)_called|wm_(create|restart|resume)_activity|am_focused' $1 | grep -c sharelive)
  nsl=$(grep -cE 'ShareLive|QuickShare' $1)
  napp=$(awk -v p="$apids" '($3 ~ /^[0-9]+$/ && index(p, " " $3 " ")) || $6 ~ /^Mosey/' $1 | grep -c .)
  nsrv=$(grep -E ' (mosey_server|mosey_daemon)' $1 | grep -cvE "$idle")
  nst=$(grep -cE 'am_proc_start.*com\.google\.android\.mosey[],]' $1)
  nmo=$((napp + nst))   # the app is what runs a share; mosey_server alone logs housekeeping too
  nk=$(grep -ciE 'wonder|awdl|llw' $2)
  # Play services loading Mosey as a share target: its external provider registry, then the bind
  nreg=$(grep -cE 'NearbySharing: (Starting external provider registry|Bound to provider ComponentInfo\{com\.google\.android\.mosey)' $1)
  # an AirDrop share to this phone (Mosey's receive side) and Play services' Nearby starting over (a crash)
  nin=$(grep -c 'ContextTransferInitiated(context=.*clientName=ReceiveProvider' $1)
  nrs=$(grep -c 'NearbySharing: NearbySharingService onCreate' $1)
  nohand="the share never reached the AirDrop side (Share with Apple devices not shown or not tapped, or Play services didn't hand the share to Mosey)"
  if [ $nin -gt 0 ] && grep -q 'Unexpected implicit intent broadcast start.*nearby\.sharing\.TRANSFER_' $1; then
    v="An AirDrop share to this phone arrived ($nin), but Play services crashed on its own broadcast guard (issue #41), which cancels it: Play services $(dumpsys package com.google.android.gms 2>/dev/null | grep -m1 -oE 'versionName=[^ ]+' | cut -d= -f2) isn't using the module's AirDrop receive allowlist (Broadcast guard below says which config copies have it). Apply again, which rewrites it and restarts Play services, then retry"
  elif [ $nin -gt 0 ] && [ $nrs -gt 0 ]; then
    v="An AirDrop share to this phone arrived ($nin), but Play services' Nearby restarted $nrs times (a crash), which cancels it: the crash lines below show why"
  elif [ $nmo -gt 0 ]; then
    if [ $nk -gt 0 ]; then v="Mosey ran and the Wi-Fi driver logged AirDrop link activity: the log shows how far it got"
    else v="Mosey ran; the kernel log has no AirDrop link lines: the log shows how far Mosey got"; fi
  elif [ $nui -gt 0 ] && [ $nreg = 0 ]; then
    v="Quick Share opened, but Play services never loaded Mosey (no external provider registry): its Nearby flags aren't in effect. Apply again (it rewrites them and restarts Play services), then retry"
  elif [ $nui -gt 0 ]; then
    if [ $nsrv -gt 0 ]; then v="Quick Share opened, but the Mosey app never started (only mosey_server logged, $nsrv lines): $nohand"
    else v="Quick Share opened, but Mosey logged nothing: $nohand"; fi
  elif [ $nsl -gt 0 ]; then v="Mosey logged nothing. Quick Share logged $nsl lines but no screen of it opened; if you did share, $nohand"
  else v="Neither Quick Share nor Mosey logged anything: $4"; fi
}
# is the broadcast-guard allowlist (BCAST_FLAG) in Play services' live config?
# Play services keeps two copies (user_de, read before the first unlock, and data); check each, since a
# process can start from either.
bcast_live() {
  bl_n=0; bl_ok=0; bl_miss=""
  for f in $BCAST_SNAPS; do
    [ -f $f ] || continue; bl_n=$((bl_n + 1))
    if grep -qF "$BCAST_FLAG" $f && grep -qF "nearby.sharing.TRANSFER_UPDATE" $f; then bl_ok=$((bl_ok + 1))
    else case $f in /data/user_de/*) bl_miss="${bl_miss:+$bl_miss, }device-protected" ;; *) bl_miss="${bl_miss:+$bl_miss, }data" ;; esac; fi
  done
  [ $bl_n -gt 0 ] || { echo "no Play services config file yet"; return; }
  [ -n "$(gms_newstore)" ] && { echo "not in effect: Play services reads a newer core snapshot without it; apply again"; return; }
  if [ $bl_ok = $bl_n ]; then echo "AirDrop receive allowlist in the live config ($bl_ok of $bl_n copies)"
  elif [ $bl_ok -gt 0 ]; then echo "AirDrop receive allowlist in $bl_ok of $bl_n live config copies, missing from the $bl_miss copy; apply again"
  else echo "AirDrop receive allowlist missing from the live config; apply again"; fi
}
AD_SUM=$V/airdrop-test.summary   # the last airdrop-test's verdict, shown in the report
# what logcat holds: a busy phone fills the main buffer in minutes, so a missing line may just be old
log_span() { f=$(logcat -d -b main -v epoch 2>/dev/null | awk 'NF > 2 && $1 ~ /^[0-9]+\./ { print int($1); exit }')
  [ -n "$f" ] && echo "$((($(date +%s) - f) / 60)) min" || echo "unknown"; }
take_lock() {   # lock_alive is at the top, with APPLY_LOCK
  if ! mkdir $APPLY_LOCK 2>/dev/null; then
    lock_alive && return 1
    rm -rf $APPLY_LOCK; mkdir $APPLY_LOCK 2>/dev/null || return 1
  fi
  echo $$ > $APPLY_LOCK/pid
}
# Started from KernelSU's app (module page, action button), this shell sits in that app's cgroup
# (/apps/uid_N/pid_M). Android freezes or kills that whole group when the app is cached or dies,
# which the framework restart in apply guarantees. Move to the root cgroup first; children follow.
to_root_cgroup() { echo $$ > /sys/fs/cgroup/cgroup.procs 2>/dev/null; }

# kallsyms address of a symbol in a module (kptr_restrict is lowered only for the read)
ksym() {
  o=$(cat /proc/sys/kernel/kptr_restrict); echo 1 > /proc/sys/kernel/kptr_restrict
  # lines are "<address> <type> <name>\t[<module>]": match the name and module fields exactly. A kernel
  # built with ThinLTO may rename a static symbol to "<name>.llvm.<hash>" (issue #10): take that too.
  a=$(awk -v s="$1" -v m="[$2]" '($3 == s || index($3, s ".llvm.") == 1) && $4 == m {print $1; exit}' /proc/kallsyms)
  echo $o > /proc/sys/kernel/kptr_restrict
  [ -n "$a" ] && [ "$a" != 0000000000000000 ] && echo $a
}
# ksect <module> <section>: a module section's address (hidden, like kallsyms, unless kptr_restrict <= 1)
ksect() {
  o=$(cat /proc/sys/kernel/kptr_restrict); echo 1 > /proc/sys/kernel/kptr_restrict
  a=$(cat /sys/module/$1/sections/$2 2>/dev/null)
  echo $o > /proc/sys/kernel/kptr_restrict
  [ -n "$a" ] && [ "$a" != 0x0000000000000000 ] && echo $a
}

# ---------- airdrop: kernel side ----------
wlan_up() { [ -e /sys/class/net/wlan0 ] && [ $(( $(cat /sys/class/net/wlan0/flags) & 1 )) = 1 ]; }
hal_stopped() { [ "$(getprop init.svc.vendor.wifi_hal_legacy)" = stopped ]; }
hostapd_stopped() { [ "$(getprop init.svc.hostapd)" != running ]; }
# ap_up: the Mobile Hotspot is running (hostapd, or its interface up)
ap_up() { ! hostapd_stopped || ip link show swlan0 2>/dev/null | grep -q '[<,]UP[,>]'; }
# w7_std: " (Wi-Fi standard: ...)" for the log, or nothing when Wi-Fi isn't connected and has no standard to show
w7_std() { ws_s=$(cmd wifi status 2>/dev/null | grep -oE 'Wi-Fi standard: [^,]*' | head -1); [ -n "$ws_s" ] && echo " ($ws_s)"; }
wifi_off() { cmd wifi status | grep -q "Wifi is disabled"; }
sup_stopped() { [ "$(getprop init.svc.wpa_supplicant)" != running ]; }
sup_running() { [ "$(getprop init.svc.wpa_supplicant)" = running ]; }
wifi_up_sup() { sup_running && cmd wifi status | grep -q "Wifi is enabled"; }
# The driver swap turns Wi-Fi scanning off (Location > Location services > Wi-Fi scanning) and used to leave it
# on afterwards whatever it was. The setting from before the swap is kept in a file until scan_back has put it
# back, so a swap the phone went down in is still put right by the next apply.
WIFI_SCAN_WAS=$V/wifi-scan.was
scan_back() {   # on again, unless it was off before (anything but a plain 0 turns it on, as before)
  [ "$(cat $WIFI_SCAN_WAS 2>/dev/null)" = 0 ] || cmd wifi set-scan-always-available enabled
  rm -f $WIFI_SCAN_WAS
}
# Where no apply follows (a boot that skips its apply, the cleanup): put it back there too. Not while an
# apply is running: the file may then be that apply's own, with the driver out.
scan_left() { [ -f $WIFI_SCAN_WAS ] && ! lock_alive && scan_back; }
wifi_down() {
  # Samsung turns Wi-Fi back on by itself right after a hotspot stops, so stop the hotspot first,
  # let that settle, and make sure Wi-Fi stays off before the driver is unloaded.
  # The hotspot isn't started again, so Wi-Fi that was off for it isn't switched off again after the swap
  # (WIFI_WAS_OFF): it stays on, which is where Samsung leaves it when a hotspot stops.
  sync   # the phone can go down in a driver swap: what the apply wrote so far is on storage first
  if [ "$(getprop init.svc.hostapd)" = running ]; then
    cmd wifi stop-softap >/dev/null 2>&1; wait_for 15 hostapd_stopped || log "hotspot did not stop"; sleep 5
    WIFI_WAS_OFF=0
  fi
  # read through the shell: "cmd" (settings) hands a redirected file to system_server, which can't write in /data/adb,
  # and the file then held "cmd: Failure calling service settings: Failed transaction"
  [ -f $WIFI_SCAN_WAS ] || { v=$(settings get global wifi_scan_always_enabled 2>/dev/null); echo "$v" > $WIFI_SCAN_WAS; sync; }
  cmd wifi set-scan-always-available disabled
  for i in 1 2 3; do cmd wifi set-wifi-enabled disabled; wait_for 10 wifi_off && sleep 4 && wifi_off && break; done
  wifi_off || { cmd wifi set-wifi-enabled enabled; scan_back; fail "Wi-Fi keeps turning itself back on"; }
  wait_for 20 sup_stopped || log "wpa_supplicant still running after Wi-Fi off"
  [ -d /sys/module/wonder ] && { rmmod wonder || log "could not unload wonder"; }
  stop wpa_supplicant; stop vendor.wifi_hal_legacy; stop vendor.wifi_hal_ext
  wait_for 20 hal_stopped || log "Wi-Fi HAL did not stop"
  rmmod kiwi_v2 || { wifi_up; fail "could not unload the stock Wi-Fi driver"; }
}
wifi_up() {
  start vendor.wifi_hal_ext; start vendor.wifi_hal_legacy; start wpa_supplicant
  cmd wifi set-wifi-enabled enabled
  wait_for 45 wlan_up && log "Wi-Fi back on" || log "Wi-Fi did not come back by itself"
  scan_back
}
back_to_stock() {   # the firmware binds sit on the overlay, so they come off first
  for m in $(awk '$2 ~ "^/vendor/firmware/kiwi/" {print $2}' /proc/mounts); do umount $m; done
  mounted /vendor/firmware/kiwi overlay && umount /vendor/firmware/kiwi; insmod $STOCK_KO; wifi_up
}

# wonder's ieee80211_register_hw needs large contiguous allocations (mac80211's per-flow tables).
# After many hours up, memory can be too fragmented and the kernel's own compaction gives up: insmod
# fails with "Failed to register mac80211 hardware. Ret: -12" (issue #7). Then compact all memory and retry.
wonder_load() {
  for i in 1 2 3; do
    insmod $AIR/wonder.ko 2>/dev/null && return 0
    klog | tail -n 60 | grep -q 'mac80211 hardware. Ret: -12' || break
    log "airdrop: not enough contiguous memory for wonder (try $i of 3); compacting memory and retrying"
    sync; echo 1 > /proc/sys/vm/drop_caches; echo 1 > /proc/sys/vm/compact_memory; sleep 2
  done
  fail "wonder: $(klog | grep -E 'wonder|page allocation failure' | tail -n 3 | tr '\n' ' ')"
}

airdrop_kernel() {
  A=$AIR
  if [ -d /sys/module/wonder ] && [ -d /sys/module/bwfix ]; then log "airdrop: kernel side already loaded"; AK_LOADED=1; return 0; fi
  # An earlier apply in this boot swapped in the S24 driver but wonder didn't load: load just wonder
  if [ -d /sys/module/bwfix ] && [ -d /sys/module/kiwi_v2 ] && mounted /vendor/firmware/kiwi overlay; then
    log "airdrop: S24 Wi-Fi driver already in; loading wonder"
    wonder_load; log "airdrop: kernel side loaded"; return 0
  fi
  kernel_stock || log "airdrop: kernel $(uname -r) isn't Samsung's; trying anyway ($V/allow-any-kernel). If the kernel refuses the modules, the stock Wi-Fi driver goes back"
  log "airdrop: swapping in the S24 Wi-Fi driver and firmware (Wi-Fi drops for ~30 s)"
  wifi_down
  # cnss2/MHI keep buffers sized for the boot-time firmware; mhifix frees them so the bigger S24
  # firmware gets correctly sized ones. It needs the address of cnss2's static plat_env pointer.
  pe=$(ksym plat_env cnss2) || { back_to_stock; fail "plat_env not found in kallsyms"; }
  b=$(ksect cnss2 .bss) || { back_to_stock; fail "cnss2 .bss address not readable"; }; d=$(( 0x$pe - b ))
  [ $d -ge 0 ] && [ $d -lt 1048576 ] || { back_to_stock; fail "plat_env 0x$pe is not in cnss2 .bss"; }
  insmod $A/mhifix.ko mode=1 plat_env=0x$pe; r=$(klog | grep mhifix | tail -4 | tr '\n' ' ')
  case "$r" in *"tables freed"*"fw_mem DDR freed"*) ;; *) back_to_stock; fail "mhifix: $r" ;; esac
  # S24 firmware over /vendor/firmware/kiwi: an overlay of placeholders, each bound to the downloaded file
  # (the S23 board file stays)
  T=/dev/s23tweaks_fw; FW="amss20.bin phy_ucode20.elf regdb.bin"
  mkdir -p $T; mounted $T tmpfs || mount -t tmpfs -o mode=755 s23tweaks_fw $T
  for f in $FW; do : > $T/$f; done; chmod 644 $T/*; chcon u:object_r:vendor_firmware_file:s0 $T $T/*
  mount -t overlay s23tweaks_fwov -o ro,lowerdir=$T:/vendor/firmware/kiwi /vendor/firmware/kiwi || { back_to_stock; fail "firmware overlay"; }
  for f in $FW; do chmod 644 $A/fw/$f; chcon u:object_r:vendor_firmware_file:s0 $A/fw/$f
    mount -o bind,ro $A/fw/$f /vendor/firmware/kiwi/$f || { back_to_stock; fail "firmware bind $f"; }; done
  insmod $A/kiwi_v2.ko || { back_to_stock; fail "S24 Wi-Fi driver: $(klog | tail -2 | tr '\n' ' ')"; }
  wifi_up; sleep 5
  # Some custom kernels bring the S24 driver up fine alone but not with wifi7's MLO config and S24
  # supplicant (issue #21): drop wifi7 for this boot and retry, so AirDrop still works
  if ! wlan_up && { bound $INI || bound $WPAS; }; then
    log "airdrop: Wi-Fi didn't come up with the wifi7 settings; retrying without them (wifi7 off until a reboot)"
    wifi_down; wifi7_drop
    insmod $A/kiwi_v2.ko || { back_to_stock; fail "S24 Wi-Fi driver: $(klog | tail -2 | tr '\n' ' ')"; }
    wifi_up; sleep 5
  fi
  # bwfix: the S24 firmware asks for a PCIe Gen3 link when AirDrop starts; the S23 refuses (Gen2
  # max) and the firmware crashes on the refusal. bwfix sets Gen2 and acknowledges.
  cb=$(ksym cnss_mhi_bw_scale.cfi_jt cnss2)
  [ -d /sys/module/bwfix ] || insmod $A/bwfix.ko ${cb:+orig=0x$cb} || fail "bwfix: $(klog | tail -2 | tr '\n' ' ')"
  wonder_load
  log "airdrop: kernel side loaded ($(klog | grep -o 'wonder: connected to wlan.*' | tail -1))"
}

# ---------- wifi7: Wi-Fi 7 multi-link (MLO) as a Wi-Fi client ----------
# The S24 driver (airdrop) has MLO built in, but the S23's wpa_supplicant has no 802.11be/MLO code
# and the S23's driver config doesn't turn MLO on. Use the S24's wpa_supplicant (same Samsung HAL
# extensions; it needs one AIDL library the S23 vendor image lacks, added to /vendor/lib64 with a
# read-only RAM overlay) and the S23's own driver config plus the S24's four MLO lines.
W7=$LY/mlo; INI=/vendor/etc/wifi/kiwi_v2/WCNSS_qcom_cfg.ini; WPAS=/vendor/bin/hw/wpa_supplicant
MLO_INI="mlo_support_link_num=2 mlo_5gl_5gh_mlsr=1 oem_eht_mlo_crypto_bitmap=0 epcs_support_enable=1"
W7_FAIL=/dev/s23tweaks_w7fail   # set by wifi7_drop: Wi-Fi didn't come up with wifi7 this boot
# mlolib_restack: binds of the module's files under /vendor/lib64 that wifi7's overlay went on top of (that test build's
# order) show the stock file; each is bound again, on top. The hidden one stays listed in the mount table until a reboot.
mlolib_restack() {
  mr_ov=$(awk '$5 == "/vendor/lib64" && / s23tweaks_mlolib / {print $1}' /proc/self/mountinfo | tail -n 1)
  [ -n "$mr_ov" ] || return 0
  mr_n=0
  for mr_l in $(awk -v ov=$mr_ov 'index($5, "/vendor/lib64/") == 1 && $2 != ov && index($4, "/adb/s23tweaks/") == 1 {print $4 ":" $5}' /proc/self/mountinfo); do
    mr_s=/data${mr_l%%:*}; mr_t=${mr_l#*:}
    [ -f "$mr_s" ] || continue
    [ "$(stat -L -c '%d %i' "$mr_t" 2>/dev/null)" = "$(stat -c '%d %i' "$mr_s")" ] && continue   # it shows already
    mount --bind "$mr_s" "$mr_t" && mr_n=$((mr_n + 1))
  done
  [ $mr_n = 0 ] || log "wifi7: put $mr_n of the module's files under /vendor/lib64 back on top of its library overlay"
}
wifi7_bind() {   # sets W7_INI_NEW=1 when the driver has to be reloaded to read the config
  A=$AIR/wifi7
  [ -e $W7_FAIL ] && { log "wifi7: skipped: Wi-Fi didn't come up with it earlier in this boot (custom kernel?); a reboot retries it"; W7_OFF=1; return 0; }
  ly_init; mkdir -p $W7
  if ! bound $WPAS; then
    pbind $A/wpa_supplicant $WPAS hal_wifi_supplicant_default_exec exec
  fi
  if ! mounted /vendor/lib64 overlay; then
    WL=/dev/s23tweaks_mlolib; SO=android.hardware.wifi.supplicant-V2-ndk.so
    mkdir -p $WL; mounted $WL tmpfs || mount -t tmpfs -o mode=755 s23tweaks_mlolib $WL
    : > $WL/$SO; chmod 644 $WL/$SO; chcon u:object_r:vendor_file:s0 $WL $WL/$SO
    # The module's binds under /vendor/lib64 (the camera driver's, cam_job) go back on top of the overlay, as
    # layers_mount does for /system: an overlay shows the folder below it, not what is bound over its files. In a
    # test build that swapped the driver after the camera's binds (2026-12-03), tenbit's copy was hidden that way.
    keep_mounts /vendor/lib64
    mount -t overlay s23tweaks_mlolib -o ro,lowerdir=$WL:/vendor/lib64 /vendor/lib64 || { keep_restore; umount $WPAS; fail "wifi7: library overlay"; }
    keep_restore
    pbind $A/$SO /vendor/lib64/$SO vendor_file
  else mlolib_restack; fi
  if ! bound $INI; then
    lab=$(ls -Z $INI | cut -d' ' -f1); cp $INI $W7/ini
    for kv in $MLO_INI; do grep -q "^${kv%%=*}=" $W7/ini || sed -i "/^END$/i $kv" $W7/ini; done
    grep -q "^mlo_support_link_num=" $W7/ini || fail "wifi7: no END marker in $INI"
    chmod 644 $W7/ini; chcon $lab $W7/ini; mount --bind $W7/ini $INI || fail "wifi7: bind driver config"
    W7_INI_NEW=1
  fi
  log "wifi7: S24 wpa_supplicant and MLO driver settings in place"
}
wifi7_unbind_sup() { bound $WPAS && umount $WPAS; mounted /vendor/lib64 overlay && umount /vendor/lib64; }
wifi7_drop() {   # undo wifi7's binds, with the supplicant stopped and the driver unloaded
  bound $INI && umount $INI; wifi7_unbind_sup; : > $W7_FAIL; W7_OFF=1; W7_INI_NEW=0
}
wifi7_reload() {   # the AirDrop driver was already loaded before the config was bound
  log "wifi7: reloading the Wi-Fi driver so it reads the MLO settings (Wi-Fi drops for ~15 s)"
  wifi_down
  insmod $AIR/kiwi_v2.ko || { back_to_stock; fail "wifi7: kiwi_v2 reload: $(klog | tail -2 | tr '\n' ' ')"; }
  wifi_up
  wonder_load
}
# the wpa_supplicant that's running is the S24's
w7_s24() {
  sup_running || return 1
  w7_p=$(pidof wpa_supplicant); w7_m=$(md5 $AIR/wifi7/wpa_supplicant)
  [ -n "$w7_p" ] && [ -n "$w7_m" ] && [ "$(md5 /proc/$w7_p/exe 2>/dev/null)" = "$w7_m" ]
}
# wifi7_check's wait once Wi-Fi is back up: up to 90 s for it to connect, as before. When it wasn't connected
# before the apply there may be no network to join (the wait then ran its whole 90 s at every apply) and the
# check doesn't need one, so two more things end the wait: the S24 supplicant has stayed up as the same
# process for 9 s, or the supplicant that's running is the S23's (wifi7_check restarts Wi-Fi for that next).
w7_wait() {
  [ "${WIFI_WAS_OFF:-0}" = 1 ] && return 0
  [ "${WIFI_WAS_CONN:-0}" = 1 ] && { wait_for 90 connected; return 0; }
  w7_n=90; w7_a=""; w7_k=0; w7_m=$(md5 $AIR/wifi7/wpa_supplicant)
  while [ $w7_n -gt 0 ]; do
    connected && return 0
    w7_p=""; sup_running && w7_p=$(pidof wpa_supplicant)
    w7_e=""; [ -n "$w7_p" ] && w7_e=$(md5 /proc/$w7_p/exe 2>/dev/null)
    if [ -z "$w7_e" ]; then w7_a=""; w7_k=0                    # none running (yet)
    elif [ "$w7_e" != "$w7_m" ]; then return 0                 # the S23's
    elif [ "$w7_p" = "$w7_a" ]; then w7_k=$((w7_k + 1)); [ $w7_k -ge 9 ] && return 0
    else w7_a=$w7_p; w7_k=0; fi
    w7_n=$((w7_n - 1)); sleep 1
  done
  return 0
}
wifi7_check() {
  # If Wi-Fi can't run with the S24 supplicant, go back to the S23's and carry on without MLO.
  # Wi-Fi switched off before the apply: turn it on only for the check (no need to wait for a
  # network then), and off again afterwards.
  was_off=${WIFI_WAS_OFF:-0}
  # Applied again with nothing reloaded, and the supplicant that's running is already the S24's: the check
  # below would say so after its waits, so say it now
  if [ "${AK_LOADED:-0}" = 1 ] && [ "${W7_INI_NEW:-0}" != 1 ] && w7_s24 && cmd wifi status | grep -q "Wifi is enabled"; then
    log "wifi7: Wi-Fi running with the S24 supplicant$(w7_std)"
    qk_ok wifi7; return 0
  fi
  # A quick apply (quick_plan) with Wi-Fi off: an earlier apply in this boot saw Wi-Fi come up with the S24 supplicant,
  # and the driver, its settings and the supplicant are the same ones still. Wi-Fi isn't switched on to look again,
  # which took up to a minute at every apply.
  if [ $was_off = 1 ] && quick wifi7 && [ "${AK_LOADED:-0}" = 1 ] && [ "${W7_INI_NEW:-0}" != 1 ] && bound $WPAS && bound $INI && wifi_off; then
    qk_ok wifi7; log "wifi7: Wi-Fi is off; it came up with the S24 supplicant at an earlier apply in this boot, so it isn't switched on to check again"
    return 0
  fi
  # With the Mobile Hotspot on, Samsung stops it when Wi-Fi is switched on (a user's Mac on it lost it at an apply,
  # before the framework restart). The check needs Wi-Fi on, so it waits for an apply with the hotspot off; the S24
  # supplicant stays bound and is the one that starts when Wi-Fi next does. Not a failure: no fall-back to the S23's.
  if ap_up; then
    log "wifi7: the Mobile Hotspot is on, and switching Wi-Fi on to check the S24 supplicant would stop it: left bound (it starts the next time Wi-Fi does), checked at the next apply with the hotspot off"
    return 0
  fi
  wifi_off && cmd wifi set-wifi-enabled enabled
  # wlan_up alone isn't Wi-Fi up: with Wi-Fi scanning on, wlan0 is up while Wi-Fi is off, and with Wi-Fi off before
  # the apply w7_wait returns at once. In a test build that ran it after the framework restart, the check looked 0.5 s
  # after switching Wi-Fi on and found it not up yet, in 2 of 3 phone tests (2026-12-03), so it waits for that too.
  wait_for 60 wlan_up; w7_wait; wait_for 30 wifi_up_sup
  # The S24 supplicant only runs once the supplicant restarts. A driver reload does that, but when the
  # driver already has the MLO settings (an earlier apply this boot fell back to the S23 supplicant and
  # kept them) nothing restarts it, so cycle Wi-Fi once before deciding it failed.
  if bound $WPAS && [ "$(md5 /proc/$(pidof wpa_supplicant)/exe 2>/dev/null)" != "$(md5 $AIR/wifi7/wpa_supplicant)" ]; then
    log "wifi7: restarting Wi-Fi so the S24 supplicant takes over (Wi-Fi drops for a few seconds)"
    cmd wifi set-wifi-enabled disabled; wait_for 15 wifi_off; wait_for 20 sup_stopped
    cmd wifi set-wifi-enabled enabled; wait_for 60 wlan_up; w7_wait; wait_for 30 wifi_up_sup
  fi
  if [ "$(getprop init.svc.wpa_supplicant)" = running ] && cmd wifi status | grep -q "Wifi is enabled" &&
     [ "$(md5 /proc/$(pidof wpa_supplicant)/exe)" = "$(md5 $AIR/wifi7/wpa_supplicant)" ]; then
    log "wifi7: Wi-Fi running with the S24 supplicant$(w7_std)"; qk_ok wifi7
  else
    log "wifi7: warning: Wi-Fi didn't come up with the S24 supplicant; switching back to the S23 one (no MLO)"
    cmd wifi set-wifi-enabled disabled; wait_for 15 wifi_off; wait_for 20 sup_stopped; wifi7_unbind_sup
    [ $was_off = 1 ] || { cmd wifi set-wifi-enabled enabled; wait_for 60 wlan_up; }
  fi
  [ $was_off = 1 ] && { cmd wifi set-wifi-enabled disabled; log "wifi7: Wi-Fi was off before the apply, so it's off again"; }
  return 0
}
connected() { cmd wifi status | grep -q "Supplicant state: COMPLETED"; }

# ---------- airdrop: Mosey (Google's AirDrop stack from the S24) ----------
# The apply's jobs (apply_jobs). Each runs in a subshell next to the steps the framework reads, so the part before the
# restart takes about as long as the longest of them, not all of them in turn. What one needs from the steps before
# it is set before it starts; what the apply needs back from it (its qk_ok marks, the allowlist for qk_save, whether
# Play services has to restart) comes back through job_wait. They don't share files: Play services' database is only
# gms_job's (wearretry goes with it when airdrop is picked), the camera driver only cam_job's, SystemUI's copy only
# cw_job's. Most change nothing the framework reads when it starts; net_job's carrier files are, and its steps owe the
# restart in the file (RST_OWED) the apply decides it by.
# air_job: the S24 Wi-Fi driver (wifi7's settings are bound before it starts), wifi7's check and Mosey. The framework
# restart that ends the apply starts Wi-Fi and Play services again with all of it in place.
air_job() {
  airdrop_kernel
  if has wifi7 && [ "${W7_OFF:-0}" = 0 ]; then [ "${AK_LOADED:-0}" = 1 ] && [ "${W7_INI_NEW:-0}" = 1 ] && wifi7_reload; wifi7_check
  elif [ "${WIFI_WAS_OFF:-0}" = 1 ] && ! wifi_off; then
    cmd wifi set-wifi-enabled disabled; log "airdrop: Wi-Fi was off before the apply, so it's off again"
  fi
  airdrop_post
}
# gms_job: Play services' database and live config files, AirDrop's (airdrop_gms), wearretry's and aanewui's, one writer after
# the other
gms_job() {
  restart=1   # (this subshell's own) the framework restart isn't decided yet: airdrop_gms takes the full path
  airdrop_gms
  wr_step
  an_step
}
# cam_job: the camera driver's files, each made ready, then one restart of the camera driver for all three
# (cam_apply), and the camera app's settings after it
cam_job() {
  CAM_ON=""; CAM_OFF=""
  if has logvideo; then logviull_prep
  elif bound $LV_LIB; then CAM_OFF="$CAM_OFF lv"; fi
  has tenbit && tenbit_prep
  if has camextras; then hlock_prep
  elif bound $HL_LIB || bound $HA_LIB || bound $HL2_LIB || bound $HA2_LIB; then CAM_OFF="$CAM_OFF hl"; fi
  cam_apply   # restarts only the camera driver
  has camextras && directorsview_pref
  if has wideflash; then wideflash_pref
  elif [ -f $WF_UNDO ]; then wideflash_unpref && log "wideflash: not picked; the camera's wide-lens flash setting is back as it was"; fi
}
# modem_job: dual5g's modem file, once a mobile network restart india started is through (its SIM states)
modem_job() {
  ril_settle
  if has dual5g; then
    if quick dual5g && d5g_same; then qk_ok dual5g
      log "dual5g: on; the modem already allows 5G on both SIMs for $(echo $d5g_m | sed 's/[0-9][0-9]*/&-*/g') (its file read at an earlier apply in this boot)"
    else dual5g_apply && qk_ok dual5g; fi
  elif [ -f $D5G/applied ]; then log "dual5g: not picked; putting the original modem file back"; dual5g_restore; fi
}
# apps_job: app installs and the helper apps Samsung's battery saver turned off
apps_job() {
  helpers_wake
  has callscreen && callscreen_apply
  if has nowbriefnews; then nowbriefnews_apply
  elif [ -f $V/undo/samsungnews ]; then nowbriefnews_off; fi
  if has weather; then weather_apply
  elif wx_stub; then pm uninstall $WX_PKG >/dev/null 2>&1 && log "weather: not picked; AI Core stub uninstalled"; fi
  has airdrop || { wr_step; an_step; }   # with airdrop they're gms_job's: one writer of Play services' database at a time
}
# net_job: the mobile network and tethering settings, lmkfix's and netspeed's settings, wifilog's service, uiprotect's groups
# and aa60's and aaextras' helpers. nronly's and natroam's carrier files are read by the framework
# and the Phone app when they start: their steps owe the restart (RST_OWED), as in turn.
net_job() {
  if has nronly; then nronly_apply && rst_was=1   # after india/callrec (before the jobs), which rebind the carrier files
  else nronly_off; fi
  if has natroam; then natroam_apply   # the Phone app reads the override when it starts
  elif [ -s $NROAM ]; then owe "natroam: carrier config override"; natroam_off && log "natroam: not picked; national roaming shows as roaming again"
  else natroam_off; fi
  if has rambler; then rambler_apply
  elif rambler_off; then log "rambler: not picked; Gboard's flag overrides are back as they were"; fi
  if has usbncm; then usbncm_apply   # a runtime setting Tethering watches: no restart
  elif un_off; then log "usbncm: not picked; USB tethering uses RNDIS again"; fi
  if has applehotspot; then applehotspot_apply   # a helper on a runtime property: no restart
  elif ah_off; then log "applehotspot: not picked; the hotspot drops Apple's Personal Hotspot element at its next start"; fi
  # two plain settings that need no restart: lmkd re-reads its own, SystemUI watches network_speed
  if has lmkfix; then lmkfix_apply
  elif lmk_off; then log "lmkfix: not picked; lmkd's zram compression ratio is back as it was"; fi
  if has netspeed; then netspeed_apply
  elif ns_off; then log "netspeed: not picked; the status bar's network speed is off again"; fi
  # a vendor service init runs; Wi-Fi doesn't use it: no restart
  if has wifilog; then wifilog_apply
  elif wl_off; then log "wifilog: not picked; Qualcomm's Wi-Fi debug logger runs again"; fi
  # cgroup files: no restart, unless the memory controller has to be turned on now (it owes the restart then)
  if has uiprotect; then uiprotect_apply
  elif up_off; then log "uiprotect: not picked; the UI apps' memory.low is back to 0 (the memory controller stays on until a reboot)"; fi
  # a helper that holds a display-service token while Android Auto runs: no restart
  if has aa60; then aa60_apply
  elif aa_off; then log "aa60: not picked; Android Auto's car screen is held to 30 fps on AOD again"; fi
  # a watcher that keeps YouTube's Android Auto entry on and captures Android Auto's logs: no restart
  if has aaextras; then aaextras_apply
  elif ae_off; then log "aaextras: not picked; YouTube's Android Auto entry is left to YouTube, and the captures stopped (their files stay in $AE_LOGS)"; fi
}
# cw_job: chargewatts' and wifi7icon's patched SystemUI (and AOD). Started after payload_apply, whose layers can go on
# /system folders these binds are in. Whether SystemUI has to restart comes back in $R/cw.restart.
cw_job() {
  cw_restart=0
  if has chargewatts || has wifi7icon; then
    if cw_bad; then
      cb_w="SystemUI didn't stay up with the patched copy last time"
      grep -qF ' ?' $CW_BAD && cb_w="the last apply ended before SystemUI was checked with the patched copy"
      for x in chargewatts wifi7icon; do
        has $x && log "$x: skipped: $cb_w; apply from the module page to try it again"
      done
    else cw_apply && { cw_restart=1; cw_mark; }; fi
  else cw_off && { log "chargewatts/wifi7icon: not picked; stock SystemUI back"; cw_restart=1; }; fi
  echo $cw_restart > $R/cw.restart
}
wr_step() {
  if has wearretry; then
    # no quick path: wr_set's own check (wr_settled: the live config and a copy of the database) is cheap, and only the
    # database shows a new experiment state that our override isn't linked from yet
    if wr_set on; then
      log "wearretry: on; Play services no longer retries the watch while it's away (untested: if the watch stops reconnecting, unpick this)"
    fi
  elif wr_live; then wr_set off && log "wearretry: not picked; Play services' own watch retry setting is back"; fi
}
# job NAME FUNCTION: FUNCTION in the background. Its line in $R/job.NAME ("ok", GMS_RESTART, QK_ALLOW or -, rst_was,
# then its qk_ok marks) is written only when it gets to the end: a step that fails (fail) leaves none. No EXIT trap in the
# subshell: apply_exit is the apply's, and it waits for the jobs (JOBS) before it lets go of the lock.
job() {
  mkdir -p $R; rm -f $R/job.$1
  ( trap - EXIT; QOK=""; QK_ALLOW=""; GMS_RESTART=0; rst_was=0; $2
    echo "ok ${GMS_RESTART:-0} ${QK_ALLOW:--} ${rst_was:-0}${QOK:-}" > $R/job.$1 ) </dev/null &
  JOBS="$JOBS $1:$!"
}
job_wait() {
  jw_f=""
  for jw_j in $JOBS; do wait ${jw_j#*:} 2>/dev/null; done
  for jw_j in $JOBS; do jw_n=${jw_j%%:*}
    if [ -s $R/job.$jw_n ] && read -r jw_s jw_g jw_a jw_w jw_q < $R/job.$jw_n && [ "$jw_s" = ok ]; then
      [ "$jw_g" = 1 ] && GMS_RESTART=1; [ "$jw_w" = 1 ] && rst_was=1
      [ "$jw_a" = - ] || QK_ALLOW=$jw_a
      QOK="${QOK:-} $jw_q"
    else jw_f="$jw_f $jw_n"; fi
    rm -f $R/job.$jw_n
  done
  JOBS=""
  # its FAILED line is in the log already (or it was killed): the apply stops before the restart, as it did when the
  # same step failed in turn
  [ -z "$jw_f" ] || { grep -q '^[0-9.]* FAILED:' $L || log "FAILED: a step of the apply stopped (${jw_f# })"; exit 1; }
}
airdrop_overlays() {
  bound /system_ext/bin && { log "airdrop: Mosey already in /system_ext"; return 1; }
  owe "airdrop: Mosey in /system_ext"
  M=$AIR/mosey; T=/dev/s23tweaks_mosey
  mkdir -p $T; mounted $T tmpfs || mount -t tmpfs -o mode=755 s23tweaks_mosey $T
  mkdir -p $T/bin $T/lib64 $T/priv-app/MoseyApp $T/perm $T/sysconfig $T/vintf
  # the three big files are placeholders here, bound to the download below; the XMLs are a few KB
  : > $T/bin/mosey_server; : > $T/lib64/libmosey_daemon_ffi.so; : > $T/priv-app/MoseyApp/MoseyApp.apk
  cp $M/privapp-permissions-com.google.android.mosey.xml $T/perm/
  cp $M/preinstalled-packages-com.google.android.mosey.xml $M/hiddenapi-allowlist-mosey.xml $T/sysconfig/
  cp $M/manifest_mosey.xml $T/vintf/
  chmod -R 755 $T; find $T -type f -exec chmod 644 {} +; chmod 755 $T/bin/mosey_server
  chcon -R u:object_r:system_file:s0 $T
  chcon u:object_r:system_lib_file:s0 $T/lib64 $T/lib64/libmosey_daemon_ffi.so
  chcon u:object_r:mosey_server_exec:s0 $T/bin/mosey_server
  for p in "bin /system_ext/bin" "lib64 /system_ext/lib64" "priv-app /system_ext/priv-app" \
           "perm /system_ext/etc/permissions" "sysconfig /system_ext/etc/sysconfig" "vintf /system_ext/etc/vintf/manifest"; do
    set -- $p
    mount -t overlay s23tweaks_$1 -o ro,lowerdir=$T/$1:$2 $2 || fail "overlay on $2"
  done
  pbind $M/mosey_server /system_ext/bin/mosey_server mosey_server_exec exec
  pbind $M/libmosey_daemon_ffi.so /system_ext/lib64/libmosey_daemon_ffi.so system_lib_file
  pbind $M/MoseyApp.apk /system_ext/priv-app/MoseyApp/MoseyApp.apk system_file
  log "airdrop: Mosey added to /system_ext (overlay)"
}

airdrop_post() {
  # On the S24 a default-permissions file pre-grants these; Quick Share only starts Mosey when
  # every dangerous permission Mosey asks for is granted.
  # Only those still denied are granted (one dumpsys; nine pm calls took a second or more at every apply).
  ap_den() { dumpsys package com.google.android.mosey | sed -n '/User 0:/,/User [1-9]/p' | sed -n 's/^ *android\.permission\.\([A-Z_]*\): granted=false.*/\1/p'; }
  den=" $(ap_den | tr '\n' ' ') "; ap_g=0
  for p in BLUETOOTH_SCAN BLUETOOTH_ADVERTISE NEARBY_WIFI_DEVICES ACCESS_FINE_LOCATION ACCESS_COARSE_LOCATION \
           ACCESS_BACKGROUND_LOCATION ACCESS_MEDIA_LOCATION ACCESS_LOCAL_NETWORK READ_MEDIA_VISUAL_USER_SELECTED; do
    case "$den" in *" $p "*) pm grant --user 0 com.google.android.mosey android.permission.$p 2>/dev/null; ap_g=1 ;; esac
  done
  [ $ap_g = 0 ] || den=" $(ap_den | tr '\n' ' ') "
  set -- $den; [ $# = 0 ] || log "airdrop: warning: $# Mosey permissions are still denied"
  # libvintf caches the VINTF manifests keyed on this file's mtime; touching it makes servicemanager
  # pick up manifest_mosey.xml (IMoseyService/default). Never restart servicemanager itself: Android
  # then reboots with "checkpoint_commit_failed".
  touch /apex/apex-info-list.xml
  # "running X || (...) &" put the whole list in the background: a copy of this shell (named "tweaks.sh apply
  # <picks>" in ps) stayed behind waiting on each daemon for the rest of the boot. Only the daemon goes now.
  daemon_fresh loop guard moseyheal
  for dn in loop guard moseyheal; do
    running $dn || { (exec setsid sh $D/tweaks.sh $dn </dev/null >/dev/null 2>&1) & dver_set $dn; }
  done
  n=20; until service check com.google.android.moseyservice.IMoseyService/default | grep -q found; do
    n=$((n-1)); [ $n = 0 ] && fail "IMoseyService did not register"; sleep 1; done
  log "airdrop: mosey_server running"
  # Mosey 1.0.980159239 and later check for IMoseyService once, at boot, and disable their own
  # ExternalSharingService when it isn't there, which it never is yet: mosey_server only starts here.
  # Play services then finds no AirDrop provider. Enable it again now that the service is registered.
  pm enable --user 0 com.google.android.mosey/.ExternalSharingService >/dev/null 2>&1 &&
    log "airdrop: Mosey's sharing service enabled" || log "airdrop: warning: could not enable Mosey's sharing service"
  mosey_keep_mounts
  # mosey_hop_flag: not called until its override reaches Mosey (see the function)
}
# airdrop_gms: Play services' Nearby flags and AirDrop receive allowlist (gms_job, next to air_job: neither needs the
# other's work before the framework restart that ends the apply)
airdrop_gms() {
  # v1.8.15-airdropfix moved Mosey's own flag snapshots aside (*.pb.s23off). Play services never rebuilds
  # them and Mosey then runs on its defaults, so put them back, before gms_flags stops Play services.
  ns=0; for f in $(mosey_newstore .s23off); do s23off_back "$f" && ns=$((ns + 1)); done
  [ $ns = 0 ] || { am force-stop com.google.android.mosey; log "airdrop: put back $ns Mosey flag snapshot(s) an earlier version had moved aside"; }
  # A quick apply (quick_plan) with no framework restart makes the same check, database and live config files, but
  # doesn't read the phone's own allowlist out of the core config again (the slow part): it compares the database
  # with the list the check built at an earlier apply in this boot (QK_ALLOW, kept in the record). Nothing since has
  # restarted Play services, which is when the core config can bring new entries.
  # Play services restarts once at the end of the apply either way (GMS_RESTART: with the framework, or on its own
  # when there is no framework restart, once every job is through): it has to come back after Mosey's sharing service
  # was enabled (airdrop_post), and "apply again" is the advice when a share doesn't reach Mosey. ($restart is the parent's guess when this runs as
  # a job, see apply_jobs: 1, so the quick path below only runs when no restart was owed by then.)
  if quick airdrop && [ $restart = 0 ] && gms_settled quick; then
    GMS_RESTART=1; qk_ok airdrop
    log "airdrop: Play services Nearby flags and AirDrop receive allowlist already in place ($total of $total overrides, $gs_n of $gs_n live config copies; the allowlist as built at an earlier apply in this boot)"
  elif gms_settled; then
    GMS_RESTART=1; qk_ok airdrop
    log "airdrop: Play services Nearby flags and AirDrop receive allowlist already in place ($total of $total overrides, $gs_n of $gs_n live config copies)"
  else
    gms_write
  fi
}

# --- bytes for the allowlist flag: protobuf field 1 (string), repeated; built with printf octal escapes ---
pb_oct() { printf "\\$(printf '%03o' $1)"; }
pb_varint() { n=$1; while [ $n -ge 128 ]; do pb_oct $(( (n & 127) | 128 )); n=$((n >> 7)); done; pb_oct $n; }
bcast_value() { for a in $BCAST_ACTIONS; do pb_oct 10; pb_varint ${#a}; printf '%s' "$a"; done; }
# one Flag entry (name + bytes value) as the snapshot's repeated field 5
bcast_entry() {
  v=$1; inner=$W/inner.bin
  { pb_oct 10; pb_varint ${#BCAST_FLAG}; printf '%s' "$BCAST_FLAG"; pb_oct 50; pb_varint $(wc -c < $v); cat $v; } > $inner
  { pb_oct 42; pb_varint $(wc -c < $inner); cat $inner; }
}

# Where the broadcast guard reads BCAST_FLAG from. Play services builds config package com.google.android.gms as
# direct-boot aware (kavc: hmpu.c()/d() set), so its snapshot lives in DEVICE-PROTECTED storage (/data/user_de/0),
# not in /data/data. The /data/data copy normally doesn't exist, which is why only patching that path never took
# effect (v1.8.10: "no Play services config file yet" while Dqjx.c kept crashing). Patch whichever copies exist.
BCAST_SNAPS="/data/user_de/0/com.google.android.gms/files/phenotype/shared/com.google.android.gms.pb /data/data/com.google.android.gms/files/phenotype/shared/com.google.android.gms.pb"
# The two snapshot walkers below share this awk start. The file's bytes go into the array b (od's hex pairs,
# turned into numbers by the table H), so reading one costs the same wherever it is: with the file as one hex
# string, each substr() walked the string again and a 170 KB snapshot took a minute. byte() past the end of the
# file gives what the hex string gave there (it depends on the awk), so a cut-off file is read as before.
# fb: the flag name's bytes as hex pairs (pb_hex); isname(p, l): the l bytes at p, as far as the file goes, are it.
PB_AWK='
  function byte(k) { return k < n ? b[k] : oob }
  function varint(   v, m, c) { v = 0; m = 1
    while (i < n) { c = byte(i); i++; v += (c % 128) * m; m *= 128; if (c < 128) break }
    return v }
  function isname(p, l,   k) { if (p + l > n) l = n - p; if (l != nf) return 0
    for (k = 1; k <= nf; k++) if (b[p + k - 1] != F[k]) return 0
    return 1 }
  BEGIN { for (j = 0; j < 256; j++) H[sprintf("%02x", j)] = j
    nf = split(fb, F, " "); for (j = 1; j <= nf; j++) F[j] = H[F[j]]
    oob = (index("0123456789abcdef", "") - 1) * 17 }
  { for (j = 1; j <= NF; j++) b[n++] = H[$j] }'
pb_hex() { printf '%s' "$1" | od -An -v -tx1 | tr -s ' \n' ' '; }
# bcast_stock FILE: the actions already in FILE's entry for BCAST_FLAG, one per line (none if it has no entry).
# Snapshot entries are field 5 {1: name, other length-delimited field: value}; the value is repeated field 1 strings.
bcast_stock() {
  od -An -v -tx1 "$1" | awk -v fb="$(pb_hex "$BCAST_FLAG")" "$PB_AWK"'
    function str(p, l,   s, k, z, o) { s = ""; z = p + l
      for (k = p; k < z && k < n; k++) s = s sprintf("%c", b[k])
      if (k < z && (o = sprintf("%c", oob)) != "") for (; k < z; k++) s = s o
      return s }
    END { i = 0
      while (i < n) {
        key = varint(); wt = key % 8; fn = int(key / 8)
        if (wt == 0) varint()
        else if (wt == 1) i += 8
        else if (wt == 5) i += 4
        else if (wt == 2) { len = varint(); p = i; e = p + len
          if (fn == 5) { np = -1; val = -1; vl = 0
            while (i < e) {
              if (i >= n) exit   # an entry cut off by the end of the file (this loop never ended on one before)
              k2 = varint(); w2 = k2 % 8
              if (w2 == 0) varint()
              else if (w2 == 1) i += 8
              else if (w2 == 5) i += 4
              else if (w2 == 2) { l2 = varint(); if (int(k2 / 8) == 1) { np = i; nl = l2 } else if (val < 0) { val = i; vl = l2 }; i += l2 }
              else break }
            if (np >= 0 && isname(np, nl) && val >= 0) { i = val; e2 = val + vl
              while (i < e2) { k3 = varint(); if (k3 % 8 != 2) break; l3 = varint(); if (int(k3 / 8) == 1) print str(i, l3); i += l3 }
              exit } }
          i = e }
        else exit
      } }'
}
# Remove every top-level snapshot entry (field 5) whose flag name is BCAST_FLAG from file $1, in place.
# A stale entry must go before the new one is appended: two entries with one name break the reader's map.
# One pass lists the entries as "start end", the last one first, so cutting one doesn't move those still to
# cut (8 at most, as when every cut read the file again).
pb_drop_flag() {
  pd_f=$1
  pd_r=$(od -An -v -tx1 "$pd_f" | awk -v fb="$(pb_hex "${2:-$BCAST_FLAG}")" "$PB_AWK"'
    END { i = 0; m = 0
      while (i < n && m < 8) {
        st = i; key = varint(); wt = key % 8; fn = int(key / 8)
        if (wt == 0) varint()
        else if (wt == 1) i += 8
        else if (wt == 5) i += 4
        else if (wt == 2) { len = varint(); p = i; i += len
          if (fn == 5 && byte(p) == 10) { q = p + 1; save = i; i = q; nl = varint(); nstart = i; i = save
            if (nl == nf && isname(nstart, nl)) { m++; s[m] = st; e[m] = (i > n ? n : i) } } }
        else break
      }
      for (k = m; k >= 1; k--) print s[k], e[k] }')
  set -- $pd_r
  while [ $# -ge 2 ]; do
    head -c $1 "$pd_f" > "$pd_f.a" && tail -c +$(($2 + 1)) "$pd_f" > "$pd_f.b" && cat "$pd_f.a" "$pd_f.b" > "$pd_f" || break
    shift 2
  done
  rm -f "$pd_f.a" "$pd_f.b"
}

# bcast_build FILE: the allowlist to set, as the flag's value in FILE and in hex in $hex ($BCAST_ACTIONS: the
# phone's own list, from the live snapshot, plus the Nearby actions, so entries Google adds are kept)
bcast_build() {
  stock=""; for SN in $BCAST_SNAPS; do [ -f $SN ] && stock="$stock $(bcast_stock $SN | grep -E '^[A-Za-z0-9_.]+$' | tr '\n' ' ')"; done
  [ -n "$(echo $stock)" ] || stock=$BCAST_STOCK
  BCAST_ACTIONS=$(printf '%s\n' $stock $BCAST_NEARBY | awk 'NF && !s[$0]++' | tr '\n' ' ')
  bcast_value > "$1"
  hex=$(od -An -v -tx1 "$1" | tr -d ' \n')
}
# Play services' broadcast guard (see BCAST_FLAG): override its allowlist so an incoming AirDrop share's
# TRANSFER_UPDATE no longer crashes Play services. Edits a copy of the database, like gms_flags.

# Mosey's own flag 45768305 (config mosey_app_android#com.google.android.mosey, Mosey 1.0.980159239+): when on,
# Mosey asks mosey_server whether the Wi-Fi chip can hop between the AirDrop channel and the router's, and if
# so it keeps Wi-Fi connected instead of "Disconnect Wi-Fi because STA and mosey are running on the same band"
# (issue #42). The S23's daemon reports hw_channel_hopping_supported: Some(true). Mosey reads its flags only from
# Play services' newer store, which can't be patched (names hashed), so the override goes in the database only.
# Don't move Mosey's snapshots aside: Play services never rebuilds them, and Mosey then logs "Unable to retrieve
# flag snapshot ... using defaults" and runs with every flag at its default (seen 2026-11-28, Mosey 1.0.980159239).
# The override is not in effect yet (5 GHz still disconnects), so airdrop_post doesn't call this; kept for the
# follow-up. Older Mosey builds ignore the flag.
MOSEY_CFG='mosey_app_android#com.google.android.mosey'; MOSEY_HOP=45768305
mosey_newstore() {
  grep -rlaF " $MOSEY_CFG " --include="*.pb$1" /data/data/com.google.android.gms/app_phenotype_shared \
    /data/user_de/0/com.google.android.gms/app_phenotype_shared 2>/dev/null |
    while read -r f; do
      [ "$(head -c 120 "$f" | grep -aoE ' [A-Za-z0-9_.#]+ -?[0-9]+' | head -1 | cut -d' ' -f2)" = "$MOSEY_CFG" ] && echo "$f"
    done
}
# A snapshot the module moved aside is <file>.pb.s23off, next to where it was (gms_flags and gms_bcast_flag
# do it to the newer store's Nearby and core snapshots; v1.8.15-airdropfix did it to Mosey's).
# s23off_back FILE.s23off: put it back, unless Play services has made a new one since: then the old copy goes.
# 0 = put back.
s23off_back() { if [ -e "${1%.s23off}" ]; then rm -f "$1"; return 1; fi; mv "$1" "${1%.s23off}"; }
# every moved-aside snapshot back (unflag, cleanup): nothing of the module's stays in Play services' storage
s23off_all() {
  for f in $(find /data/data/com.google.android.gms/app_phenotype_shared /data/user_de/0/com.google.android.gms/app_phenotype_shared \
    -name '*.pb.s23off' 2>/dev/null); do s23off_back "$f"; done
  return 0
}
mosey_hop_flag() {
  G=/data/data/com.google.android.gms; DB=$G/databases/phenotype.db; SQ=$AIR/sqlite3; W=$R/gms3; rm -rf $W; mkdir -p $W
  [ -f $DB ] || return
  am force-stop com.google.android.gms
  cp $DB $W/p.db; [ -f $DB-wal ] && cp $DB-wal $W/p.db-wal
  id=$($SQ $W/p.db "select config_package_id from config_packages where name='$MOSEY_CFG'")
  [ -n "$id" ] || { log "airdrop: Play services has no Mosey config yet; Wi-Fi channel hopping not set (open Quick Share once, then apply again)"; rm -rf $W; return; }
  ok=$($SQ $W/p.db "PRAGMA integrity_check;
    INSERT OR IGNORE INTO flag_overrides (config_package_id, account_id, name, value, type, source) VALUES ($id, 0, '$MOSEY_HOP', 1, 2, 0);
    INSERT OR IGNORE INTO experiment_states_to_overrides (experiment_state_id, override_id)
      SELECT s.experiment_state_id, o.override_id FROM experiment_states s, flag_overrides o
      WHERE s.config_package_id=$id AND o.config_package_id=$id AND o.name='$MOSEY_HOP';
    PRAGMA wal_checkpoint(TRUNCATE);" | head -1)
  [ "$ok" = ok ] || { log "airdrop: Play services database check failed ($ok); Wi-Fi channel hopping not set"; rm -rf $W; return; }
  am force-stop com.google.android.gms; am force-stop com.google.android.mosey
  cat $W/p.db > $DB && rm -f $DB-wal $DB-shm; sync
  log "airdrop: Mosey Wi-Fi channel hopping override set in Play services' database (not in effect yet)"
  rm -rf $W
}

# wearretry: when a Wear OS watch (Galaxy Watch) drops off Bluetooth, Samsung's watch plugin sets Play
# services' retry strategy for it to OFF, but Play services overrides OFF to LOW_POWER unless its flag
# enable_off_retry_strategy (config com.google.android.gms.wearable) is on. Each plugin call also resets the
# retry backoff, so a watch that keeps coming and going, or answers without its Wear service (after a
# restart, before it's unlocked), gets retried every few seconds all night, with a wakelock each time.
# The flag lets OFF stay OFF; the plugin sets LOW_LATENCY again when the watch is back. Untested on a real
# disconnect. Needs the airdrop download's sqlite3; edits a copy of the database, like gms_flags.
WR_FLAG=enable_off_retry_strategy; WR_CFG=com.google.android.gms.wearable
WR_SNAP=/data/data/com.google.android.gms/files/phenotype/shared/$WR_CFG.pb
wr_live() { [ -f $WR_SNAP ] && grep -qF $WR_FLAG $WR_SNAP; }
# the flag's entry for the live config: field 5 {name, boolean true}
wr_entry() { printf "\\052\\$(printf '%03o' $(( ${#WR_FLAG} + 4 )))\\012\\$(printf '%03o' ${#WR_FLAG})%s\\030\\001" $WR_FLAG; }
wr_key() { echo "${gms:-0} $WR_FLAG"; }
# wr_settled: "wr_set on" would change nothing (see gms_settled; WR_MARK is its mark). Needs $DB and $SQ.
# wr_snap_ok, its first half: the live config. Cutting the entry out and appending it again leaves the same bytes.
wr_snap_ok() {
  ws_w=$R/gmsq; [ -f $WR_SNAP ] || return 1
  rm -rf $ws_w; mkdir -p $ws_w
  cp $WR_SNAP $ws_w/s.pb && pb_drop_flag $ws_w/s.pb $WR_FLAG && wr_entry >> $ws_w/s.pb && cmp -s $ws_w/s.pb $WR_SNAP
  ws_r=$?; rm -rf $ws_w; return $ws_r
}
wr_settled() {
  ws_w=$R/gmsq
  [ -f $WR_MARK ] && [ "$(cat $WR_MARK)" = "$(wr_key)" ] && wr_snap_ok || return 1
  rm -rf $ws_w; mkdir -p $ws_w
  # the database: one override row, on, linked from every experiment state
  db_copy $DB $ws_w || { rm -rf $ws_w; return 1; }
  ws_id=$($SQ $ws_w/p.db "select config_package_id from config_packages where name='$WR_CFG'" 2>/dev/null)
  [ -n "$ws_id" ] || { rm -rf $ws_w; return 1; }
  ws_o=$($SQ $ws_w/p.db "PRAGMA integrity_check;
    INSERT OR IGNORE INTO experiment_states_to_overrides (experiment_state_id, override_id)
      SELECT s.experiment_state_id, o.override_id FROM experiment_states s, flag_overrides o
      WHERE s.config_package_id=$ws_id AND o.config_package_id=$ws_id AND o.name='$WR_FLAG';
    SELECT 'changed', total_changes();
    SELECT 'row', count(*), sum(value = 1 AND type = 2) FROM flag_overrides
      WHERE config_package_id=$ws_id AND account_id=0 AND name='$WR_FLAG';" 2>/dev/null | tr '\n' ' ')
  rm -rf $ws_w
  [ "$ws_o" = "ok changed|0 row|1|1 " ]
}
wr_set() {   # wr_set on|off
  G=/data/data/com.google.android.gms; DB=$G/databases/phenotype.db; SQ=$AIR/sqlite3; W=$R/gmsw
  [ -x $SQ ] || { log "wearretry: needs the AirDrop download (its sqlite3); pick AirDrop and apply again"; return 1; }
  if [ ! -f $DB ]; then
    # locked at boot: the override the last apply wrote is in Play services' database and stays in effect,
    # so it counts as on when that apply left it on (WR_MARK), as airdrop's flags do
    if [ "${S23T_BOOT:-0}" = 1 ] && [ $1 = on ] && [ -f $WR_MARK ]; then
      log "wearretry: Play services storage is locked until first unlock; the flag from the earlier run stays on"; return 0
    elif [ "${S23T_BOOT:-0}" = 1 ]; then log "wearretry: Play services storage is locked until first unlock; the flag from the earlier run stays"
    else log "wearretry: Play services database not found; not changed"; fi
    return 1
  fi
  if [ $1 = on ] && wr_settled; then
    # nothing to write. An apply from the module page still restarts Play services once, unless the AirDrop
    # step just did; the apply at boot leaves it running
    [ "${S23T_BOOT:-0}" = 1 ] || GMS_RESTART=1
    return 0
  fi
  rm -f $WR_MARK
  rm -rf $W; mkdir -p $W; am force-stop com.google.android.gms; GMS_RESTART=1
  cp $DB $W/p.db; [ -f $DB-wal ] && cp $DB-wal $W/p.db-wal
  id=$($SQ $W/p.db "select config_package_id from config_packages where name='$WR_CFG'")
  [ -n "$id" ] || { log "wearretry: Play services has no Wear OS config yet (no watch paired); not changed"; rm -rf $W; return 1; }
  sql="PRAGMA integrity_check;
    DELETE FROM experiment_states_to_overrides WHERE override_id IN (SELECT override_id FROM flag_overrides WHERE config_package_id=$id AND account_id=0 AND name='$WR_FLAG');
    DELETE FROM flag_overrides WHERE config_package_id=$id AND account_id=0 AND name='$WR_FLAG';"
  [ $1 = on ] && sql="$sql INSERT INTO flag_overrides (config_package_id, account_id, name, value, type, source) VALUES ($id, 0, '$WR_FLAG', 1, 2, 0);
    INSERT OR IGNORE INTO experiment_states_to_overrides (experiment_state_id, override_id)
      SELECT s.experiment_state_id, o.override_id FROM experiment_states s, flag_overrides o
      WHERE s.config_package_id=$id AND o.config_package_id=$id AND o.name='$WR_FLAG';"
  ok=$($SQ $W/p.db "$sql PRAGMA wal_checkpoint(TRUNCATE);" | head -1)
  [ "$ok" = ok ] || { log "wearretry: Play services database check failed ($ok); not changed"; rm -rf $W; return 1; }
  am force-stop com.google.android.gms
  cat $W/p.db > $DB && rm -f $DB-wal $DB-shm; sync    # cat keeps the file's owner and SELinux label
  # the live config, so it applies now: cut out any entry for the flag, then (on) append a field-5 entry
  # (name, boolean true)
  if [ -f $WR_SNAP ]; then
    cp $WR_SNAP $W/s.pb && pb_drop_flag $W/s.pb $WR_FLAG &&
      { [ $1 = off ] || wr_entry >> $W/s.pb; } &&
      cat $W/s.pb > $WR_SNAP
  fi
  rm -rf $W   # Play services starts again with the files final at the end of the apply (GMS_RESTART)
  # written and in the live config: the next apply only checks it (wr_settled)
  [ $1 = on ] && wr_live && wr_key > $WR_MARK
  return 0
}

# KernelSU Next's kernel_umount strips module mounts from every app without root, so Mosey's process
# sees the empty placeholder MoseyApp.apk under the overlay ("Failed to find magic") and crashes when
# Play services binds it; Quick Share then says it stopped. Keep the mounts for Mosey only.
mosey_keep_mounts() {
  K=/data/adb/ksud
  $K profile get com.google.android.mosey >/dev/null 2>&1 || return 0   # not KernelSU Next
  $K profile get com.google.android.mosey | grep -q '"umount_modules": false' && return 0
  uid=$(pm list packages -U com.google.android.mosey | sed -n 's/.*uid:\([0-9]*\).*/\1/p' | head -n 1)
  [ -n "$uid" ] || { log "airdrop: warning: Mosey's uid not found; KernelSU may hide its mounts"; return 0; }
  printf '{"key":"com.google.android.mosey","uid":%s,"allow_su":false,"non_root":{"use_default":false,"umount_modules":false}}' $uid |
    $K profile set - >/dev/null 2>&1 && log "airdrop: KernelSU keeps the module's mounts for Mosey (Umount modules off)" ||
    log "airdrop: warning: could not turn off KernelSU's Umount modules for Mosey"
}

# nearby_sql ID: the statements that add the Nearby overrides to config package ID, in $sql (after an integrity
# check; also sets $in_list and $total). gms_flags runs them for real, gms_settled on a throwaway copy.
nearby_sql() {
  in_list=""; total=0; sql="PRAGMA integrity_check;"
  for f in $NEARBY_FLAGS; do
    in_list="${in_list:+$in_list, }'$f'"
    total=$((total + 1))
    sql="$sql INSERT OR IGNORE INTO flag_overrides (config_package_id, account_id, name, value, type, source) VALUES ($1, 0, '$f', 1, 2, 0);"
  done
  sql="$sql INSERT OR IGNORE INTO experiment_states_to_overrides (experiment_state_id, override_id)
    SELECT s.experiment_state_id, o.override_id FROM experiment_states s, flag_overrides o
    WHERE s.config_package_id=$1 AND o.config_package_id=$1 AND o.name IN ($in_list);"
}
# An apply used to stop Play services 5 times (8 with wearretry) and write its database and config files again
# even when they already held everything, at every boot too. gms_settled (airdrop) and wr_settled (wearretry)
# say when a write would change nothing: they run the write's own statements on a throwaway copy of the
# database and its own edits on copies of the live config files, and compare. They only look. And they count
# only while the mark from the last real write is there: that write was followed by a Play services restart,
# and was still in place after it (per Play services version and flag list). Then nothing is written, and Play
# services restarts once.
GMS_MARK=$V/gms-airdrop.ok; WR_MARK=$V/gms-wearretry.ok
# db_copy DB DIR: DB and its journal copied to DIR/p.db for such a look, with Play services running. Fails when
# either file's size or change time is not the same after the copy as before: it was being written.
db_copy() {
  dc_k=$(stat -c '%s %y' "$1" "$1-wal" 2>/dev/null)
  cp "$1" "$2/p.db" && { [ ! -f "$1-wal" ] || cp "$1-wal" "$2/p.db-wal"; } || return 1
  [ -n "$dc_k" ] && [ "$(stat -c '%s %y' "$1" "$1-wal" 2>/dev/null)" = "$dc_k" ]
}
gms_key() { echo "${gms:-0} $NEARBY_FLAGS $BCAST_FLAG $BCAST_NEARBY"; }
# gms_live, gms_settled's first half: Play services' live config files (what Nearby and the broadcast guard read)
# hold what gms_flags and gms_bcast_flag put there.
# nearby_pb FILE: every NEARBY_FLAGS flag set to true in FILE (a copy of the live Nearby config), as gms_write
# writes it. The airdrop download's pbflag only takes numeric flag names: a named one is appended as a protobuf
# field-5 boolean entry when the file doesn't have it yet. 1 when a flag can't be set. gms_live used to call pbflag
# alone, which refused the named flag, so Play services never counted as settled and every apply wrote its
# database again (two force-stops of Play services, a few seconds).
nearby_pb() {
  for np_f in $NEARBY_FLAGS; do
    $AIR/pbflag $1 $1.next "$np_f" 1 >/dev/null 2>&1 && { mv $1.next $1; continue; }
    rm -f $1.next
    case "$np_f" in *[!0-9]*) ;; *) return 1 ;; esac
    grep -qF "$np_f" $1 && continue
    np_l=${#np_f}; np_e=$((np_l + 4)); [ $np_e -lt 128 ] || return 1
    printf "\\$(printf '%03o' 42)\\$(printf '%03o' $np_e)\\$(printf '%03o' 10)\\$(printf '%03o' $np_l)%s\\030\\001" "$np_f" >> $1
  done
}
gms_live() {
  gs_g=/data/data/com.google.android.gms; gs_w=$R/gmsq
  gs_snap=$gs_g/files/phenotype/shared/com.google.android.gms.nearby.pb
  [ -f $gs_snap ] && [ -x $AIR/pbflag ] || return 1
  # every live copy of the core config has the allowlist (gms_bcast_flag leaves such a copy alone)
  gs_n=0; for gs_f in $BCAST_SNAPS; do
    [ -f $gs_f ] || continue; gs_n=$((gs_n + 1))
    grep -qF "$BCAST_FLAG" $gs_f && grep -qF "nearby.sharing.TRANSFER_UPDATE" $gs_f || return 1
  done
  [ $gs_n -gt 0 ] || return 1
  # no newer-store snapshot that would have to move aside
  # (only those written since GMS_MARK: the apply that wrote it had moved every older one aside)
  [ -z "$(nearby_newstore $GMS_MARK)" ] && [ -z "$(gms_newstore $GMS_MARK)" ] || return 1
  rm -rf $gs_w; mkdir -p $gs_w
  # the live Nearby config: setting the flags again leaves the same bytes
  cp $gs_snap $gs_w/s.pb && nearby_pb $gs_w/s.pb && cmp -s $gs_w/s.pb $gs_snap || { rm -rf $gs_w; return 1; }
  rm -rf $gs_w
}
# gms_settled [quick]: quick compares the allowlist row with the list a check built at an earlier apply in this boot
# (QK_ALLOW, from the quick record) instead of building it again from the core config. A pass keeps it in QK_ALLOW.
gms_settled() {
  gs_db=/data/data/com.google.android.gms/databases/phenotype.db
  [ -f $GMS_MARK ] && [ "$(cat $GMS_MARK)" = "$(gms_key)" ] || return 1
  [ -f $gs_db ] && [ -x $AIR/sqlite3 ] && gms_live || return 1
  mkdir -p $gs_w
  # the database: gms_flags' statements change no row, every Nearby override is on, and the allowlist row
  # holds the list gms_bcast_flag would write now, linked from every experiment state
  db_copy $gs_db $gs_w || { rm -rf $gs_w; return 1; }
  gs_nid=$($AIR/sqlite3 $gs_w/p.db "select config_package_id from config_packages where name='com.google.android.gms.nearby'" 2>/dev/null)
  gs_cid=$($AIR/sqlite3 $gs_w/p.db "select config_package_id from config_packages where name='com.google.android.gms'" 2>/dev/null)
  [ -n "$gs_nid" ] && [ -n "$gs_cid" ] || { rm -rf $gs_w; return 1; }
  if [ "${1:-}" = quick ]; then hex=$(qk_get allow); else bcast_build $gs_w/val.bin; fi
  [ -n "$hex" ] || { rm -rf $gs_w; return 1; }
  nearby_sql $gs_nid
  gs_o=$($AIR/sqlite3 $gs_w/p.db "$sql
    INSERT OR IGNORE INTO experiment_states_to_overrides (experiment_state_id, override_id)
      SELECT s.experiment_state_id, o.override_id FROM experiment_states s, flag_overrides o
      WHERE s.config_package_id=$gs_cid AND o.config_package_id=$gs_cid AND o.name='$BCAST_FLAG';
    SELECT 'changed', total_changes();
    SELECT 'nearby', count(*) FROM flag_overrides WHERE config_package_id=$gs_nid AND name IN ($in_list) AND value=1;
    SELECT 'allow', count(*), sum(value = x'$hex' AND type = 5) FROM flag_overrides
      WHERE config_package_id=$gs_cid AND account_id=0 AND name='$BCAST_FLAG';" 2>/dev/null | tr '\n' ' ')
  rm -rf $gs_w
  [ "$gs_o" = "ok changed|0 nearby|$total allow|1|1 " ] && QK_ALLOW=$hex
}
# Play services only binds Mosey when server-side Nearby flags are on. Add them as local
# overrides (account 0 = the device) and patch the current flag snapshot so they apply right away.
# gms_write: Play services' Nearby flags and AirDrop receive allowlist, in one go. It replaces gms_flags and
# gms_bcast_flag, which together stopped Play services five times, copied and wrote its database twice and waited
# 4 s to see the list survive a restart: ~20 s at every apply, because Play services makes its newer Nearby snapshot
# again each time it starts (so gms_settled never holds after a restart). Now: one stop, one copy of the database
# with every override in one sqlite run, written back, then the live config files. Play services is left to the
# framework restart that ends the apply, which starts every Play services process again after the files are final
# (the reason for the old wait: a process started between the database and the snapshot writes kept the old list);
# with no framework restart the apply stops it once at the end (GMS_RESTART). ~1.5 s on the S918W.
gms_write() {
  G=/data/data/com.google.android.gms; DB=$G/databases/phenotype.db
  SNAP=$G/files/phenotype/shared/com.google.android.gms.nearby.pb
  SQ=$AIR/sqlite3; W=$R/gms; rm -rf $W; mkdir -p $W $V/backup
  if [ ! -f $DB ]; then
    # Before the first unlock after a boot, app storage is still encrypted. The overrides set on an
    # earlier run are stored in Play services' database and stay in effect, so nothing is lost.
    if [ "${S23T_BOOT:-0}" = 1 ]; then log "airdrop: Play services storage is locked until first unlock; flags from the earlier run stay on"
    else log "airdrop: Play services database not found; flags not set"; fi
    return
  fi
  rm -f $GMS_MARK
  bcast_build $W/val.bin   # hex: the allowlist's value
  # keep what Play services had for the flag (issue #41): the report shows it, so the list's format can be checked
  for SN in $BCAST_SNAPS; do [ -f $SN ] && [ ! -f $V/backup/bcast_stock_snap.pb ] && ! grep -qF nearby.sharing.TRANSFER_UPDATE $SN && cp $SN $V/backup/bcast_stock_snap.pb; done
  # edit a copy (opening the live WAL database as root would leave root-owned -wal/-shm files)
  am force-stop com.google.android.gms; GMS_RESTART=1
  cp $DB $W/p.db; [ -f $DB-wal ] && cp $DB-wal $W/p.db-wal
  [ -f $V/backup/phenotype.db ] || cp $W/p.db* $V/backup/ 2>/dev/null
  [ -f $V/backup/bcast_db.txt ] || $SQ $W/p.db "select 'flag-tables', group_concat(name) from sqlite_master where type='table'" > $V/backup/bcast_db.txt 2>&1
  id=$($SQ $W/p.db "select config_package_id from config_packages where name='com.google.android.gms.nearby'")
  cid=$($SQ $W/p.db "select config_package_id from config_packages where name='com.google.android.gms'")
  [ -n "$id" ] || { log "airdrop: Play services has no Nearby config yet; open Quick Share once and run again"; rm -rf $W; return; }
  nearby_sql $id
  if [ -n "$cid" ] && [ -n "$hex" ]; then
    sql="$sql
    DELETE FROM experiment_states_to_overrides WHERE override_id IN (SELECT override_id FROM flag_overrides WHERE config_package_id=$cid AND account_id=0 AND name='$BCAST_FLAG');
    DELETE FROM flag_overrides WHERE config_package_id=$cid AND account_id=0 AND name='$BCAST_FLAG';
    INSERT INTO flag_overrides (config_package_id, account_id, name, value, type, source) VALUES ($cid, 0, '$BCAST_FLAG', x'$hex', 5, 0);
    INSERT OR IGNORE INTO experiment_states_to_overrides (experiment_state_id, override_id)
      SELECT s.experiment_state_id, o.override_id FROM experiment_states s, flag_overrides o
      WHERE s.config_package_id=$cid AND o.config_package_id=$cid AND o.name='$BCAST_FLAG';"
  elif [ -z "$cid" ]; then log "airdrop: Play services has no core config yet; AirDrop receive allowlist not set"
  else log "airdrop: could not build the AirDrop receive allowlist"; fi
  r=$($SQ $W/p.db "$sql
    PRAGMA wal_checkpoint(TRUNCATE);
    SELECT 'nearby', count(*) FROM flag_overrides WHERE config_package_id=$id AND name IN ($in_list) AND value=1;" | tr '\n' ' ')
  case "$r" in "ok "*"nearby|"*) ;; *) log "airdrop: Play services database check failed (${r:-no answer}); flags not set"; rm -rf $W; return ;; esac
  n=${r##*nearby\|}; n=${n%% *}   # (mksh needs the | quoted in a pattern)
  am force-stop com.google.android.gms
  cat $W/p.db > $DB && rm -f $DB-wal $DB-shm    # cat keeps the file's owner and SELinux label
  if [ -f $SNAP ]; then
    cp $SNAP $W/s.pb; pb_ok=1
    nearby_pb $W/s.pb || pb_ok=0
    [ $pb_ok = 1 ] && cat $W/s.pb > $SNAP
  fi
  # move the newer stores' snapshots aside so Play services falls back to the patched ones
  ns=0; for f in $(nearby_newstore); do
    [ -f $V/backup/nearby-newstore.pb ] || cp -p "$f" $V/backup/nearby-newstore.pb
    mv -f "$f" "$f.s23off" && ns=$((ns + 1))
  done
  [ $ns = 0 ] || log "airdrop: moved Play services' newer Nearby snapshot aside ($ns file), so the flags apply"
  # the allowlist in the live core config files, so it applies without waiting for Play services to rebuild them.
  # An existing entry for the flag (the server's stock list) is cut out first: a duplicate name breaks the reader.
  bc_ok=0
  if [ -n "$cid" ] && [ -n "$hex" ]; then
    for SN in $BCAST_SNAPS; do
      [ -f $SN ] || continue
      if grep -qF "$BCAST_FLAG" $SN && grep -qF "nearby.sharing.TRANSFER_UPDATE" $SN; then bc_ok=1; continue; fi
      cp $SN $W/s2.pb && pb_drop_flag $W/s2.pb && bcast_entry $W/val.bin >> $W/s2.pb && cat $W/s2.pb > $SN && bc_ok=1 ||
        log "airdrop: warning: could not patch $SN"
    done
    [ $bc_ok = 1 ] || log "airdrop: AirDrop receive allowlist is in the database; Play services has no live config file for it yet (looked in $BCAST_SNAPS)"
    ns=0; for f in $(gms_newstore); do
      [ -f $V/backup/core-newstore.pb ] || cp -p "$f" $V/backup/core-newstore.pb
      mv -f "$f" "$f.s23off" && ns=$((ns + 1))
    done
    [ $ns = 0 ] || log "airdrop: moved Play services' newer core snapshot aside ($ns file), so the AirDrop receive allowlist applies"
  fi
  sync
  log "airdrop: Play services Nearby flags on ($n of $total overrides present)$([ $bc_ok = 1 ] && echo "; AirDrop receive allowlist on (Play services' broadcast guard lets Nearby's transfer updates through)"); Play services restarts at the end of the apply"
  # every override in, the live config files written: from here on an apply only checks them (gms_settled) until
  # something changes
  if [ "$n" = $total ] && [ "${pb_ok:-0}" = 1 ] && cmp -s $W/s.pb $SNAP && [ $bc_ok = 1 ]; then
    gms_key > $GMS_MARK; QK_ALLOW=$hex; qk_ok airdrop
  fi
  rm -rf $W
}

# ---------- Samsung feature flags (battery, features, display, logvideo) ----------
# ff_tags: tags turned on (TRUE), added if the stock file lacks them or set TRUE if it has them as FALSE.
# ff_set TAG VALUE: set a tag to a value, replacing the stock one (values may contain spaces).
ff_tags=""; ff_kv=""
ff_set() { case "$2" in *'&'*|*'
'*) fail "ff_set $1: value has & or a newline" ;; esac; ff_kv="$ff_kv$1=$2
"; }
ff_apply() {
  [ -z "$ff_tags" ] && [ -z "$ff_kv" ] && return 1
  mkdir -p $R
  # Made from the phone's own file each time. It used to take the bound copy off to read that file, so every
  # apply changed the mount and had to restart the framework. With a copy of the phone's file (keep_stock) the
  # bound one stays on while the new one is made, and stays for good when the two are the same to the byte.
  if ! keep_stock $FF floating_feature.xml; then
    owe "feature flags"; umount $FF; keep_stock $FF floating_feature.xml || STOCK=$FF
  fi
  ffs=$STOCK
  for t in $ff_tags; do grep -q "<SEC_FLOATING_FEATURE_$t>TRUE<" $ffs || ff_set $t TRUE; done
  printf '%s' "$ff_kv" > $R/ff.kv
  # the stock values of the keys in ff.kv, in its order, in one pass (a grep and a sed for each took ~1 s)
  o=$(awk -v kvf=$R/ff.kv '
    BEGIN { while ((getline l < kvf) > 0) { i = index(l, "="); ord[++n] = i ? substr(l, 1, i - 1) : l } }
    { s = $0; while (match(s, /<SEC_FLOATING_FEATURE_[A-Za-z0-9_]+>[^<]*/)) {
        t = substr(s, RSTART + 22, RLENGTH - 22); j = index(t, ">"); k = substr(t, 1, j - 1)
        if (!(k in got)) got[k] = substr(t, j + 1)
        s = substr(s, RSTART + RLENGTH) } }
    END { for (i = 1; i <= n; i++) if (ord[i] in got) printf "%s=%s ", ord[i], got[ord[i]] }' $ffs)
  [ -n "$o" ] && log "feature flags: stock values $o"
  # replace the values of tags the file has; add the rest before the closing tag
  awk -v kvf=$R/ff.kv '
    BEGIN { while ((getline l < kvf) > 0) { i = index(l, "="); k = substr(l, 1, i - 1); val[k] = substr(l, i + 1); ord[++n] = k } }
    match($0, /<SEC_FLOATING_FEATURE_[A-Z0-9_]+>/) { k = substr($0, RSTART + 22, RLENGTH - 23)
      if (k in val) { $0 = substr($0, 1, RSTART + RLENGTH - 1) val[k] "</SEC_FLOATING_FEATURE_" k ">"; seen[k] = 1 } }
    /<\/SecFloatingFeatureSet>/ { for (i = 1; i <= n; i++) if (!(ord[i] in seen))
      print "    <SEC_FLOATING_FEATURE_" ord[i] ">" val[ord[i]] "</SEC_FLOATING_FEATURE_" ord[i] ">" }
    { print }' $ffs > $R/ff.new
  grep -q '</SecFloatingFeatureSet>' $R/ff.new || fail "floating_feature edit"
  ff_what=$(printf '%s' "$ff_kv" | cut -d= -f1 | tr '\n' ' ')
  if bound $FF && cmp -s $R/ff.new $FF; then
    rm -f $R/ff.new; log "feature flags already on: $ff_what"; return 0
  fi
  owe "feature flags"
  covered $FF && umount $FF   # not one that's only listed, hidden under a layer: there is nothing on top to take off
  mv $R/ff.new $R/floating_feature.xml; chmod 644 $R/floating_feature.xml
  chcon u:object_r:system_file:s0 $R/floating_feature.xml
  mount --bind $R/floating_feature.xml $FF || fail "floating_feature bind mount"
  log "feature flags on: $ff_what"
}

# Camera settings added on top of the phone's own camera-feature.xml (rebuilt from stock each apply):
#  logvideo: the S24's Log recording in Pro video (the S23's sensor/HAL already records 10-bit
#            Log). Not SUPPORT_PREVIEW_LUT: the LUT preview is drawn by the S24 camera HAL (its
#            LogConverter uniplugin); the S23 HAL has none, and the LUT button crashed the camera.
#  camextras: Super steady's horizontal lock (a third Super steady option; hlock_prep and cam_apply make it level)
#  wideflash: the flash in Photo and the torch in Video on the 0.6x ultrawide, and Camera Assistant's
#             matching wide-flash option. Both are switches in camera-feature.xml; no APK or HAL patch.
#  prowbtint: the Tint slider next to the colour temperature in Pro and Pro video's white balance.
#  zoomrocker: the smooth zoom rocker/slider in the standard Video mode.
#  slowmoaf: tap-to-focus while recording in Slow motion (its Camera Assistant flag is set in apply).
#  extstorage: recording straight to a USB-C SSD/drive, in every video mode (camfeat_apply flips
#              external-storage-support="false" to "true" on the resolution map lines).
#  anamorphic: Camera Assistant's anamorphic lens desqueeze (1.33x / 1.55x / 2.0x).
#  profps: extra Pro video frame rates (4K 25/48/50/100/120, FHD 25/48/50/100, 8K 25 and the
#          21:9 Cinema rates), plus Slow motion 4K120 and FHD120 (slow_motion added to their
#          modes) and the FHD240 entry rebuilt so the resolution list is complete. The 10x tele
#          stays hidden in the Pro modes unless the Camera APK patch is bound (profps).
#          cam24fps (24 fps in standard Video, rear and front) and slowmo4k120 (4K120/FHD120 in
#          Slow motion, FHD240 rebuilt) are folded into this tweak: all three need the same Camera
#          APK patch and camera-feature.xml edit. slowmo4k120's own availability check ran before
#          camfeat_apply added the 4K120 entry, so a boot apply on stock firmware skipped it.
#  uhd60lenses: seamless-zoom-support on the stock BACK 3840X2160_60FPS map, so the 0.6x/1x/3x/10x
#               lens buttons remain available in UHD 60 Video instead of a remosaic-crop fallback.
#               The related feature tags (SUPPORT_SEAMLESS_ZOOM, the three 60 fps lens tags, the tele
#               zoom levels) are already true on the S23 Ultra firmware this tweak applies to.
# Never add SUPPORT_BACK_WIDE_NORMAL_DUAL_PORTRAIT_VIDEO, SUPPORT_BACK_PORTRAIT_VIDEO_TELE_DUAL or
# CAMERA_SUPPORT_SEAMLESS_PORTRAITVIDEO: on the S23 they crash the camera ("Zoom is not supported").
CF_LOG='<local name="SUPPORT_LOG_VIDEO" value="true"/>'
CF_HLOCK='<local name="SUPPORT_SUPER_STEADY_HORIZONTAL_LOCK" value="true"/>'
CF_WIDEFLASH='<local name="SUPPORT_FLASH_IN_WIDE_LENS" value="true"/>'
CF_WIDEFLASH_CA='<local name="SUPPORT_CAMERA_ASSISTANT_WIDE_FLASH_MENU" value="true"/>'
CF_PROWBTINT='<local name="SUPPORT_PRO_WHITE_BALANCE_TINT" value="true"/>'
CF_ZOOMROCKER='<local name="SUPPORT_VIDEO_MODE_ZOOM_ROCKER" value="true"/>'
# camlab (experimental): switches Samsung Camera 17.0.00.43 reads from camera-feature.xml with a default of false
# (e5/f.d1: da/a.l(key, false, ...)), which newer models turn on. Tested on an S918U1 (S918U1UEU8GZIF, 2026-12-01):
#   HYPER_LAPSE_SUPER_STEADY: Hyperlapse gets Super steady (FHD); recorded a valid 1080p HEVC clip.
#   HYPER_LAPSE_NIGHT: Hyperlapse's quick controls get Night hyperlapse (not with Super steady, the app's own rule);
#     recorded a valid UHD HEVC clip (in a lit room, so the night processing itself wasn't judged).
#   CAMERA_ASSISTANT_DOF_ADAPTER: Camera Assistant > DOF adapter correction (flips Pro/Pro video for an external
#     depth-of-field adapter); the page opens, untested with an adapter.
# Dropped after that test (see AGENTS.md, Known dead ends): DUAL_RECORDING_IN_VIDEO_MODE (the camera provider aborts
# in ChiMulticameraBase::CreateUsecaseRequestObjectInputParam), PRO_VIDEO_TELE_LENS_120FPS / _SECOND_TELE_ (3x at
# UHD 120: request errors, "Unknown error occurred"), and DIRECTORS_VIEW_AUTO_TRACKING, CAMERA_ASSISTANT_NIGHT_VIDEO,
# CAMERA_ASSISTANT_AUTO_ZOOM_STYLE (Flex-mode, foldables only) and CAMERA_ASSISTANT_CROP_ZOOM_X10 (no visible change).
# Never on: SUPPORT_DOCUMENT_SCAN_OBJECT_REMOVAL and _CAMERA_ASSISTANT_CAMERA_TIMEOUT are already on for the S23, and
# SUPPORT_SUPER_STEADY_HDR10_RECORDING needs SEM_FIRST_SDK_INT >= 34 (the S23 shipped with 33).
# A name in $CAMLAB_SKIP (one per line, with or without SUPPORT_) is left out.
CAMLAB_KEYS="HYPER_LAPSE_NIGHT HYPER_LAPSE_SUPER_STEADY CAMERA_ASSISTANT_DOF_ADAPTER"
CAMLAB_SKIP=$V/camlab-skip.txt
camlab_lines() {
  for k in $CAMLAB_KEYS; do
    [ -f $CAMLAB_SKIP ] && tr -d '\r' < $CAMLAB_SKIP | grep -qxE "(SUPPORT_)?$k" && continue   # CRLF-safe; no file, no skip
    echo "<local name=\"SUPPORT_$k\" value=\"true\"/>"
  done
}
# the camlab switches the bound camera-feature.xml has on (what is in effect, whatever the skip file says now)
camlab_on() { for k in $CAMLAB_KEYS; do grep -q "name=\"SUPPORT_$k\" value=\"true\"" $CF 2>/dev/null && printf '%s ' $k; done; }
CF_SLOWMOAF='<local name="SUPPORT_SLOW_MOTION_AF_DURING_RECORDING" value="true"/>'
CF_ANAMORPHIC='<local name="SUPPORT_CAMERA_ASSISTANT_ANAMORPHIC_LENS" value="true"/>'
CF_ANAMORPHIC_SCALER='<local name="SUPPORT_CAMERA_ASSISTANT_ANAMORPHIC_LENS_HW_SCALER" value="true"/>'
CF_SM_240FPS='<local name="BACK_CAMCORDER_RESOLUTION_FEATURE_MAP_1920X1080_240FPS" value="true" hdr="true" hdr10="false" snapshot-support="false" snapshot-size="4000x2252" vdis="false" super-vdis="false" effect="false" object-tracking="false" seamless-zoom-support="false" physical-zoom-supported="false" external-storage-support="true" supported-mode="slow_motion"/>'
CF_PROFPS='<local name="BACK_CAMCORDER_RESOLUTION_FEATURE_MAP_3840X2160_25FPS" value="true" hdr="true" hdr10="true" snapshot-support="true" snapshot-size="4000x2252" vdis="true" super-vdis="false" effect="false" object-tracking="true" seamless-zoom-support="true" physical-zoom-supported="false" external-storage-support="true" touch-af="true" supported-mode="pro_video"/>
<local name="BACK_CAMCORDER_RESOLUTION_FEATURE_MAP_3840X2160_48FPS" value="true" hdr="true" hdr10="true" snapshot-support="true" snapshot-size="4000x2252" vdis="true" super-vdis="false" effect="false" object-tracking="true" seamless-zoom-support="false" physical-zoom-supported="true" external-storage-support="true" touch-af="true" supported-mode="pro_video"/>
<local name="BACK_CAMCORDER_RESOLUTION_FEATURE_MAP_3840X2160_50FPS" value="true" hdr="true" hdr10="true" snapshot-support="true" snapshot-size="4000x2252" vdis="true" super-vdis="false" effect="false" object-tracking="true" seamless-zoom-support="false" physical-zoom-supported="true" external-storage-support="true" touch-af="true" supported-mode="pro_video"/>
<local name="BACK_CAMCORDER_RESOLUTION_FEATURE_MAP_1920X1080_25FPS" value="true" hdr="true" hdr10="true" snapshot-support="true" snapshot-size="4000x2252" vdis="true" super-vdis="true" effect="true" object-tracking="true" seamless-zoom-support="true" physical-zoom-supported="false" external-storage-support="true" touch-af="true" supported-mode="pro_video"/>
<local name="BACK_CAMCORDER_RESOLUTION_FEATURE_MAP_1920X1080_48FPS" value="true" hdr="true" hdr10="true" snapshot-support="true" snapshot-size="4000x2252" vdis="true" super-vdis="true" effect="true" object-tracking="true" seamless-zoom-support="true" physical-zoom-supported="false" external-storage-support="true" touch-af="true" supported-mode="pro_video"/>
<local name="BACK_CAMCORDER_RESOLUTION_FEATURE_MAP_1920X1080_50FPS" value="true" hdr="true" hdr10="true" snapshot-support="true" snapshot-size="4000x2252" vdis="true" super-vdis="true" effect="true" object-tracking="true" seamless-zoom-support="true" physical-zoom-supported="false" external-storage-support="true" touch-af="true" supported-mode="pro_video"/>
<local name="BACK_CAMCORDER_RESOLUTION_FEATURE_MAP_1920X1080_100FPS" value="true" hdr="true" hdr10="false" snapshot-support="false" snapshot-size="4000x2252" vdis="false" super-vdis="false" effect="false" object-tracking="false" seamless-zoom-support="false" physical-zoom-supported="false" external-storage-support="true" supported-mode="pro_video"/>
<local name="BACK_CAMCORDER_RESOLUTION_FEATURE_MAP_7680X4320_25FPS" value="true" hdr="true" hdr10="false" snapshot-support="true" snapshot-size="4000x2252" vdis="true" super-vdis="false" effect="false" object-tracking="false" seamless-zoom-support="false" physical-zoom-supported="false" external-storage-support="true" touch-af="true" supported-mode="pro_video"/>
<local name="BACK_CAMCORDER_RESOLUTION_FEATURE_MAP_3840X2160_120FPS" value="true" hdr="true" hdr10="false" snapshot-support="false" snapshot-size="4000x2252" vdis="false" super-vdis="false" effect="false" object-tracking="false" seamless-zoom-support="false" physical-zoom-supported="false" external-storage-support="true" supported-mode="pro_video,slow_motion"/>
<local name="BACK_CAMCORDER_RESOLUTION_FEATURE_MAP_3840X2160_100FPS" value="true" hdr="true" hdr10="false" snapshot-support="false" snapshot-size="4000x2252" vdis="false" super-vdis="false" effect="false" object-tracking="false" seamless-zoom-support="false" physical-zoom-supported="false" external-storage-support="true" supported-mode="pro_video"/>
<local name="BACK_CAMCORDER_RESOLUTION_FEATURE_MAP_3840X1644_25FPS" value="true" hdr="true" hdr10="true" snapshot-support="true" snapshot-size="4000x1716" vdis="true" super-vdis="false" effect="false" object-tracking="true" seamless-zoom-support="true" physical-zoom-supported="false" external-storage-support="true" touch-af="true" supported-mode="pro_video"/>
<local name="BACK_CAMCORDER_RESOLUTION_FEATURE_MAP_3840X1644_48FPS" value="true" hdr="true" hdr10="true" snapshot-support="true" snapshot-size="4000x1716" vdis="true" super-vdis="false" effect="false" object-tracking="true" seamless-zoom-support="false" physical-zoom-supported="true" external-storage-support="true" touch-af="true" supported-mode="pro_video"/>
<local name="BACK_CAMCORDER_RESOLUTION_FEATURE_MAP_3840X1644_50FPS" value="true" hdr="true" hdr10="true" snapshot-support="true" snapshot-size="4000x1716" vdis="true" super-vdis="false" effect="false" object-tracking="true" seamless-zoom-support="false" physical-zoom-supported="true" external-storage-support="true" touch-af="true" supported-mode="pro_video"/>
<local name="BACK_CAMCORDER_RESOLUTION_FEATURE_MAP_3840X1644_100FPS" value="true" hdr="true" hdr10="false" snapshot-support="false" snapshot-size="4000x1716" vdis="false" super-vdis="false" effect="false" object-tracking="false" seamless-zoom-support="false" physical-zoom-supported="false" external-storage-support="true" supported-mode="pro_video"/>
<local name="BACK_CAMCORDER_RESOLUTION_FEATURE_MAP_3840X1644_120FPS" value="true" hdr="true" hdr10="false" snapshot-support="false" snapshot-size="4000x1716" vdis="false" super-vdis="false" effect="false" object-tracking="false" seamless-zoom-support="false" physical-zoom-supported="false" external-storage-support="true" supported-mode="pro_video"/>
<local name="BACK_CAMCORDER_RESOLUTION_FEATURE_MAP_1920X824_25FPS" value="true" hdr="true" hdr10="true" snapshot-support="true" snapshot-size="4000x1716" vdis="true" super-vdis="false" effect="true" object-tracking="true" seamless-zoom-support="true" physical-zoom-supported="false" external-storage-support="true" touch-af="true" supported-mode="pro_video"/>
<local name="BACK_CAMCORDER_RESOLUTION_FEATURE_MAP_1920X824_48FPS" value="true" hdr="true" hdr10="true" snapshot-support="true" snapshot-size="4000x1716" vdis="true" super-vdis="false" effect="true" object-tracking="true" seamless-zoom-support="true" physical-zoom-supported="false" external-storage-support="true" touch-af="true" supported-mode="pro_video"/>
<local name="BACK_CAMCORDER_RESOLUTION_FEATURE_MAP_1920X824_50FPS" value="true" hdr="true" hdr10="true" snapshot-support="true" snapshot-size="4000x1716" vdis="true" super-vdis="false" effect="true" object-tracking="true" seamless-zoom-support="true" physical-zoom-supported="false" external-storage-support="true" touch-af="true" supported-mode="pro_video"/>
<local name="BACK_CAMCORDER_RESOLUTION_FEATURE_MAP_1920X824_100FPS" value="true" hdr="true" hdr10="false" snapshot-support="false" snapshot-size="4000x1716" vdis="false" super-vdis="false" effect="false" object-tracking="false" seamless-zoom-support="false" physical-zoom-supported="false" external-storage-support="true" supported-mode="pro_video"/>
<local name="BACK_CAMCORDER_RESOLUTION_FEATURE_MAP_7680X3296_25FPS" value="true" hdr="true" hdr10="false" snapshot-support="true" snapshot-size="4000x1716" vdis="true" super-vdis="false" effect="false" object-tracking="false" seamless-zoom-support="false" physical-zoom-supported="false" external-storage-support="true" supported-mode="pro_video"/>'
cf_add=""; cf_slowmo_modes=""; cf_seamless_modes=""
camfeat_apply() {
  [ -n "$cf_add" ] || [ -n "${cf_video_modes:-}" ] || [ -n "${cf_slowmo_modes:-}" ] || [ -n "${cf_seamless_modes:-}" ] || has extstorage || return 1
  mkdir -p $R
  # made from the phone's own file (its copy, keep_stock), with the bound one left on meanwhile: see ff_apply
  if ! keep_stock $CF camera-feature.xml; then
    owe "camera settings"; umount $CF; keep_stock $CF camera-feature.xml || STOCK=$CF
  fi
  cfs=$STOCK
  if ! grep -q '</resources>' $cfs; then
    bound $CF && { owe "camera settings"; umount $CF; }
    log "camera: $CF has no </resources>; camera settings skipped"; return 1
  fi
  # A setting the stock file already has (possibly value="false" on some models) gets our line instead: the stock
  # lines of each name in cf_add go, and the lines of cf_add are added at the end, each name's last one, in their
  # order. One pass over the file: a grep, a sed and a copy of the file for each of ~30 lines took ~4 s.
  printf '%s\n' "$cf_add" > $R/cf.add; rm -f $R/cf.had
  awk -v addf=$R/cf.add -v hadf=$R/cf.had '
    BEGIN { while ((getline l < addf) > 0) {
        sub(/^[ \t]+/, "", l); sub(/[ \t]+$/, "", l); if (l == "") continue
        nm = l; if (match(l, /name="[^"]*"/)) nm = substr(l, RSTART + 6, RLENGTH - 7)
        add[++n] = l; key[n] = "name=\"" nm "\""; last[key[n]] = n } }
    /<\/resources>/ { next }
    { drop = 0
      for (k in last) if (index($0, k)) { drop = 1; if (!(k in had)) { h = $0; sub(/^ */, "", h); had[k] = h } }
      if (!drop) print }
    END { for (i = 1; i <= n; i++) { if (key[i] in had) print had[key[i]] > hadf; if (last[key[i]] == i) print "    " add[i] } }' $cfs > $R/cf.new
  [ -f $R/cf.had ] && while IFS= read -r o; do log "camera: stock camera-feature.xml had $o"; done < $R/cf.had
  rm -f $R/cf.add $R/cf.had
  # The changes below to single entries, made the way the sed and grep for each of them did, in one pass (they took
  # ~2 s that way). An entry that is changed and moved goes to the end, after the ones moved before it.
  #   cf_video_modes: 24 fps entries get "video" in their modes, keeping all their stock attributes (vdis, hdr,
  #     hdr10, seamless-zoom-support), and value="true".
  #   cf_seamless_modes, 4K60 on every lens: stock keeps seamless-zoom-support="false" on the UHD 60 fps map, so the
  #     camera falls back to a remosaic crop and the 0.6x/3x/10x lens buttons disappear in UHD 60. That one
  #     attribute is flipped (the same change the LSPosed camcorder-map hook makes), the rest stays as it was.
  #   Slow motion (profps): the 4K120 entry comes with slow_motion in its modes through cf_add; the FHD120 entry gets
  #     slow_motion added in place (keeping its position and stock attributes), then the rebuilt FHD240 entry goes
  #     last, as the working adb rebuild does.
  #   extstorage, USB-C storage: recording straight to an external drive in every video mode.
  cf_slow=""; has profps && cf_slow="${cf_slowmo_modes:-}"; rm -f $R/cf.log
  awk -v vids="${cf_video_modes:-}" -v seams="${cf_seamless_modes:-}" -v slows="$cf_slow" -v pf="$(has profps && echo 1)" \
      -v sm240="    $CF_SM_240FPS" -v ext="$(has extstorage && echo 1)" -v cf="$CF" -v logf=$R/cf.log '
    function first(nm,   i) { for (i = 1; i <= n; i++) if (!(i in del) && index(ln[i], "name=\"" nm "\"")) return i; return 0 }
    function move(nm, nl,   i) { for (i = 1; i <= n; i++) if (index(ln[i], "name=\"" nm "\"")) del[i] = 1; ln[++n] = nl }
    function mode(s) { return match(s, /.*supported-mode="[^"]*"/) ? substr(s, RSTART, RLENGTH) : "" }
    function lit(a, b, s,   i) { i = index(s, a); return i ? substr(s, 1, i - 1) b substr(s, i + length(a)) : s }
    { ln[++n] = $0 }
    END {
      nv = split(vids, v, " "); for (j = 1; j <= nv; j++) { i = first(v[j])
        if (!i) { print "profps: " v[j] " not found in " cf "; skipped" > logf; continue }
        o = ln[i]; m = mode(o); sub(/.*supported-mode="/, "", m); sub(/"$/, "", m)
        if (index("," m ",", ",video,")) nl = o
        else if (m == "") nl = lit("supported-mode=\"\"", "supported-mode=\"video\"", o)
        else nl = lit("supported-mode=\"" m "\"", "supported-mode=\"video," m "\"", o)
        move(v[j], lit("value=\"false\"", "value=\"true\"", nl)) }
      ns = split(seams, v, " "); for (j = 1; j <= ns; j++) { i = first(v[j])
        if (!i) { print "camera: " v[j] " not found in " cf "; skipped" > logf; continue }
        o = ln[i]
        if (index(o, "seamless-zoom-support=\"true\"")) nl = o
        else if (index(o, "seamless-zoom-support=\"false\"")) nl = lit("seamless-zoom-support=\"false\"", "seamless-zoom-support=\"true\"", o)
        else nl = lit("/>", " seamless-zoom-support=\"true\"/>", o)
        move(v[j], nl); print "camera: " v[j] ": seamless zoom on (lens switching at UHD 60)" > logf }
      if (pf) {
        nw = split(slows, v, " "); for (j = 1; j <= nw; j++) { i = first(v[j])
          if (!i) { print "profps: " v[j] " not found in " cf "; skipped" > logf; continue }
          o = ln[i]; m = mode(o); sub(/.*supported-mode="/, "", m); sub(/"$/, "", m)
          if (index("," m ",", ",slow_motion,")) continue
          if (m == "") { a = index(o, "supported-mode=\"") ? "supported-mode=\"\"" : "/>"
            b = (a == "/>") ? " supported-mode=\"slow_motion\"/>" : "supported-mode=\"slow_motion\"" }
          else { a = "supported-mode=\"" m "\""; b = "supported-mode=\"" m ",slow_motion\"" }
          for (k = 1; k <= n; k++) if (!(k in del) && index(ln[k], "name=\"" v[j] "\"")) ln[k] = lit(a, b, ln[k]) }
        move("BACK_CAMCORDER_RESOLUTION_FEATURE_MAP_1920X1080_240FPS", sm240)
        print "profps: 4K120 and FHD120 in Slow motion, FHD240 menu entry rebuilt" > logf }
      for (i = 1; i <= n; i++) { if (i in del) continue
        if (ext && (index(ln[i], "<local name=\"BACK_CAMCORDER_RESOLUTION_FEATURE_MAP_") || index(ln[i], "<local name=\"FRONT_CAMCORDER_RESOLUTION_FEATURE_MAP_")))
          gsub(/external-storage-support="false"/, "external-storage-support=\"true\"", ln[i])
        print ln[i] } }' $R/cf.new > $R/cf.tmp && mv $R/cf.tmp $R/cf.new
  [ -f $R/cf.log ] && while IFS= read -r o; do log "$o"; done < $R/cf.log
  rm -f $R/cf.log
  echo '</resources>' >> $R/cf.new
  cf_what="$(printf '%s\n' "$cf_add" | sed -n 's/.*name="\([^"]*\)".*/\1/p' | tr '\n' ' ')${cf_video_modes:-}${cf_seamless_modes:-}$(has extstorage && echo ' external-storage')"
  if bound $CF && cmp -s $R/cf.new $CF; then
    rm -f $R/cf.new; log "camera settings already on: $cf_what"; return 0
  fi
  owe "camera settings"
  bound $CF && umount $CF
  mv $R/cf.new $R/camera-feature.xml; chmod 644 $R/camera-feature.xml
  chcon u:object_r:system_file:s0 $R/camera-feature.xml
  mount -o bind,ro $R/camera-feature.xml $CF || fail "camera-feature bind mount"
  log "camera settings on: $cf_what"
  am force-stop com.sec.android.app.camera 2>/dev/null   # make the camera re-read the file, as the adb rebuild does
}

# Gallery's Log color correction (Edit > LUT, done by Samsung's video editor) reads the S24's LUTs
# from $LV. On the S23 that folder stays empty (init.rc copies them from /system/cameradata/logCubefiles,
# which One UI 9 ships empty for the S23), and its SELinux policy lacks the S24's
# LogVideofilters_data_file type, so the editor (platform_app) can't read vendor_data_file files there
# either: the LUT "loads" with no data and the video stays flat. Bind the S24's LUTs (S928BXXU6EZJB)
# over the folder, labelled system_file, which apps can read.
LV=/data/vendor/LogVideofilters
loglut_ours() { grep " $LV " /proc/self/mountinfo 2>/dev/null | tail -n 1 | grep -q "/payload/logvideo $LV "; }
loglut_bind() {
  LS=$PL/logvideo
  [ -d $LS/preloadfilters ] || { log "logvideo: no LUT download; Log recording only"; return 1; }
  # our own bind from an earlier apply in this boot stays (every apply used to take it off and put it back)
  loglut_ours && { log "logvideo: S24 LUTs for Gallery's Log color correction already on (Edit > LUT)"; return 0; }
  bound $LV && umount $LV
  [ -d $LV ] || { log "logvideo: $LV doesn't exist; LUTs skipped"; return 1; }
  if [ -s $LV/preloadfilters/SamsungLog_to_Rec709_3DLUT_v1.bcube ] &&
     grep -q LogVideofilters_data_file /vendor/etc/selinux/vendor_file_contexts 2>/dev/null; then
    log "logvideo: this firmware has its own LUTs; left alone"; return 1
  fi
  chown -R 1000:1000 $LS; chmod 775 $LS $LS/preloadfilters $LS/Thumbnails
  chmod 674 $LS/preloadfilters/* $LS/Thumbnails/*; chcon -R u:object_r:system_file:s0 $LS
  owe "logvideo: Gallery LUTs"
  mount --bind $LS $LV || { log "logvideo: couldn't bind the LUT folder"; return 1; }
  log "logvideo: S24 LUTs for Gallery's Log color correction (Edit > LUT)"
}

# Samsung's low-light video pipeline (Video4kEisVIULL / VideoPreviewVIULL, active at <= 30 fps)
# has no Log10 tuning on the S23's CamX HAL: in dark scenes it spams IPE metadata errors and crushes
# the black floor to #000000 instead of keeping Samsung Log's lifted shadows (unlike 48/50/60/120 fps
# and 8K, which use standard Video4kEIS). Patch IsVIULLEnabled() in com.qti.chi.override.so via a
# cave at the end of the code segment: when recordingDrMode ([x0, #0xe6ac]) == 5 (Log), return 0
# before the cache/FPS checks; otherwise run the displaced instruction and continue normally so
# SDR/HDR10+ video keeps stock VIULL. Found by instructions, not fixed offsets.
LV_LIB=/vendor/lib64/hw/com.qti.chi.override.so
LV_CAVE="529cd588 b8686808 7100151f 54000081 52800000 d50323bf d65f03c0 d104c3ff"
lv_unbind() { while bound $LV_LIB; do umount $LV_LIB || return 1; done; }
lv_bind() { lv_unbind && mount -o bind,ro $V/logvideo_chi.so $LV_LIB; }
lv_find() {
  od -An -v -tx4 -w4 "$1" | awk '
    $1 == "7100603f" && w[5] == "528ca689" && w[12] == "910343fd" && w[13] == "a90d7bfd" && w[14] == "d104c3ff" && w[15] == "d503233f" {
      printf "0x%x\n", (NR - 16) * 4
    }
    { for (i = 15; i > 1; i--) w[i] = w[i-1]; w[1] = $1 }'
}
lv_patch() {
  F=$1; O=$2; m=$(lv_find $F)
  [ "$(echo "$m" | grep -c '^0x')" = 1 ] || { echo "its CHI override code differs (IsVIULLEnabled found $(echo "$m" | grep -c '^0x') times)"; return 1; }
  FN=$((m))
  ph=$((0x$(tb_rd $F 0x20 8))); n=$((0x$(tb_rd $F 0x38 2))); sz=$((0x$(tb_rd $F 0x36 2))); X=""
  while [ $n -gt 0 ]; do
    if [ $((0x$(tb_rd $F $ph 4))) = 1 ] && [ $((0x$(tb_rd $F $((ph + 4)) 4) & 1)) = 1 ]; then
      X=$((0x$(tb_rd $F $((ph + 8)) 8))); XE=$((X + 0x$(tb_rd $F $((ph + 0x20)) 8))); break; fi
    ph=$((ph + sz)); n=$((n - 1))
  done
  [ -n "$X" ] || { echo "no code segment found"; return 1; }
  [ $FN -ge $X ] && [ $((FN + 4)) -lt $XE ] || { echo "IsVIULLEnabled falls outside the code segment"; return 1; }
  K=$(((XE + 3) & ~3)); KE=$((K + 36))
  [ $KE -le $(((XE + 4095) & ~4095)) ] && [ "$(od -An -v -tx1 -j $K -N 36 $F | tr -s ' ' '\n' | grep -c '^00$')" = 36 ] ||
    { echo "no free room at the end of its code"; return 1; }
  cp $F $O || { echo "no room for a copy"; return 1; }
  tb_wr $O $((FN + 4)) $(tb_b $((FN + 4)) $K)   # sub sp, sp, #0x130 -> b cave (keeps paciasp at FN)
  o=$K; for x in $LV_CAVE; do tb_wr $O $o 0x$x; o=$((o + 4)); done
  tb_wr $O $o $(tb_b $o $((FN + 8)))           # back to stp x29, x30, [sp, #0xd0]
  printf 'IsVIULLEnabled 0x%x, cave 0x%x' $FN $K
}
logviull_prep() {   # gets the patched copy ready; cam_apply binds it (CAM_ON) with the camera driver stopped
  [ -f $LV_LIB ] || { log "logvideo: $LV_LIB missing; VIULL Log fix skipped"; return 1; }
  if bound $LV_LIB; then
    [ "$(md5 $LV_LIB)" = "$(md5 $V/logvideo_chi.so)" ] && { log "logvideo: low-light Log fix (VIULL bypass) already on"; return 0; }
    log "logvideo: something else is bound over $LV_LIB; VIULL Log fix skipped"; return 1
  fi
  s=$(md5 $LV_LIB)
  if [ "$(cat $V/logvideo_chi.src 2>/dev/null)" != "$s" ] || [ ! -f $V/logvideo_chi.so ]; then
    rm -f $V/logvideo_chi.so $V/logvideo_chi.src
    r=$(lv_patch $LV_LIB $V/logvideo_chi.tmp) || { rm -f $V/logvideo_chi.tmp; log "logvideo: $r; VIULL Log fix skipped"; return 1; }
    mv $V/logvideo_chi.tmp $V/logvideo_chi.so; echo $s > $V/logvideo_chi.src; log "logvideo: patched CHI override made ($r)"
  fi
  chown 0:0 $V/logvideo_chi.so; chmod 644 $V/logvideo_chi.so; chcon u:object_r:vendor_file:s0 $V/logvideo_chi.so
  CAM_ON="$CAM_ON lv"
}

# Director's view (front and back camera at once; the S23 had it in 2023). One UI 9 still ships the
# mode but hides it: modes marked enable="false" show only when the camera's own settings hold
# <mode>=1. A camera app setting, kept in its data folder (a reboot doesn't undo it; Camera > More >
# edit can hide the mode again). Not dual_recording_mode: the S24's Dual rec can't open the S23's
# cameras ("Unable to open Camera").
CAM_PREFS=/data/user/0/com.sec.android.app.camera/shared_prefs/com.sec.android.app.camera_preferences.xml
directorsview_pref() {
  if [ ! -f $CAM_PREFS ]; then
    if [ "${S23T_BOOT:-0}" = 1 ]; then log "camextras: app storage is locked until first unlock; Director's view stays as the last apply left it"
    else log "camextras: open the Camera app once, then apply again to show Director's view"; fi
    return
  fi
  grep -q '<string name="directors_view_mode">1</string>' $CAM_PREFS && { log "camextras: Director's view already shown"; return; }
  am force-stop com.sec.android.app.camera
  mkdir -p $R $V/backup $V/undo; [ -f $V/backup/camera_preferences.xml ] || cp $CAM_PREFS $V/backup/camera_preferences.xml
  # for "cleanup": the value before the first change, or "absent"
  [ -f $V/undo/directors_view ] || { v=$(sed -n 's|.*<string name="directors_view_mode">\([^<]*\)</string>.*|\1|p' $CAM_PREFS); echo "${v:-absent}" > $V/undo/directors_view; }
  if grep -q 'name="directors_view_mode"' $CAM_PREFS; then
    sed 's|<string name="directors_view_mode">[^<]*</string>|<string name="directors_view_mode">1</string>|' $CAM_PREFS > $R/camprefs.new
  else
    awk '/<\/map>/ { print "    <string name=\"directors_view_mode\">1</string>" } { print }' $CAM_PREFS > $R/camprefs.new
  fi
  grep -q '<string name="directors_view_mode">1</string>' $R/camprefs.new && grep -q '</map>' $R/camprefs.new ||
    { rm -f $R/camprefs.new; log "camextras: couldn't edit the camera settings; Director's view skipped"; return; }
  cat $R/camprefs.new > $CAM_PREFS; rm -f $R/camprefs.new   # cat keeps the file's owner and label
  log "camextras: Director's view shown (Camera > More)"
}
# wideflash: Samsung Camera reads SUPPORT_FLASH_IN_WIDE_LENS only as the *default* of its own setting
# flash_in_wide_lens (Camera Assistant's wide-flash option toggles it). A camera that has been used saves
# that setting as 0, which keeps the 0.6x flash off however camera-feature.xml says. Turn it on once
# (remembering the value before, for unpicking and cleanup); after that a choice made in Camera
# Assistant is kept.
WF_UNDO=$V/undo/flash_in_wide
wideflash_pref() {
  # no settings file: storage still locked at boot (the last apply's edit stands), or the camera was
  # never opened, so its default comes from camera-feature.xml, which this tweak turns on
  [ -f $CAM_PREFS ] || return 0
  [ -f $WF_UNDO ] && return 0
  v=$(sed -n 's|.*<string name="flash_in_wide_lens">\([^<]*\)</string>.*|\1|p' $CAM_PREFS)
  [ "$v" = 1 ] && return 0
  am force-stop com.sec.android.app.camera
  mkdir -p $R $V/undo; echo "${v:-absent}" > $WF_UNDO
  if [ -n "$v" ]; then
    sed 's|<string name="flash_in_wide_lens">[^<]*</string>|<string name="flash_in_wide_lens">1</string>|' $CAM_PREFS > $R/camprefs.new
  else
    awk '/<\/map>/ { print "    <string name=\"flash_in_wide_lens\">1</string>" } { print }' $CAM_PREFS > $R/camprefs.new
  fi
  grep -q '<string name="flash_in_wide_lens">1</string>' $R/camprefs.new && grep -q '</map>' $R/camprefs.new ||
    { rm -f $R/camprefs.new $WF_UNDO; log "wideflash: couldn't edit the camera settings; turn on the wide-lens flash in Camera Assistant instead"; return; }
  cat $R/camprefs.new > $CAM_PREFS; rm -f $R/camprefs.new   # cat keeps the file's owner and label
  log "wideflash: Camera's wide-lens flash setting turned on (it was ${v:-unset})"
}
# put the setting back the way it was before wideflash_pref changed it
wideflash_unpref() {
  [ -f $WF_UNDO ] && [ -f $CAM_PREFS ] || return 1
  v=$(cat $WF_UNDO); am force-stop com.sec.android.app.camera; mkdir -p $R
  if [ "$v" = absent ]; then grep -v 'name="flash_in_wide_lens"' $CAM_PREFS > $R/camprefs.new
  else sed "s|<string name=\"flash_in_wide_lens\">[^<]*</string>|<string name=\"flash_in_wide_lens\">$v</string>|" $CAM_PREFS > $R/camprefs.new; fi
  grep -q '</map>' $R/camprefs.new && cat $R/camprefs.new > $CAM_PREFS && rm -f $R/camprefs.new $WF_UNDO
}

# ---------- Payload tweaks: camerahdr, hdr2023, audioeraser, colortone, galaxyai (files in $D/payload/<tweak>) ----------
# Linux stacks at most two overlays on a path, so the tweaks don't mount their own. Each one stages the
# files the phone doesn't show yet into $T24/new/<folder> (stage, stage_text); layers_mount then puts one
# overlay per folder on /system/<folder>. Overlays merge subfolders, so etc/permissions rides on the
# /system/etc layer. An overlay hides whatever is mounted inside its folder, so layers_mount puts
# those mounts back on top (keep_mounts), and the tweaks' own single-file binds come after it. Each step checks what the phone shows, not the mount table, so a re-apply only adds what's
# missing.
# private at once, so nothing mounted under it later (sys_base's bind of /system, keep_mounts' binds) shows up in apps
tlayer() { mkdir -p $T24; mounted $T24 tmpfs || { mount -t tmpfs -o mode=755 s23tweaks_layers $T24 && mk_private $T24; }; }
same_size() { [ "$(stat -c %s "$1" 2>/dev/null)" = "$(stat -c %s "$2" 2>/dev/null)" ]; }
# stage <folder under /system> <source file>: add the file to the next layer unless /system shows it. The
# layer gets an empty placeholder; layers_mount binds the downloaded file over it (no copy in RAM).
stage() {
  [ -e /system/$1/${2##*/} ] && return 1; tlayer; mkdir -p $T24/new/$1
  : > $T24/new/$1/${2##*/} && echo "$2 /system/$1/${2##*/}" >> $T24/new.binds || fail "stage $2"
}
# stage_text <file under /system>: write stdin to the next layer in place of that file
stage_text() { tlayer; mkdir -p $T24/new/${1%/*}; cat > $T24/new/$1; }
# An overlay on a folder hides whatever is mounted inside it (other modules' files, earlier binds).
# keep_mounts parks each such mount on a spare path first; keep_restore mounts it back on top of the
# new layer, parents before children, in the order the kernel lists them.
keep_mounts() {
  K=$T24/keep; rm -rf $K; mkdir -p $K; i=0; : > $T24/keep.ok
  awk -v p="$1/" 'index($2, p) == 1 && $2 !~ /\\/ && !seen[$2]++ {print $2}' /proc/mounts > $T24/keep.list
  while read m; do i=$((i+1))
    if [ -d "$m" ]; then mkdir $K/$i; else : > $K/$i; fi
    if e=$(mount --bind "$m" $K/$i 2>&1); then echo "$i $m" >> $T24/keep.ok; continue; fi
    case "$m" in
      # our own edited copies: camfeat_apply and ff_apply rebuild them from stock after the layers
      # (issue #26: a stale one left by applies of older versions in the same boot couldn't be bound)
      $FF|$CF) umount "$m" 2>/dev/null
        log "note: couldn't keep $m inside the new layer (${e:-mount failed}); it's rebuilt later in this apply" ;;
      *) fail "keep $m: ${e:-mount failed} (a reboot clears it; then apply again)" ;;
    esac
  done < $T24/keep.list
}
keep_restore() {
  n=0
  while read i m; do n=$((n+1))
    e=$(mount --bind $K/$i "$m" 2>&1) || fail "put back $m: ${e:-mount failed}"
    umount $K/$i
  done < $T24/keep.ok
  [ $n = 0 ] || log "kept $n mounts inside the new layer: $(cut -d' ' -f2- $T24/keep.ok | tr '\n' ' ')"
  rm -rf $K $T24/keep.list $T24/keep.ok
}
# Linux stacks at most two overlays on a path (an overlay whose lower layer is another overlay counts one more), so a
# third apply in one boot that added files to the same folder failed ("overlay on /system/etc"). A new layer on a
# folder that already has ours is therefore mounted as one overlay over the stock folder with every earlier layer in
# it: lowerdir = new layer : earlier layers (newest first) : stock folder. Depth stays 1 however many applies a boot
# has. The stock folder comes from a non-recursive bind of /system (the system mount without anything mounted inside
# it), made private so the overlays mounted on /system/<folder> later don't propagate into it. $T24 is made private
# before that bind (tlayer, and here for a $T24 an older version mounted), so the bind never propagates to apps' mount
# namespaces: a bind of /system under /dev is a line root detectors look for. And $SB isn't left mounted: layers_mount
# detaches it once the overlays are on (they keep private clones of their lower layers). Nothing unmounts or deletes
# $T24 itself (cleanup removes only $V).
is_shared() { awk -v p="$1" '$5 == p' /proc/self/mountinfo | tail -n 1 | grep -q ' shared:'; }
mk_private() {   # mk_private <mount point>: 0 when the top mount there is no longer shared
  for bb in /data/adb/ksu/bin/busybox /data/adb/magisk/busybox; do [ -x $bb ] && { $bb mount --make-private $1 2>/dev/null; break; }; done
  is_shared $1 && mount -o private $1 2>/dev/null
  ! is_shared $1
}
sys_base() {   # sys_base: $T24/sysbase is the stock /system, or 1
  SB=$T24/sysbase
  if ! grep -qF " $SB " /proc/self/mountinfo; then
    mk_private $T24 || return 1   # shared: the bind would be copied into every app's namespace
    mkdir -p $SB && mount -o bind /system $SB 2>/dev/null || { rmdir $SB 2>/dev/null; return 1; }
    mk_private $SB
  fi
  # still shared (no tool could change it): a later overlay would show up inside it, so don't use it
  if is_shared $SB; then umount $SB 2>/dev/null; return 1; fi
  return 0
}
# layer_stack <folder>: our layers mounted on /system/<folder> so far, newest first, joined with ":" (never $T24/sysbase,
# the stock folder an earlier flat layer already lists last; overlayfs refuses the same lower layer twice); nothing (and 1)
# when it has none, or when anything else is mounted on it (another module's overlay must stay underneath, so the
# layer then goes on top of what is there, as before)
layer_stack() {
  awk -v p=/system/$1 -v t=$T24/ '$5 == p {
      for (i = 7; i <= NF && $i != "-"; i++) ;
      if ($(i + 1) != "overlay" || $(i + 2) !~ /^s23tweaks_/) { bad = 1; next }
      opt[++n] = $(i + 3) }
    END { if (bad || !n) exit 1
      for (j = n; j >= 1; j--) { k = split(opt[j], o, ",")
        for (m = 1; m <= k; m++) if (substr(o[m], 1, 9) == "lowerdir=") { c = split(substr(o[m], 10), L, ":")
          for (q = 1; q <= c; q++) if (index(L[q], t) == 1 && index(L[q], t "sysbase/") != 1 && !seen[L[q]]++) out = out (out == "" ? "" : ":") L[q] } }
      if (out == "") exit 1; print out }' /proc/self/mountinfo
}
layers_mount() {
  [ -d $T24/new ] || return 1
  owe "files added to /system"
  rm -rf $LY/stock   # a layer can change what shows under a bound file: keep_stock takes its copies again
  n=1; while [ -e $T24/L$n ]; do n=$((n+1)); done
  mv $T24/new $T24/L$n; LD=$T24/L$n   # not L: that is the log file
  [ -f $T24/new.binds ] && mv $T24/new.binds $LD.binds
  find $LD -type d -exec chmod 755 {} +; find $LD -type f -exec chmod 644 {} +
  chcon -R u:object_r:system_file:s0 $LD; [ -d $LD/lib64 ] && chcon -R u:object_r:system_lib_file:s0 $LD/lib64
  for d in $LD/*; do d=${d##*/}
    [ -d /system/$d ] || fail "no /system/$d"
    low=$LD/$d:/system/$d; flat=""
    if prev=$(layer_stack $d) && sys_base && [ -d $SB/$d ]; then low=$LD/$d:$prev:$SB/$d; flat=" (one overlay: stock + $(echo "$prev" | tr ':' '\n' | grep -c .) earlier)"; fi
    keep_mounts /system/$d
    mount -t overlay s23tweaks_$d$n -o ro,lowerdir=$low /system/$d ||
      { keep_restore; fail "overlay on /system/$d (if tweaks were already added since the last reboot, reboot and apply again)"; }
    keep_restore
    log "layer on /system/$d$flat: $(cd $LD/$d && find . -type f | sed 's|^\./||' | tr '\n' ' ')"
  done
  # Overlayfs takes its own private clone of every lower layer when it mounts, so the bind of /system is no longer
  # needed once the overlays are on: detach it before the framework restart. Zygote has its own mount namespace,
  # copied from init's when it starts, and every app gets a copy of zygote's: a bind still there at the restart would
  # show up in every app started after it (private only stops later mounts from propagating). sys_base makes it again.
  [ -n "${SB:-}" ] && grep -qF " $SB " /proc/self/mountinfo && umount -l $SB 2>/dev/null
  [ -f $LD.binds ] && while read src dst; do
    case "$dst" in /system/lib64/*) ty=system_lib_file ;; *) ty=system_file ;; esac
    pbind "$src" "$dst" $ty
  done < $LD.binds
  return 0
}
pl_check() {   # pl_check <tweak> <file>...: all present in payload/<tweak>?
  t=$1; shift
  for f in "$@"; do [ -f $PL/$t/$f ] || { log "$t: its download is missing $f; skipped"; return 1; }; done
}
# bind_file <source> <target> <label>: bind one file unless the target already shows the same size
bind_file() {
  same_size "$2" "$1" && return 1
  chmod 644 "$1"; chcon u:object_r:$3:s0 "$1"
  owe "$2"
  # what shows can be our bind of an older download (a module update in this boot): off first, never on top of it
  # (see settings_off). Lazily, as apps may have the library or APK open; the framework restart lets it go.
  bf_n=0; while covered "$2" && [ $bf_n -lt 5 ]; do umount -l "$2" || break; bf_n=$((bf_n+1)); done
  mount -o bind,ro "$1" "$2" || fail "bind $2"
}

# Camera HDR processing (untested; see docs/findings.md). One UI 9 dropped the S23's ArcSoft
# multi-frame HDR and low-light HDR steps: their entries in CAMERA_CONFIG_VENDOR_LIB_INFO and both
# libraries. The camera app still has both steps and, with them unlisted, runs a pass-through dummy
# instead. Put back the 2023 (One UI 6, S918WVLS2BWKA) libraries, their public-library lines and the
# two list entries. The flag file is cached per process, so this goes through the framework restart.
CH_LIBS="libhigh_dynamic_range.arcsoft.so liblow_light_hdr.arcsoft.so"
CH_MD5="c6b7aa034c3704dcfccc87ca32582dc6 656c3c400bb9ebf74a05e23865c334cb"
CH_PUB=public.libraries-arcsoft.txt
CH_KEY=CAMERA_CONFIG_VENDOR_LIB_INFO
camerahdr_stage() {
  set -- $CH_MD5
  for f in $CH_LIBS; do
    [ "$(md5 $PL/camerahdr/$f)" = "$1" ] || { log "camerahdr: its download is missing $f (or it's damaged); skipped"; return 1; }
    shift
  done
  v=$(grep -o "<SEC_FLOATING_FEATURE_$CH_KEY>[^<]*" $FF | cut -d'>' -f2)
  [ -n "$v" ] || { log "camerahdr: $FF has no $CH_KEY; skipped"; return 1; }
  case ",$v," in *,mfhdr.arcsoft.v4,*) ;; *) v="$v,mfhdr.arcsoft.v4" ;; esac
  case ",$v," in *,llhdr.arcsoft.v4,*) ;; *) v="$v,llhdr.arcsoft.v4" ;; esac
  ff_set $CH_KEY "$v"
  for f in $CH_LIBS; do stage lib64 $PL/camerahdr/$f; done
  if [ -f /system/etc/$CH_PUB ] && ! grep -q '^liblow_light_hdr.arcsoft.so' /system/etc/$CH_PUB; then
    { cat /system/etc/$CH_PUB; printf '%s\n' $CH_LIBS; } | stage_text etc/$CH_PUB
  fi
  am force-stop com.sec.android.app.camera
  log "camerahdr: One UI 6 multi-frame HDR and low-light HDR on"
  return 0   # the list entry needs the framework restart that follows the flag file
}

# 2023 ArcSoft HDR. The HDR the camera actually picks on One UI 9 is hybrid HDR (most daylight shots)
# and bracketed (AEB) HDR (backlit scenes). Both engines changed since One UI 6: hybrid HDR 4.2 build
# 1423 -> 1790, and bracketed HDR from ArcSoft HDR_ART 4.2 (build 1252) to a new AEBHDR 5.0 engine.
# Swap both engines and their Samsung wrappers (as pairs) for the 2023 S918WVLS2BWKA copies. The 2023
# wrappers export every function today's camera calls. Bracketed HDR was tested on S918WVLU8GZIF
# (engine version 900 runs, no errors); hybrid HDR loads but wasn't triggered in testing.
H23_LIBS="libhybrid_high_dynamic_range.arcsoft.so libae_bracket_hdr.arcsoft.so libhybridHDR_wrapper.camera.samsung.so libAEBHDR_wrapper.camera.samsung.so"
H23_MD5="2af454af1421426ee3ec3ea1462a30cf af98599bd1b23a44834626e60b1057bf dad377ec9ee2020c091fa739f798e597 c460aff39b2b929a804e2ac11ce9af69"
hdr2023_check() {
  set -- $H23_MD5
  for f in $H23_LIBS; do
    [ "$(md5 $PL/hdr2023/$f)" = "$1" ] || { log "hdr2023: its download is missing $f (or it's damaged); skipped"; return 1; }
    shift
  done
}
hdr2023_bind() {   # after layers_mount: an overlay on /system/lib64 would hide these binds
  for f in $H23_LIBS; do bind_file $PL/hdr2023/$f /system/lib64/$f system_lib_file; done
  am force-stop com.sec.android.app.camera
  log "hdr2023: 2023 ArcSoft hybrid HDR and bracketed HDR on"
}

# 10-bit HDR video from the front cameras for any app (Camera2 DYNAMIC_RANGE_TEN_BIT, HLG10). The camera
# driver (CamX, /vendor/lib64/hw/camera.qcom.so) builds the 10-bit profile list, the recommended profile
# and the TEN_BIT capability only for rear cameras, so Android refuses 10-bit streams on the selfie
# cameras, though their sensors and pipeline produce them (Samsung Camera records HDR10+ selfie video).
# Make a copy of the phone's own driver with 3 changes, found by their instructions (not fixed offsets,
# so any build with the same CamX code works): the profile list and recommended profile no longer skip
# front cameras, and a jump to 15 new instructions in the zero padding at the end of the code segment
# appends TEN_BIT (18) to a front camera's capability list (not the secure-only cameras, which list one
# capability). Bound from /data with the camera driver stopped. It stays only if the driver keeps
# running and a front camera then really lists TEN_BIT; otherwise the stock driver goes back.
TB_LIB=/vendor/lib64/hw/camera.qcom.so
TB_SVC=sec-camera-provider
# Cave code, in words: if facing ([x29-0xb0]) is front and the list (w10 entries at x19+0x2060) has
# 2..19 entries, append 18; then the replaced "mov w28, w10" (the jump back is added per file)
TB_CAVE="d102c3a9 b9400129 7100053f 54000141 7100095f 54000103 71004d5f 540000c8 91400a69 91018129 5280024b 382a492b 1100054a 2a0a03fc"
tb_pid() { pidof vendor.samsung.hardware.camera.provider-service_64; }
tb_restart() {   # stop the camera driver, run "$@" while it's down, start it, wait until it stays up
  sync   # the patched copies and their .src marks are on storage before the driver goes down
  am force-stop com.sec.android.app.camera
  setprop ctl.stop $TB_SVC; n=50; while [ -n "$(tb_pid)" ] && [ $n -gt 0 ]; do n=$((n-1)); sleep 0.1; done
  "$@"
  setprop ctl.start $TB_SVC; sleep 6; p=$(tb_pid); [ -n "$p" ] || return 1
  sleep 4; [ "$(tb_pid)" = "$p" ]
}
tb_unbind() { while bound $TB_LIB; do umount $TB_LIB || return 1; done; }
tb_bind() { tb_unbind && mount -o bind,ro $V/tenbit.so $TB_LIB; }
# The three changes to the camera driver's files (lv: logvideo's low-light fix, tb: tenbit, hl: camextras'
# levelling) each stopped and started the driver for themselves: 10 s each, and as much again for one that failed.
# Now each gets ready first (logviull_prep, tenbit_prep, hlock_prep: the checks and the patched copy) and puts
# its name in CAM_ON; apply puts in CAM_OFF those not picked whose bind has to come off. cam_apply then stops
# the driver once, makes every change, and checks each as before: its file bound, and for tenbit the front
# cameras offering 10-bit. One that fails its check comes off again with one more restart, the others stay.
# When the driver doesn't stay up with several binds at once there's no telling which one did it, so they go
# on one at a time, each on top of those that passed: what the three separate restarts did before.
CAM_ON=""; CAM_OFF=""
cam_set() {   # run by tb_restart while the driver is stopped: take off CAM_UNBIND's, bind CAM_BIND's
  for cs_k in $CAM_UNBIND; do case $cs_k in lv) lv_unbind ;; tb) tb_unbind ;; hl) hl_unbind ;; esac; done
  for cs_k in $CAM_BIND; do case $cs_k in lv) lv_bind ;; tb) tb_bind ;; hl) hl_bind ;; esac; done
}
cam_ok() {    # cam_ok lv|tb|hl: its copy is bound and does its job
  case $1 in lv) bound $LV_LIB ;; tb) bound $TB_LIB && tb_front10 ;; hl) bound $HL_LIB ;; *) return 1 ;; esac
}
cam_say() {   # cam_say lv|tb|hl ok|bad|off|offbad: the line each of them logs for that outcome
  case $1.$2 in
    lv.ok) log "logvideo: low-light Log fix on (VIULL bypassed when recordingDrMode=5)" ;;
    lv.bad) log "logvideo: with the CHI patch the camera driver didn't stay up; stock driver back" ;;
    lv.off) log "logvideo: not picked; stock VIULL back" ;;
    lv.offbad) log "logvideo: not picked; took the VIULL fix off, but the camera driver didn't stay up afterwards" ;;
    tb.ok) log "tenbit: front cameras offer 10-bit HDR (HLG10) video to apps" ;;
    tb.bad) log "tenbit: with the change the camera driver didn't stay up or the front cameras still lacked 10-bit; stock driver back" ;;
    hl.ok) log "camextras: Super steady's horizontal lock levels the horizon: $(hl_desc)" ;;
    hl.bad) log "camextras: with the levelling change the camera driver didn't stay up; stock EIS back, horizontal lock won't level" ;;
    hl.off) log "camextras: not picked; stock EIS back" ;;
    hl.offbad) log "camextras: not picked; took the levelling copies off, but the camera driver didn't stay up afterwards" ;;
  esac
}
cam_apply() {
  [ -n "$CAM_ON$CAM_OFF" ] || return 0
  CAM_BIND=$CAM_ON; CAM_UNBIND=$CAM_OFF
  if tb_restart cam_set; then ca_up=1; else ca_up=0; fi
  ca_bad=""   # those whose bind has to come off again; each says so once a restart has taken it off
  set -- $CAM_ON
  if [ $ca_up = 1 ]; then
    for ca_k in $CAM_ON; do if cam_ok $ca_k; then cam_say $ca_k ok; else ca_bad="$ca_bad $ca_k"; fi; done
  elif [ $# -ge 2 ]; then
    log "camera: the camera driver didn't stay up with $# changes at once; trying them one at a time"
    ca_good=""
    for ca_k in $CAM_ON; do
      CAM_BIND=$ca_k; CAM_UNBIND=$CAM_OFF   # this one on; off: every other one that hasn't passed
      for ca_j in $CAM_ON; do case " $ca_good $ca_k " in *" $ca_j "*) ;; *) CAM_UNBIND="$CAM_UNBIND $ca_j" ;; esac; done
      if tb_restart cam_set; then ca_up=1; else ca_up=0; fi
      for ca_j in $ca_bad; do cam_say $ca_j bad; done; ca_bad=""
      if [ $ca_up = 1 ] && cam_ok $ca_k; then cam_say $ca_k ok; ca_good="$ca_good $ca_k"; else ca_bad=$ca_k; fi
    done
  else ca_bad=$CAM_ON; fi
  if [ -n "$ca_bad" ]; then
    CAM_BIND=""; CAM_UNBIND=$ca_bad
    if tb_restart cam_set; then ca_up=1; else ca_up=0; fi
    for ca_k in $ca_bad; do cam_say $ca_k bad; done
  fi
  for ca_k in $CAM_OFF; do if [ $ca_up = 1 ]; then cam_say $ca_k off; else cam_say $ca_k offbad; fi; done
  CAM_ON=""; CAM_OFF=""
}
tb_front10() {   # does a front camera list DYNAMIC_RANGE_TEN_BIT right now?
  dumpsys media.camera | awk '
    function done_cam() { if (front && ten) ok = 1; front = 0; ten = 0 }
    /static information:/ { done_cam() }
    /android\.lens\.facing \(/ { getline l; front = (l ~ /FRONT/) }
    /android\.request\.availableCapabilities \(/ { getline l; ten = (l ~ /DYNAMIC_RANGE_TEN_BIT/) }
    END { done_cam(); exit !ok }'
}
tb_rd() { od -An -v -tx$3 -j $(($2)) -N $3 "$1" | tr -d ' \n'; }   # FILE OFFSET BYTES: little-endian value, hex
tb_wr() {   # FILE OFFSET WORD
  w=$(($3)); printf "$(printf '\\x%02x\\x%02x\\x%02x\\x%02x' $((w & 255)) $((w >> 8 & 255)) $((w >> 16 & 255)) $((w >> 24 & 255)))" |
    dd of="$1" bs=1 seek=$(($2)) conv=notrunc 2>/dev/null
}
tb_b() { echo $((0x14000000 | ((($2) - ($1)) / 4 & 0x3ffffff))); }   # FROM TO: "b TO" placed at FROM
# tb_find FILE: the offset of each change, as "A 0x..", "B 0x..", "C 0x..", one line for every match
#  A  ldr w3,[x21]; ldrsw x7,[x27,#0x2674]; cmp w3,#1; str x7,[x19,#0x2060]; b.ne    (recommended profile)
#  B  ldr w8,[x21]; mov w0,wzr; cmp w8,#1; b.eq; ldr w7,[x27,#0x2670]                (profile list)
#  C  mov w11,#8; mov w10,#1; strb w11,[x22]; mov w28,w10; add x2,x19,#2,lsl#12; adrp x4; add x2,x2,#0x60
tb_find() {
  od -An -v -tx4 -w4 "$1" | awk '
    $1 ~ /^54.....1$/ && p1 == "f9103267" && p2 == "7100047f" && p3 == "b9a67767" && p4 == "b94002a3" { printf "A 0x%x\n", (NR - 1) * 4 }
    $1 == "b9667367" && p1 ~ /^54.....0$/ && p2 == "7100051f" && p3 == "2a1f03e0" && p4 == "b94002a8" { printf "B 0x%x\n", (NR - 2) * 4 }
    $1 == "91018042" && p2 == "91400a62" && p3 == "2a0a03fc" && p4 == "390002cb" && p5 == "5280002a" && p6 == "5280010b" { printf "C 0x%x\n", (NR - 4) * 4 }
    { p6 = p5; p5 = p4; p4 = p3; p3 = p2; p2 = p1; p1 = $1 }'
}
# tb_patch STOCK OUT: write the patched copy; says why not on failure
tb_patch() {
  F=$1; O=$2; m=$(tb_find $F)
  for k in A B C; do [ "$(echo "$m" | grep -c "^$k ")" = 1 ] || { echo "its camera driver's code differs (change $k found $(echo "$m" | grep -c "^$k ") times)"; return 1; }; done
  set -- $m; A=$2; B=$4; C=$6
  # the code segment: the PT_LOAD with PF_X. The cave goes right after its file contents, in the zero
  # padding of its last page (mapped executable with it)
  ph=$((0x$(tb_rd $F 0x20 8))); n=$((0x$(tb_rd $F 0x38 2))); sz=$((0x$(tb_rd $F 0x36 2))); X=""
  while [ $n -gt 0 ]; do
    if [ $((0x$(tb_rd $F $ph 4))) = 1 ] && [ $((0x$(tb_rd $F $((ph + 4)) 4) & 1)) = 1 ]; then
      X=$((0x$(tb_rd $F $((ph + 8)) 8))); XE=$((X + 0x$(tb_rd $F $((ph + 0x20)) 8))); break; fi
    ph=$((ph + sz)); n=$((n - 1))
  done
  [ -n "$X" ] || { echo "no code segment found"; return 1; }
  for o in $A $B $C; do [ $((o)) -ge $X ] && [ $((o)) -lt $XE ] || { echo "a change falls outside the code segment"; return 1; }; done
  K=$(((XE + 3) & ~3)); KE=$((K + 60))
  [ $KE -le $(((XE + 4095) & ~4095)) ] && [ "$(od -An -v -tx1 -j $K -N 60 $F | tr -s ' ' '\n' | grep -c '^00$')" = 60 ] ||
    { echo "no free room at the end of its code"; return 1; }
  w=$((0x$(tb_rd $F $A 4))); i=$((w >> 5 & 0x7ffff)); [ $i -ge $((0x40000)) ] && i=$((i - 0x80000))
  cp $F $O || { echo "no room for a copy"; return 1; }
  tb_wr $O $A $(tb_b 0 $((i * 4)))            # b.ne -> b
  tb_wr $O $B 0xd503201f                       # b.eq -> nop
  tb_wr $O $C $(tb_b $C $K)                    # mov w28, w10 -> b cave
  o=$K; for x in $TB_CAVE; do tb_wr $O $o 0x$x; o=$((o + 4)); done
  tb_wr $O $o $(tb_b $o $((C + 4)))            # back
  printf 'changes at 0x%x 0x%x 0x%x, cave 0x%x' $A $B $C $K
}
tenbit_prep() {   # gets the patched copy ready; cam_apply binds and checks it
  if bound $TB_LIB; then [ "$(md5 $TB_LIB)" = "$(md5 $V/tenbit.so)" ] && { log "tenbit: already on"; return 0; }
    log "tenbit: something else is bound over $TB_LIB; skipped"; return 1; fi
  tb_front10 && { log "tenbit: the front cameras already offer 10-bit; nothing to do"; return 0; }
  s=$(md5 $TB_LIB)
  if [ "$(cat $V/tenbit.src 2>/dev/null)" != "$s" ] || [ ! -f $V/tenbit.so ]; then   # (re)make it for this driver
    rm -f $V/tenbit.so $V/tenbit.src
    r=$(tb_patch $TB_LIB $V/tenbit.tmp) || { rm -f $V/tenbit.tmp; log "tenbit: $r; skipped"; return 1; }
    mv $V/tenbit.tmp $V/tenbit.so; echo $s > $V/tenbit.src; log "tenbit: patched copy made ($r)"
  fi
  chown 0:0 $V/tenbit.so; chmod 644 $V/tenbit.so; chcon u:object_r:vendor_file:s0 $V/tenbit.so
  CAM_ON="$CAM_ON tb"
}

# aptX HD (experimental): the patches allow codec type 3 through isSupportedCodecSs().
# Build the copy from the phone's own ELF and bind it before the framework restarts.
AX_LIB=/apex/com.android.bt/lib64/libbluetooth_jni.so
AX_IMAGE=$V/libbluetooth_jni.aptxhd.so
AX_UNDO=$V/undo/aptxhd_cap
AX_PROP=persist.bluetooth.samsung.a2dp_offload.cap
AX_PRI=bluetooth.a2dp.source.aptx_hd_priority.config
AX_BASE_CAP=sbc-aptx-ssc-hifi
AX_B_CAP=$AX_BASE_CAP-aptx_hd
AX_U1_CAP=sbc-aptx-aptx_hd-ssc-hifi
AX_MOUNTINFO=/proc/self/mountinfo
AX_RP=/data/adb/ksu/bin/resetprop
AX_BB=/data/adb/ksu/bin/busybox
AX_RUNTIME=/dev/s23tweaks_aptxhd_runtime
# model firmware hash-algorithm stock-hash patched-hash priority (- keeps stock) offload-list (b or u1)
# S918B's stock aptX HD priority is -1 (disabled): Bluetooth leaves the codec out of its own list (#196).
AX_PROFILES='SM-S918B S918BXXSAGZK4 md5 c4064afd6508ad8e73b966e4f5c380b2 2b22dd2a14c88c2c97fc9784eb54dccc 4001 b
SM-S918U1 S918U1UEU8GZIF sha256 2d68e5b0baeed136073836d0f241957fa10280f73990319090ec6e33d841af2c 8a8adb9e60e2506b4a7a5c88a9d1d5d899625ecdaa352b2133bf4d1320a1b943 4001 u1'
ax_profile() {
  while read -r ax_model ax_build AX_ALGO AX_STOCK_HASH AX_PATCHED_HASH AX_PRIORITY ax_list; do
    [ "$ax_model:$ax_build" = "${rmodel:-}:$build" ] || continue
    AX_PATCH=libbluetooth_jni-aptxhd-$ax_build.patch
    if [ "$ax_list" = b ]; then
      AX_CAP=$AX_B_CAP AX_OFFLOAD=$AX_RUNTIME/offload-b
    else
      AX_CAP=$AX_U1_CAP AX_OFFLOAD=$AX_RUNTIME/offload
    fi
    return 0
  done <<AX_EOF
$AX_PROFILES
AX_EOF
  return 1
}
ax_file_hash() (
  case "$AX_ALGO" in
    md5) md5 "$1" ;;
    sha256) ax_sha=$(sha256sum "$1") && echo "${ax_sha%% *}" ;;
    *) exit 1 ;;
  esac
)
ax_target() { readlink -f "$AX_LIB"; }
ax_init_namespace() (
  ax_self_ns=$(readlink "/proc/$$/ns/mnt") && ax_init_ns=$(readlink /proc/1/ns/mnt) &&
    [ -n "$ax_self_ns" ] && [ "$ax_self_ns" = "$ax_init_ns" ]
)
ax_same_file() (
  ax_inode=$(stat -L -c '%d:%i' "$1" 2>/dev/null) &&
    [ "$ax_inode" = "$(stat -L -c '%d:%i' "$2" 2>/dev/null)" ]
)
ax_owned() { bound "$1" && ax_same_file "$1" "$AX_IMAGE"; }
ax_readonly() {
  # Check per-mount flags, not the backing filesystem's options after the separator.
  awk -v dst="$1" '$5 == dst { n++; ro = ("," $6 ",") ~ /,ro,/ } END { exit !(n == 1 && ro) }' "$AX_MOUNTINFO"
}

aptxhd_why() (
  ax_profile || { echo "no aptX HD patch for this model and firmware"; exit; }
  [ -r "$D/files/$AX_PATCH" ] || { echo "missing aptX HD patch file"; exit; }
  [ -x "$AX_RP" ] && [ -x "$AX_BB" ] ||
    { echo "this aptX HD profile needs KernelSU resetprop and BusyBox"; exit; }
  [ ! -e "$AX_RUNTIME/bind-failed" ] ||
    { echo "Bluetooth did not inherit the aptX HD mount this boot"; exit; }
  case "$(getprop "$AX_PROP")" in
    "$AX_BASE_CAP"|"$AX_CAP") ;;
    *) echo "unexpected Samsung A2DP offload codec list for this profile"; exit ;;
  esac
  ax_dst=$(ax_target)
  [ -n "$ax_dst" ] || { echo "Bluetooth library path could not be resolved"; exit; }
  case "$(ax_file_hash "$AX_LIB" 2>/dev/null)" in
    "$AX_STOCK_HASH")
      if ! bound "$ax_dst"; then
        if [ "$AX_PRIORITY" != - ] && ax_pid=$(ax_bt_pid) &&
           ! ax_same_file "/proc/$ax_pid/root$AX_LIB" "$AX_LIB"; then
          echo "the Bluetooth process sees a different library (another mount may be in use)"
        fi
        exit 0
      fi
      ;;
    "$AX_PATCHED_HASH") ax_owned "$ax_dst" && exit 0 ;;
  esac
  echo "unexpected Bluetooth library hash or another mount is in use (including SBC XQ)"
)

ax_patch_copy() {
  [ "$(ax_file_hash "$1")" = "$AX_STOCK_HASH" ] && cp "$1" "$2" || return 1
  while read -r ax_offset ax_byte; do
    case "$ax_offset" in ''|\#*) continue ;; *[!0-9]*) return 1 ;; esac
    case "$ax_byte" in [0-3][0-7][0-7]) ;; *) return 1 ;; esac
    printf '%b' "\\0$ax_byte" | dd of="$2" bs=1 seek="$ax_offset" conv=notrunc 2>/dev/null || return 1
  done < "$D/files/$AX_PATCH"
  [ "$(ax_file_hash "$2")" = "$AX_PATCHED_HASH" ]
}

ax_cap_off() {   # Restore only the value appended by the persistent S918B implementation.
  ax_cap=$(cat "$AX_UNDO") && ax_current=$(getprop "$AX_PROP") || return 1
  if [ "$ax_current" != "$ax_cap" ]; then
    [ "$ax_current" = "${ax_cap:+$ax_cap-}aptx_hd" ] &&
      setprop "$AX_PROP" "$ax_cap" && [ "$(getprop "$AX_PROP")" = "$ax_cap" ] || return 1
  fi
  rm -f "$AX_UNDO"
}

# Both profiles use volatile overrides. A numeric profile priority is overridden too.
ax_runtime_prop() {
  ax_props=$(getprop) || return 1
  printf '%s\n' "$ax_props" | awk -v key="[$1]: [" '
    index($0, key) == 1 { print "set:" substr($0, length(key)+1, length($0)-length(key)-1); found=1; exit }
    END { if (!found) print "unset" }'
}
ax_runtime_set() {
  ax_current=$(ax_runtime_prop "$1") || return 1
  [ "$ax_current" != "set:$2" ] || return 0
  if [ ! -f "$3" ]; then
    (umask 077; mkdir -p "$AX_RUNTIME" && printf '%s\n' "$ax_current" > "$3.new") &&
      mv "$3.new" "$3" || return 1
  fi
  owe "aptxhd: codec properties" &&
    "$AX_RP" -n "$1" "$2" && [ "$(ax_runtime_prop "$1")" = "set:$2" ]
}
ax_runtime_restore() {
  [ -f "$3" ] || return 0
  ax_saved=$(cat "$3") && ax_current=$(ax_runtime_prop "$1") || return 1
  if [ "$ax_current" = "set:$2" ] && [ "$ax_saved" != "$ax_current" ]; then
    case "$ax_saved" in
      unset) "$AX_RP" -n --delete "$1" || return 1 ;;
      set:*) "$AX_RP" -n "$1" "${ax_saved#set:}" || return 1 ;;
      *) return 1 ;;
    esac
    [ "$(ax_runtime_prop "$1")" = "$ax_saved" ] || return 1
  fi
  rm -f "$3"
}
ax_runtime_off() {
  ax_restore_ok=1
  ax_runtime_restore "$AX_PRI" 4001 "$AX_RUNTIME/priority" || ax_restore_ok=0
  # Uninstall can run without real_ident. The backup path identifies the writer.
  ax_runtime_restore "$AX_PROP" "$AX_U1_CAP" "$AX_RUNTIME/offload" || ax_restore_ok=0
  ax_runtime_restore "$AX_PROP" "$AX_B_CAP" "$AX_RUNTIME/offload-b" || ax_restore_ok=0
  [ "$ax_restore_ok" = 1 ]
}

ax_bt_pid() (
  ax_pid=$(pidof com.android.bluetooth)
  case "$ax_pid" in ''|*[!0-9]*) exit 1 ;; esac
  echo "$ax_pid"
)
ax_bt_mapped() (
  ax_map_inode=$(stat -L -c %i "/proc/$1/root$AX_LIB") &&
    awk -v inode="$ax_map_inode" '$5 == inode && $2 ~ /x/ && $6 ~ /\/libbluetooth_jni[.]so$/ { found=1 } END { exit !found }' \
      "/proc/$1/maps"
)
aptxhd_is_on() (
  ax_profile && [ "$(ax_file_hash "$AX_LIB" 2>/dev/null)" = "$AX_PATCHED_HASH" ] && ax_owned "$(ax_target)" || exit 1
  ax_readonly "$(ax_target)" && [ "$(getprop "$AX_PROP")" = "$AX_CAP" ] || exit 1
  [ "$AX_PRIORITY" = - ] && exit 0
  [ "$(getprop "$AX_PRI")" = "$AX_PRIORITY" ] && ax_pid=$(ax_bt_pid) &&
    ax_same_file "/proc/$ax_pid/root$AX_LIB" "$AX_IMAGE" && ax_bt_mapped "$ax_pid"
)
aptxhd_check_u1() (
  ax_profile && [ "$AX_PRIORITY" != - ] && ax_init_namespace && ax_owned "$(ax_target)" || exit 0
  aptxhd_is_on && exit 0
  if ax_pid=$(ax_bt_pid) && ax_bt_mapped "$ax_pid" &&
     [ "$(ax_file_hash "/proc/$ax_pid/root$AX_LIB")" = "$AX_STOCK_HASH" ] &&
     [ "$(ax_bt_pid)" = "$ax_pid" ]; then
    log "aptxhd: Bluetooth still mapped stock after restart; rolling back aptX HD"
    if aptxhd_off; then
      log "aptxhd: rollback complete; turn Bluetooth off and on to reload the restored codec properties"
    else
      log "aptxhd: rollback incomplete; reboot with aptX HD unpicked"
    fi
    (umask 077; mkdir -p "$AX_RUNTIME" && : > "$AX_RUNTIME/bind-failed")
  else
    log "aptxhd: Bluetooth mapping pending; verify when Bluetooth is on"
  fi
)

aptxhd_apply() {
  ax_init_namespace || { log "aptxhd: apply needs init's mount namespace"; return 1; }
  ax_reason=$(aptxhd_why)
  [ -z "$ax_reason" ] && ax_profile || { log "aptxhd: skipped: $ax_reason"; return 1; }
  ax_dst=$(ax_target)
  [ -n "$ax_dst" ] || return 1
  if ! ax_owned "$ax_dst"; then
    ! bound "$ax_dst" || return 1
    if [ "$(ax_file_hash "$AX_IMAGE" 2>/dev/null)" != "$AX_PATCHED_HASH" ]; then
      if ! ax_patch_copy "$AX_LIB" "$AX_IMAGE.new" || ! mv "$AX_IMAGE.new" "$AX_IMAGE"; then
        rm -f "$AX_IMAGE.new"
        log "aptxhd: could not build a copy with the expected hash; skipped"
        return 1
      fi
    fi
    chmod 644 "$AX_IMAGE" || return 1
    ax_label=$(ls -Z "$ax_dst") || ax_label=
    ax_label=${ax_label%% *}
    if [ -z "$ax_label" ] || [ "$ax_label" = '?' ] ||
       ! chown 0:0 "$AX_IMAGE" || ! set_meta "$AX_IMAGE" 644 "$ax_label"; then
      log "aptxhd: could not label the patched Bluetooth library; skipped"
      return 1
    fi
    owe "aptxhd: Bluetooth library" || return 1
    "$AX_BB" mount -i -o bind "$AX_IMAGE" "$ax_dst" ||
      { log "aptxhd: could not bind the patched Bluetooth library; skipped"; return 1; }
    if ! ax_owned "$ax_dst" || ! "$AX_BB" mount -i -o remount,bind,ro "$AX_IMAGE" "$ax_dst" ||
       ! ax_readonly "$ax_dst" || ! ax_owned "$ax_dst"; then
      ax_owned "$ax_dst" && umount -l "$ax_dst"
      log "aptxhd: could not verify the read-only bind; check the mount before retrying"
      return 1
    fi
    log "aptxhd: patched library staged; Bluetooth reloads it after the framework restart"
  elif ! ax_readonly "$ax_dst"; then
    log "aptxhd: existing bind is not verified read-only; unpick and apply before retrying"
    return 1
  fi
  log "aptxhd: verified read-only bind in init's mount namespace"
  # Migrate the old S918B override before saving the per-boot baseline.
  if { [ -f "$AX_UNDO" ] && ! ax_cap_off; } ||
     { [ "$AX_PRIORITY" != - ] && ! ax_runtime_set "$AX_PRI" "$AX_PRIORITY" "$AX_RUNTIME/priority"; } ||
     ! ax_runtime_set "$AX_PROP" "$AX_CAP" "$AX_OFFLOAD"; then
    aptxhd_off || log "aptxhd: rollback incomplete; reboot with aptX HD unpicked"
    log "aptxhd: failed to set the codec properties"
    return 1
  fi
  if dumpsys -t 2 audio | grep -q '^MultiSound, size:.*isEnabled:true'; then
    log "aptxhd: Separate app sound (MultiSound) is on: aptX HD hardware offload needs it off"
  fi
}
aptxhd_off() {
  ax_init_namespace || return 1
  ax_dst=$(ax_target)
  ax_removed=0
  if [ -n "$ax_dst" ] && ax_owned "$ax_dst"; then
    owe "aptxhd: Bluetooth library" || return 1
    if ! umount -l "$ax_dst" || ax_owned "$ax_dst"; then
      log "aptxhd: the patch is still bound; reboot or retry (property backups kept)"
      return 1
    fi
    ax_removed=1
  fi
  [ "$ax_removed" = 1 ] || [ -f "$AX_UNDO" ] ||
    [ -f "$AX_RUNTIME/priority" ] || [ -f "$AX_RUNTIME/offload" ] || [ -f "$AX_RUNTIME/offload-b" ] || return 0
  if [ "$ax_removed" = 0 ] && [ -n "$ax_dst" ] && bound "$ax_dst"; then
    log "aptxhd: a different mount covers the Bluetooth library; reboot to remove the previous bind (property backups kept)"
    return 1
  fi
  owe "aptxhd: codec properties" &&
    ax_runtime_off && { [ ! -f "$AX_UNDO" ] || ax_cap_off; } || {
    log "aptxhd: could not restore the codec properties (backups kept)"
    return 1
  }
  log "aptxhd: off; codec properties restored"
}

# Super steady's horizontal lock (camextras). Samsung Camera asks for it with Super steady = 2, which the
# S23's camera driver treats as plain Super steady: the picture turns with the phone. The S23's EIS v3
# stabilizer (Qualcomm) has horizon levelling, switched on by the EIS tuning (off for Super steady here)
# or by an app's HorizonLevelControl tag, which the S23 build never reads (it looks up the
# EnableInsensorZoom tag ID instead), and Samsung's S23 driver maps nothing to it. Make a copy of the
# phone's own EIS v3 node where that tag check becomes: if CheckSuperSteadyMode() is 2, set the
# levelling enable field, else use the tuning. The algorithm then levels with the accelerometer (its
# default angles), but clamps the correction to the tuning's per-sensor maximum: 8 degrees on the S23,
# so a 30-degree tilt kept 22 (ha_patch lifts it to 30). Found by instructions, so any build with the
# same code works. Bound like tenbit's.
HL_LIB=/vendor/lib64/camera/components/com.qti.node.eisv3.so
# hl_find FILE: "S 0x.." the tag check, "F 0x.." its found branch (mov w8; mov w0,#enable; ...),
# "J 0x.." the use-tuning join (after a bl: mov w21,wzr; mov w19,#1), "C 0x.." in CheckSuperSteadyMode
hl_find() {
  od -An -v -tx4 -w4 "$1" | awk '
    { w[NR] = $1 }
    END {
      for (i = 1; i + 9 <= NR; i++) {
        if (w[i] ~ /^[9bdf]0....[02468ace]3$/ && w[i+1] == "f9405ac4" && w[i+2] ~ /^91...[048c]63$/ && w[i+3] == "aa1f03e0" &&
            w[i+4] == "52800042" && w[i+5] == "2a1f03e5" && w[i+6] == "b8414473" && w[i+7] == "32030261" &&
            w[i+8] ~ /^94/ && w[i+9] ~ /^b4/) printf "S 0x%x\n", (i - 1) * 4
        if (w[i] ~ /^52[89a-f]...[02468ace]8$/ && w[i+1] ~ /^52[89a-f]...[02468ace]0$/ && w[i+2] == "2a1f03f5" &&
            w[i+3] == "52800033" && w[i+4] == "b8286b96" && w[i+6] == "b8206b98") printf "F 0x%x\n", (i - 1) * 4
        if (w[i] ~ /^94/ && w[i+1] == "2a1f03f5" && w[i+2] == "52800033") printf "J 0x%x\n", i * 4
        if (w[i] == "b8410468" && w[i+1] == "f9405804" && w[i+2] == "aa1f03e0" && w[i+3] == "32040901" && w[i+4] ~ /^94/) {
          for (k = i; k > i - 24 && k > 0; k--) if (w[k] == "d503233f") break
          if (w[k] == "d503233f") printf "C 0x%x\n", (k - 1) * 4 }
      }
    }'
}
# hl_patch STOCK OUT: write the patched copy; says why not on failure
hl_patch() {
  F=$1; O=$2; m=$(hl_find $F)
  for k in S F C; do [ "$(echo "$m" | grep -c "^$k ")" = 1 ] || { echo "its EIS code differs (part $k found $(echo "$m" | grep -c "^$k ") times)"; return 1; }; done
  S=$(($(echo "$m" | awk '$1=="S"{print $2}'))); FB=$(($(echo "$m" | awk '$1=="F"{print $2}'))); C=$(($(echo "$m" | awk '$1=="C"{print $2}')))
  J=""; for j in $(echo "$m" | awk '$1=="J"{print $2}'); do [ $((j)) -gt $S ] && [ $((j)) -lt $((S + 0x200)) ] && [ $((j)) != $((FB + 8)) ] && J=$((j)); done
  [ -n "$J" ] && [ $FB -gt $S ] && [ $FB -lt $J ] || { echo "its EIS code is laid out differently"; return 1; }
  EN=$(((0x$(tb_rd $F $((FB + 4)) 4) >> 5) & 0xffff))   # the enable field's offset, from "mov w0, #offset"
  cp $F $O || { echo "no room for a copy"; return 1; }
  tb_wr $O $S 0xaa1603e0                                                   # mov x0, x22 (the node)
  tb_wr $O $((S + 4)) $((0x94000000 | ((C - S - 4) / 4 & 0x3ffffff)))      # bl CheckSuperSteadyMode
  tb_wr $O $((S + 8)) 0x7100081f                                           # cmp w0, #2
  tb_wr $O $((S + 12)) $((0x54000001 | (((J - S - 12) / 4 & 0x7ffff) << 5)))   # b.ne tuning
  tb_wr $O $((S + 16)) $((0x52800008 | (EN << 5)))                        # mov w8, #enable field
  tb_wr $O $((S + 20)) 0x52800029                                          # mov w9, #1
  tb_wr $O $((S + 24)) 0xb8286b89                                          # str w9, [x28, x8]
  tb_wr $O $((S + 28)) $(tb_b $((S + 28)) $J)                              # b tuning join
  printf 'check at 0x%x, enable field 0x%x' $S $EN
}
# The stabilizer itself (com.qti.eisv3.so) reads that maximum once per sensor slot while it starts:
# 16 loads of [xN, #596] in one tight run (the only other such load is in a debug dump, far away),
# each then turned into radians. ha_patch makes a copy where each load is "fmov sN, #30.0".
HA_LIB=/vendor/lib64/camera/components/com.qti.eisv3.so
# ha_patch STOCK OUT: write the copy with the 30-degree cap; says why not on failure
ha_patch() {
  F=$1; O=$2
  offs=$(od -An -v -tx4 -w4 "$F" | awk '
    /^ *bd425[4-7]/ { a = (NR - 1) * 4                       # ldr sN, [xM, #596]
      if (cnt && a - last > 128) { if (cnt == 16) print run; run = ""; cnt = 0 }
      run = run " " a; cnt++; last = a }
    END { if (cnt == 16) print run }')
  [ "$(echo "$offs" | grep -c .)" = 1 ] && [ "$(echo $offs | wc -w)" = 16 ] || { echo "its stabilizer code differs"; return 1; }
  cp $F $O || { echo "no room for a copy"; return 1; }
  for a in $offs; do tb_wr $O $a $((0x1e27d000 | (0x$(tb_rd $F $a 4) & 31))); done   # fmov sN, #30.0
  echo "levelling up to 30 degrees"
}
# The preview runs its own stabilizer pair (EIS v2: node and com.qti.eisv2.so). Its node is newer code:
# a GetHorizonLevelingOverride that copies the tag's enable and maximum into the per-sensor block if the
# tag is found, else only logs "Use tuning". hl2_patch replaces that log with: if CheckSuperSteadyMode()
# is 2, enable = 1 and maximum = 30. Its stabilizer takes ha_patch as is (same 16-load run).
HL2_LIB=/vendor/lib64/camera/components/com.qti.node.eisv2.so
HA2_LIB=/vendor/lib64/camera/components/com.qti.eisv2.so
# hl2_find FILE: "L 0x.." the tag lookup's "ldr x4,[x30,#144]" (then "P 0x.." the ldr x30,[sp,#..] before
# it), "F 0x.." the found path's two stores, "T 0x.." each tuning join, "C 0x.." CheckSuperSteadyMode
hl2_find() {
  od -An -v -tx4 -w4 "$1" | awk '
    { w[NR] = $1 }
    END {
      for (i = 1; i + 9 <= NR; i++) {
        if (w[i] == "f9404bc4" && w[i+1] ~ /^91...063$/ && w[i+2] == "aa1f03e0" && w[i+3] == "52800042" && w[i+4] == "2a1f03e5" &&
            w[i+5] ~ /^b84184/ && w[i+6] ~ /^320301/ && w[i+7] ~ /^94/ && w[i+8] ~ /^b4/) {
          printf "L 0x%x\n", (i - 1) * 4
          for (k = i - 1; k > i - 12; k--) if (w[k] ~ /^f94.....$/ && w[k] ~ /fe$/) { printf "P 0x%x\n", (k - 1) * 4; break } }
        if (w[i] ~ /^529....d$/ && w[i+1] ~ /^529....c$/ && w[i+2] == "f9006bff" && w[i+3] == "52800033" &&
            w[i+4] == "b82d6a99" && w[i+5] == "b82c6a95") printf "F 0x%x\n", (i - 1) * 4
        if (w[i] == "f9006bff" && w[i+1] == "52800033") printf "T 0x%x\n", (i - 1) * 4
        if (w[i] == "b8410468" && w[i+1] == "32040901" && w[i+2] ~ /^94/) {
          for (k = i; k > i - 24 && k > 0; k--) if (w[k] == "d503233f") break
          if (w[k] == "d503233f") printf "C 0x%x\n", (k - 1) * 4 }
      }
    }'
}
# hl2_patch STOCK OUT: write the patched copy; says why not on failure
hl2_patch() {
  F=$1; O=$2; m=$(hl2_find $F)
  for k in L P F C; do [ "$(echo "$m" | grep -c "^$k ")" = 1 ] || { echo "its preview EIS code differs (part $k found $(echo "$m" | grep -c "^$k ") times)"; return 1; }; done
  L=$(($(echo "$m" | awk '$1=="L"{print $2}'))); P=$(($(echo "$m" | awk '$1=="P"{print $2}')))
  FB=$(($(echo "$m" | awk '$1=="F"{print $2}'))); C=$(($(echo "$m" | awk '$1=="C"{print $2}')))
  cb=$((0x$(tb_rd $F $((L + 32)) 4)))                                     # cbz x0, N
  N=$(((cb >> 5) & 0x7ffff)); [ $N -ge 262144 ] && N=$((N - 524288)); N=$((L + 32 + N * 4))
  T=""; for t in $(echo "$m" | awk '$1=="T"{print $2}'); do [ -z "$T" ] && [ $((t)) -gt $N ] && [ $((t)) -lt $((N + 0x200)) ] && T=$((t)); done
  [ -n "$T" ] && [ $((T - N)) -ge 48 ] && [ $FB -gt $L ] && [ $FB -lt $N ] || { echo "its preview EIS code is laid out differently"; return 1; }
  SL=$((((0x$(tb_rd $F $P 4)) >> 10 & 0xfff) * 8))                        # the node's stack slot
  EN=$(((0x$(tb_rd $F $FB 4) >> 5) & 0xffff)); MX=$(((0x$(tb_rd $F $((FB + 4)) 4) >> 5) & 0xffff))
  cp $F $O || { echo "no room for a copy"; return 1; }
  tb_wr $O $N $((0xf94003e0 | (SL / 8) << 10))                            # ldr x0, [sp, #node]
  tb_wr $O $((N + 4)) 0xf9404800                                           # ldr x0, [x0, #144]
  tb_wr $O $((N + 8)) $((0x94000000 | ((C - N - 8) / 4 & 0x3ffffff)))      # bl CheckSuperSteadyMode
  tb_wr $O $((N + 12)) 0x7100081f                                          # cmp w0, #2
  tb_wr $O $((N + 16)) $((0x54000001 | (((T - N - 16) / 4 & 0x7ffff) << 5)))   # b.ne tuning
  tb_wr $O $((N + 20)) $((0x52800008 | (EN << 5)))                        # mov w8, #enable field
  tb_wr $O $((N + 24)) 0x52800029                                          # mov w9, #1
  tb_wr $O $((N + 28)) 0xb8286a89                                          # str w9, [x20, x8]
  tb_wr $O $((N + 32)) $((0x52800008 | (MX << 5)))                        # mov w8, #maximum field
  tb_wr $O $((N + 36)) 0x52a83e09                                          # mov w9, #30.0
  tb_wr $O $((N + 40)) 0xb8286a89                                          # str w9, [x20, x8]
  tb_wr $O $((N + 44)) $(tb_b $((N + 44)) $T)                              # b tuning
  printf 'check at 0x%x, enable field 0x%x' $N $EN
}
# target:copy:patcher. The record-side node copy is the one levelling needs; the others widen it
HL_SET="$HL_LIB:hlock:hl_patch $HA_LIB:hlalgo:ha_patch $HL2_LIB:hl2node:hl2_patch $HA2_LIB:hl2algo:ha_patch"
hl_unbind() {
  for e in $HL_SET; do t=${e%%:*}; while bound $t; do umount $t || return 1; done; done
}
hl_bind() {
  hl_unbind || return 1
  for e in $HL_SET; do t=${e%%:*}; c=${e#*:}; c=$V/${c%%:*}.so
    [ ! -f $c ] || mount -o bind,ro $c $t || return 1; done
}
# hl_ours: every copy we have is bound, and every target without a copy is stock and known not to patch
hl_ours() {
  for e in $HL_SET; do t=${e%%:*}; n=${e#*:}; n=${n%%:*}
    if [ -f $V/$n.so ]; then bound $t && [ "$(md5 $t)" = "$(md5 $V/$n.so)" ] || return 1
    else ! bound $t && [ "$(cat $V/$n.src 2>/dev/null)" = "$(md5 $t)" ] || return 1; fi
  done
}
hlock_prep() {   # gets the patched copies ready; cam_apply binds and checks them
  [ -f $V/hlock.so ] && hl_ours && { log "camextras: horizontal lock levelling already on"; return 0; }
  for e in $HL_SET; do t=${e%%:*}; n=${e#*:}; n=${n%%:*}
    bound $t || continue
    [ -f $V/$n.so ] && [ "$(md5 $t)" = "$(md5 $V/$n.so)" ] ||
      { log "camextras: something else is bound over $t; horizontal lock won't level"; return 1; }
  done
  # some of our copies are on (an older version, or an earlier failure): take them off, then redo all
  if bound $HL_LIB || bound $HA_LIB || bound $HL2_LIB || bound $HA2_LIB; then
    tb_restart hl_unbind || { log "camextras: couldn't take the old levelling copies off"; return 1; }
  fi
  for e in $HL_SET; do t=${e%%:*}; n=${e#*:}; p=${n#*:}; n=${n%%:*}
    s=$(md5 $t); [ -n "$s" ] || continue
    [ "$(cat $V/$n.src 2>/dev/null)" = "$s" ] && continue   # (re)make a copy only for a new stock file; remember failures too
    rm -f $V/$n.so
    if r=$($p $t $V/$n.tmp); then mv $V/$n.tmp $V/$n.so; log "camextras: patched copy of ${t##*/} made ($r)"
    else rm -f $V/$n.tmp; log "camextras: ${t##*/}: $r"; fi
    echo $s > $V/$n.src
  done
  [ -f $V/hlock.so ] || { log "camextras: horizontal lock shows but won't level"; return 1; }
  for e in $HL_SET; do n=${e#*:}; c=$V/${n%%:*}.so
    [ -f $c ] && { chown 0:0 $c; chmod 644 $c; chcon u:object_r:vendor_file:s0 $c; }; done
  CAM_ON="$CAM_ON hl"
}
hl_desc() {
  echo "recording up to $(bound $HA_LIB && echo 30 || echo 8) degrees, preview $(bound $HL2_LIB && { bound $HA2_LIB && echo "up to 30" || echo "up to 8"; } || echo "not levelled")"
}

# Audio Eraser (Gallery > video > Edit > Audio eraser). The S23's video editor engine was built with
# its audio scanner compiled out ("AudioScanner is not supported"), and the S23 lacks the S24's
# sound-separation libraries and models. Only Gallery's video editor loads the engine.
AE_LIBS="libsbs.so libtensorflowlite_gpu_delegate.so libmultisourceseparator.so libmultisourceseparator.audio.samsung.so"
AE_ETC="public.libraries-audio.samsung.txt mss_v0.23.0_VMWO_2_fp32.sorione fastScanner.tflite"
VE=libveframework.videoeditor.samsung.so
audioeraser_stage() {
  pl_check audioeraser $AE_LIBS $AE_ETC $VE || return 1
  ff_set AUDIO_CONFIG_MULTISOURCE_SEPARATOR '{FastScanning_6, SourceSeparator_4, Version_1.3.0}'
  for f in $AE_LIBS; do stage lib64 $PL/audioeraser/$f; done
  for f in $AE_ETC; do stage etc $PL/audioeraser/$f; done
  return 0
}
audioeraser_bind() {
  bind_file $PL/audioeraser/$VE /system/lib64/$VE system_lib_file && am force-stop com.sec.android.app.vepreload
  log "audioeraser: S24 video editor engine, sound-separation libraries and models on"
}

# Adaptive Color Tone (Settings > Display). Samsung compiled the S23's Settings to report it as
# unsupported (SecEADPreferenceController.getAvailabilityStatus() returns 3): patch that byte in a RAM
# copy of Settings, and add the S24's colour-tone service (com.samsung.android.sead), which drives the
# display from the S23's own colour light sensor.
EAD=EnvironmentAdaptiveDisplay
EAD_PERM=privapp-permissions-com.samsung.android.sead.xml
colortone_stage() {
  pl_check colortone $EAD.apk $EAD_PERM || return 1
  [ -z "$(ead_row)" ] || [ -f $D/files/SecSettings-ead-$(getprop ro.build.PDA).patch ] || fail "colortone: files/SecSettings-ead-$(getprop ro.build.PDA).patch missing"
  [ -f /system/priv-app/$EAD/$EAD.apk ] || stage priv-app/$EAD $PL/colortone/$EAD.apk
  stage etc/permissions $PL/colortone/$EAD_PERM
  return 0
}
# Settings gets one bind, never one on top of another (issues #77, #79). A bind made from a file in /data joins
# /data's mount peer group (Android mounts /data shared), so a second bind made on top of it is copied by the
# kernel onto the first one's source as well: highlights' copy ended up mounted over colortone's patched file
# in /data/adb/s23tweaks/payload/colortone, until a reboot. That file then can't be replaced or deleted, and a
# mount under /data/adb shows to every app. highlights' copy already holds colortone's patch, so it goes on
# alone. The same goes for the other binds that can follow one of ours on the same file (bind_file, nronly).
# settings_off STOCK_MD5: take the module's binds off Settings until the phone's own file shows. Lazily (-l):
# Settings and the apps that loaded its resources keep the APK open, and the framework restart owed for the
# change lets them go.
settings_off() {
  so_n=0; while [ "$(md5 $SETTINGS)" != "$1" ] && covered $SETTINGS && [ $so_n -lt 5 ]; do umount -l $SETTINGS || break; so_n=$((so_n+1)); done
  so_n=0; while bound $PL/colortone/SecSettings.apk && [ $so_n -lt 5 ]; do umount -l $PL/colortone/SecSettings.apk || break; so_n=$((so_n+1)); done
  [ "$(md5 $SETTINGS)" = "$1" ]
}
# An older version stacked highlights' copy on colortone's bind: put that same copy back on its own, before
# colortone_bind and highlights_bind look (they then find it in place and leave it). Left as it is when what
# shows isn't highlights' copy, which this can't tell apart from someone else's bind.
settings_unstack() {
  CT=$PL/colortone/SecSettings.apk; P=$PL/highlights/SecSettings.apk
  bound $CT || on_bind $SETTINGS || return 0
  set -- $(nh_row); [ -n "$2" ] && [ -f $P ] && [ "$(md5 $SETTINGS)" = "$(md5 $P)" ] || return 0
  owe "Settings: one bind instead of two"
  settings_off $2 || fail "Settings: couldn't take the two binds an earlier version stacked off; reboot, then apply"
  set_meta $P 644 u:object_r:system_file:s0
  mount -o bind,ro $P $SETTINGS || fail "highlights: bind $SETTINGS"
  am force-stop com.android.settings
  log "Settings: colortone's and highlights' binds, stacked by an earlier version, are one bind now (it has both patches)"
}
colortone_bind() {
  sm=$(md5 $SETTINGS)
  set -- $(ead_row); eb=$1; SETTINGS_STOCK_MD5=${2:-none}; SETTINGS_EAD_MD5=${3:-none}
  set -- $(nh_row); NHM=${3:-none}; NHE=${5:-none}   # highlights patches this same APK, on top of ours
  if [ "$sm" = $SETTINGS_EAD_MD5 ] || [ "$sm" = $NHE ]; then :   # an earlier apply this boot had the right layer
    :
  else
    if [ "$sm" = $NHM ]; then
      # a highlights-only bind from an earlier apply in this boot: drop it and rebuild from stock, so
      # highlights_bind can make its copy from ours below (the two touch different bytes of the dex)
      owe "colortone: Settings"
      settings_off $SETTINGS_STOCK_MD5
      sm=$(md5 $SETTINGS)
    fi
    if [ "$sm" != $SETTINGS_STOCK_MD5 ]; then
      log "colortone: Settings isn't the $(ead_builds) build, so the Adaptive color tone switch stays hidden"; return
    fi
    P=$PL/colortone/SecSettings.apk   # the patched copy stays on storage and is reused at the next boot
    if [ "$(md5 $P)" != $SETTINGS_EAD_MD5 ]; then
      cp $SETTINGS $P.new
      grep -v '^#' $D/files/SecSettings-ead-$eb.patch | tr -d '\r' | while read off oct; do
        printf "\\$oct" | dd of=$P.new bs=1 seek=$off conv=notrunc 2>/dev/null; done
      [ "$(md5 $P.new)" = $SETTINGS_EAD_MD5 ] || { rm -f $P.new; fail "colortone: Settings patch gave the wrong file"; }
      mv $P.new $P || { rm -f $P.new; fail "colortone: couldn't replace $P"; }   # else the bind below would show the old one
    fi
    set_meta $P 644 u:object_r:system_file:s0
    owe "colortone: Settings"
    mount -o bind,ro $P $SETTINGS || fail "colortone: bind $SETTINGS"
    am force-stop com.android.settings
  fi
  log "colortone: Adaptive color tone on (Settings > Display)"
}
# Its page is hidden because the bool that getAvailabilityStatus() reads is false, so patch the return
# value instead of the resource: the arsc differs per build, the dex differs only in that literal.
highlights_bind() {
  sm=$(md5 $SETTINGS)
  set -- $(nh_row); eb=$1; stock=${2:-none}; nhm=${3:-none}; ead=${4:-none}; nhe=${5:-none}
  [ -z "$eb" ] && { log "highlights: Settings isn't the $(nh_builds) build, so its page stays hidden"; return; }
  P=$PL/highlights/SecSettings.apk
  case $sm in
    $nhm|$nhe) return 0 ;;   # bound by an earlier apply this boot
    $stock) pf=$D/files/SecSettings-nh-$eb.patch; want=$nhm ;;
    $ead) pf=$D/files/SecSettings-nh-ead-$eb.patch; want=$nhe ;;   # colortone is bound: our copy is made from colortone's
    *) log "highlights: Settings isn't the $eb or colortone build, so its page stays hidden"; return ;;
  esac
  if [ "$(md5 $P)" != $want ]; then   # the patched copy stays on storage and is reused at the next boot, as colortone's is
    mkdir -p $PL/highlights
    rm -f $P.new; cp $SETTINGS $P.new
    grep -v '^#' $pf | tr -d '\r' | while read off oct; do
      printf "\\$oct" | dd of=$P.new bs=1 seek=$off conv=notrunc 2>/dev/null; done
    [ "$(md5 $P.new)" = $want ] || { rm -f $P.new; fail "highlights: Settings patch gave the wrong file"; }
    mv $P.new $P || { rm -f $P.new; fail "highlights: couldn't replace $P"; }
  fi
  set_meta $P 644 u:object_r:system_file:s0
  owe "highlights: Settings"
  # colortone's bind comes off first: ours has its patch too, and on top of it the kernel would copy ours onto
  # colortone's file in /data as well (see settings_off)
  settings_off $stock || fail "highlights: couldn't take colortone's Settings bind off; reboot, then apply"
  mount -o bind,ro $P $SETTINGS || fail "highlights: bind $SETTINGS"
  am force-stop com.android.settings
  log "highlights: its page is on (Settings > Notifications > Advanced settings)"
}
cam24fps_bind() {
  set -- $(cam24_row)
  if [ -z "$1" ]; then
    log "profps: this Camera APK isn't one the frame-rate patch was made for (Camera 17.0.00.43 of $(cam24_builds)); the XML frame rates still apply, 24 fps and the 10x stay hidden"; return 0
  fi
  pm path com.sec.android.app.camera 2>/dev/null | grep -q "^package:$CAM_APK$" ||
    { log "profps: Samsung Camera is updated from the Galaxy Store; the XML frame rates still apply, 24 fps and the 10x stay hidden until its updates are uninstalled"; return 0; }
  CAM_STOCK_MD5=$1; CAM_PATCHED_MD5=$2; cpf=$3
  [ -f $D/files/$cpf ] || { log "profps: patch file $cpf is missing; the XML frame rates still apply, 24 fps and the 10x stay hidden"; return 0; }
  cm=$(md5 $CAM_APK)
  if [ "$cm" = $CAM_PATCHED_MD5 ]; then :   # already patched (an earlier apply this boot)
  else
    mkdir -p $PL/cam24fps
    P=$PL/cam24fps/SamsungCamera.apk   # patched copy stays on storage and is reused at the next boot
    if [ "$(md5 $P)" != $CAM_PATCHED_MD5 ]; then
      cp $CAM_APK $P.new
      grep -v '^#' $D/files/$cpf | tr -d '\r' | while read off oct; do
        printf "\\$oct" | dd of=$P.new bs=1 seek=$off conv=notrunc 2>/dev/null; done
      if [ "$(md5 $P.new)" != $CAM_PATCHED_MD5 ]; then
        rm -f $P.new
        log "profps: the Camera patch didn't match this APK; the XML frame rates still apply, 24 fps and the 10x stay hidden"; return 0
      fi
      mv $P.new $P
    fi
    set_meta $P 644 u:object_r:system_file:s0
    owe "profps: Camera"
    mount -o bind,ro $P $CAM_APK || fail "profps: bind $CAM_APK"
    am force-stop com.sec.android.app.camera
  fi
  if grep -q BACK_SECOND_TELE $D/files/$cpf 2>/dev/null; then
    log "profps: 24 fps in standard Video, extra Pro video rates, 10x at 25/48/50 and Slow motion 4K120/FHD120 on"
  else
    log "profps: 24 fps in standard Video, extra Pro video rates and Slow motion 4K120/FHD120 on; this Camera patch doesn't unhide the 10x"
  fi
}

# Now Brief, Creative Studio, Call Assist: the S24 firmware ships newer builds of these three apps.
# Bind each S24 APK over the S23 firmware copy and drop its parse-cache entry (the cache is keyed on
# the folder's time, so the new APK would be ignored), then the framework restart rescans them.
# Samsung's installer refuses these platform-signed builds as normal updates. Side effect: a newer
# firmware copy replaces any Galaxy Store update of Personal Data Intelligence; after a reboot without
# this tweak, Galaxy Store offers its update again.
GAI_APPS="priv-app/SamsungSmartSuggestions app/SketchBook priv-app/CallAssistant"
galaxyai_stage() {
  for p in $GAI_APPS; do n=${p#*/}
    pl_check galaxyai $n.apk || return 1
    [ -f /system/$p/$n.apk ] || { log "galaxyai: this phone has no /system/$p/$n.apk; skipped"; return 1; }
  done
  ff_set FRAMEWORK_SUPPORT_PERSONALIZED_DATA_CORE TRUE; ff_set FRAMEWORK_CONFIG_NOW_NUDGE_VERSION 2
  ff_set COMMON_CONFIG_AI_VERSION 20263
  c2pa_stage
  return 0
}
# AI version 20263 also makes the S23's Visual Cloud Core pick its "V2" C2PA adapter (>= 20261), whose
# four natives the S23's V1 libC2paDps.camera.samsung.so lacks: it crashed with UnsatisfiedLinkError
# C2paLib.getVersion() (issue #19). floating_feature.xml is parsed in zygote, so the key can't be hidden
# from that one app. files/libC2paDps-shim.so (src/c2pashim) goes over the library instead: it maps the
# four V2 calls onto the V1 ones and forwards the rest to the original, added beside it as
# libC2paDps_s23.camera.samsung.so. Skipped when the phone's library already has the V2 calls.
C2PA=/system/lib64/libC2paDps.camera.samsung.so; C2PA_ORIG=$V/libC2paDps_s23.camera.samsung.so; C2PA_SHIM=$V/libC2paDps-shim.so
c2pa_stage() {
  c2pa=0
  [ -f $C2PA ] && [ -f $D/files/libC2paDps-shim.so ] || return 1
  # the firmware's library, not the shim of an earlier apply: bound by us, or the same size. A module update in this
  # boot can bring a shim of another size: the size alone took the old shim for the firmware's library, found the
  # V2 calls in it and left that old shim bound (#79)
  if ! { covered $C2PA && mnt_roots $C2PA | tail -n 1 | grep -qE '/libC2paDps-shim\.so(//deleted)?$'; } && ! same_size $C2PA $D/files/libC2paDps-shim.so; then
    grep -q C2paLib_getVersion $C2PA && { log "galaxyai: this firmware's C2PA library already has the V2 calls; left as is"; return 1; }
    cp $C2PA $C2PA_ORIG || return 1
  fi
  [ -s $C2PA_ORIG ] || return 1
  # Copied only when it isn't the same already. From the second apply of a boot on, this is the file bound over
  # $C2PA: copying it again wrote the bound library afresh (its time changed, which reads as a changed mount in
  # fw_sig), so every apply with galaxyai restarted the framework. A different one goes in as a new file (renamed
  # over the name): the file that is bound is what apps have loaded, and writing into it changed their code under
  # them. galaxyai_bind then takes the old one off and binds the new one.
  if ! cmp -s $D/files/libC2paDps-shim.so $C2PA_SHIM; then
    cp $D/files/libC2paDps-shim.so $C2PA_SHIM.new && mv -f $C2PA_SHIM.new $C2PA_SHIM || { rm -f $C2PA_SHIM.new; return 1; }
  fi
  stage lib64 $C2PA_ORIG
  c2pa=1
}
galaxyai_bind() {
  for p in $GAI_APPS; do n=${p#*/}
    bind_file $PL/galaxyai/$n.apk /system/$p/$n.apk system_file && rm -f /data/system/package_cache/*/$n-16-*
  done
  if [ "${c2pa:-0}" = 1 ] && [ -f /system/lib64/${C2PA_ORIG##*/} ]; then
    # a new shim (c2pa_stage): the old one may be bound with the same size, which bind_file would leave on
    if covered $C2PA && ! cmp -s $C2PA $C2PA_SHIM; then
      owe "galaxyai: C2PA library"; n=0; while covered $C2PA && [ $n -lt 5 ]; do umount -l $C2PA || break; n=$((n+1)); done
    fi
    bind_file $C2PA_SHIM $C2PA system_lib_file
  fi
  log "galaxyai: S24 Now Brief (Personal Data Intelligence), Creative Studio and Call Assist on"
}
# Settings search: the S24's Settings search app (com.android.settings.intelligence, same signature).
# Its new search bar shows; the semantic ("natural language") answers stay off, because they need
# Samsung's Semantic Search Core 4.x and both phones ship only a 1.0 stub.
SSI=priv-app/SecSettingsIntelligence
settingssearch_stage() {
  pl_check settingssearch SecSettingsIntelligence.apk || return 1
  [ -f /system/$SSI/SecSettingsIntelligence.apk ] || { log "settingssearch: this phone has no /system/$SSI; skipped"; return 1; }
  return 0
}
settingssearch_bind() {
  bind_file $PL/settingssearch/SecSettingsIntelligence.apk /system/$SSI/SecSettingsIntelligence.apk system_file &&
    rm -f /data/system/package_cache/*/SecSettingsIntelligence-16-*
  log "settingssearch: S24 Settings search on"
}

# Call screening (Phone app). Needs Samsung Language Core (com.samsung.android.offline.languagemodel);
# the S23 firmware has none and Galaxy Store refuses the S23 (9908). Install the real one (Samsung-signed)
# as an ordinary app. Persistent (survives reboot); undo with pm uninstall $LC_PKG (not
# uninstall-system-updates: it isn't an update of a system app here). Its 3.1 GB download comes in two parts (GitHub caps a file at 2 GB)
# and is deleted once installed. What works: screening, the greeting, the voice message and the AI
# summary (with this exact build, the one on APKMirror; another build's summary failed). AI replies
# untested. See docs/findings.md.
LC_PKG=com.samsung.android.offline.languagemodel
LC_APK=languagecore-4.0.01.24.apk
LC_MD5=994620f3071706391d17ff132ea16c42
lc_ok() { [ "$(lc_installed)" -ge 400000000 ] 2>/dev/null; }
lc_installed() {   # Language Core's versionCode (nothing when it isn't installed); probe and status read it from their package list
  if [ -n "$PKGS" ]; then
    pkg_has $LC_PKG || return 0
    li_v=$(pkg_code $LC_PKG); [ -n "$li_v" ] && { echo "$li_v"; return 0; }
    # in the list, but no number came out of it: ask the phone, as an apply does
  fi
  dumpsys package $LC_PKG 2>/dev/null | grep -m1 -oE 'versionCode=[0-9]+' | cut -d= -f2
}
callscreen_apply() {
  lc_ok && { log "callscreen: Language Core $(lc_installed) already installed"; return 0; }
  A=$PL/callscreen/$LC_APK
  [ -f $A ] || { log "callscreen: its download isn't there; skipped"; return 1; }
  [ "$(md5 $A)" = $LC_MD5 ] || { rm -rf $PL/callscreen; log "callscreen: the download is damaged; deleted, apply again to fetch it"; return 1; }
  log "callscreen: installing Samsung Language Core 4.0.01.24 (a minute or two)"
  # The installer can't read files under /data/adb, and streaming it through stdin fails: pm's -S size
  # is a 32-bit int and the APK is 3.1 GB ("Failed transaction"). Install it from /data/local/tmp, as a
  # hard link (the same /data): a 3.1 GB copy next to the download left too little room for the
  # installed 3.1 GB, and that install failed with the same "Failed transaction".
  T=/data/local/tmp/s23t-languagecore.apk; rm -f $T
  if ln $A $T 2>/dev/null; then need=3500000; else need=6800000; fi
  [ "$(df -k /data | awk 'NR == 2 {print $4}')" -gt $need ] || { rm -f $T; log "callscreen: needs $((need / 1000000)).$((need / 100000 % 10)) GB free to install Language Core (its download is kept: free some space and apply again); skipped"; return 1; }
  { [ -f $T ] || cp $A $T; } && chmod 644 $T && chcon u:object_r:shell_data_file:s0 $T && r=$(pm install -r $T 2>&1) || r="couldn't put it in /data/local/tmp: $r"
  rm -f $T
  case "$r" in
    *Success*) rm -rf $PL/callscreen; mkdir -p $V/undo; touch $V/undo/languagecore; log "callscreen: Language Core installed; turn on Phone > Settings > Call screening" ;;
    *) log "callscreen: install failed: $r" ;;
  esac
}

# weather: the lock screen Weather effect (rain, snow, fog or sun over the wallpaper, following Samsung
# Weather). The effect is SpriteWallpaper's WeatherWallpaperService and runs on the S23 as is, but the
# wallpaper editor (DressRoom) hides its Weather button unless LOCKSCREEN_CONFIG_WALLPAPER_STYLE has
# GENWEATHER and Samsung AI Core reports FEATURE_WALLPAPER/FEATURE_DOWNLOAD and its "visionlvm" model
# as downloaded. The S23 has no AI Core, so files/aicore-stub.apk (src/aicorestub; WX_VER = its
# versionCode) answers just those checks and runs nothing; the model only feeds the S25's AI-generated
# weather images, which the S23 can't make. A real AI Core, if installed, is left alone. The effect
# also needs the live wallpaper app enabled: debloat lists often disable it, and then Android drops the
# wallpaper ("WeatherWallpaperService is unavailable") and the lock screen goes black.
WX_PKG=com.samsung.android.aicore; WX_LIVE=com.samsung.android.wallpaper.live; WX_VER=2
WX_KEY=LOCKSCREEN_CONFIG_WALLPAPER_STYLE
wx_style() {   # the stock value plus GENWEATHER (the file may be our own copy, which has it already)
  v=$(grep -m1 -o "<SEC_FLOATING_FEATURE_$WX_KEY>[^<]*" $FF | cut -d'>' -f2 | tr ',' '\n' | grep -vx GENWEATHER | grep . | tr '\n' ',')
  echo "${v}GENWEATHER"
}
wx_code() { dumpsys package $WX_PKG 2>/dev/null | grep -m1 -oE 'versionCode=[0-9]+' | cut -d= -f2; }
wx_stub() { dumpsys package $WX_PKG 2>/dev/null | grep -q 'versionName=[^ ]*-s23tweaks'; }
wx_real() { pkg_has $WX_PKG && ! wx_stub; }
wx_live_off() { pm list packages -d --user 0 2>/dev/null | grep -qx "package:$WX_LIVE"; }
weather_apply() {   # after the framework restart, so the package manager is settled
  if wx_live_off; then pm enable --user 0 $WX_LIVE >/dev/null 2>&1 && log "weather: Samsung's live wallpaper app was disabled; turned it back on"; fi
  # A real AI Core answers the editor itself on phones Samsung ships the weather model for. On the S23
  # it asks for an add-on download that fails ("Timeout or response error", issue #40), so say so.
  if wx_real; then log "weather: Samsung's own AI Core is installed, so the stub isn't; if the lock screen editor's Weather asks to download an add-on and fails, uninstall Samsung AI Core (Settings > Apps) if Android allows it and apply again (a built-in AI Core can't be replaced yet)"
  elif [ "$(wx_code)" = $WX_VER ] && wx_stub; then :
  else
    T=/data/local/tmp/s23t-aicore-stub.apk   # the installer can't read files under /data/adb
    cp $D/files/aicore-stub.apk $T && chmod 644 $T && chcon u:object_r:shell_data_file:s0 $T && r=$(pm install -r $T 2>&1)
    case "$r" in *UPDATE_INCOMPATIBLE*) pm uninstall $WX_PKG >/dev/null 2>&1; r=$(pm install $T 2>&1) ;; esac   # signed by another build
    rm -f $T
    case "$r" in *Success*) ;; *) log "weather: couldn't install the AI Core stub: $r"; return 1 ;; esac
  fi
  log "weather: on; pick it in the lock screen editor (Wallpaper and style > Lock screen > Weather)"
}

# nowbriefnews: the News card in Now Brief. Now Brief (SmartSuggestions) fetches News only when Samsung
# News (com.samsung.android.app.spage) is installed and not turned off, the phone is online, and the SIM's
# country is on Samsung's list (news.ureca-lab.com supported-country: 110 countries, India and Canada
# among them). Samsung News isn't preinstalled on the S23, so this installs the real one from the Galaxy
# Store, as the Store would (installer com.sec.android.app.samsungapps, so the Store keeps it updated), and
# keeps it only if it carries Now Brief's own Samsung signature. Now Brief itself isn't changed. Audio
# Brief needs nothing from the module: Now Brief settings > Show Audio Brief button (shown when Galaxy AI
# speaks the phone's language). Persistent; unpicking uninstalls Samsung News if the module installed it.
NB_PKG=com.samsung.android.smartsuggestions; SN_PKG=com.samsung.android.app.spage
pkg_state() { dumpsys package $1 2>/dev/null | grep -m1 -E '^ +User 0: .*enabled=' | grep -oE 'enabled=[0-9]+' | cut -d= -f2; }
pkg_sig() { dumpsys package $1 2>/dev/null | grep -m1 -oE 'signatures:\[[0-9a-f][0-9a-f, ]*\]' | head -n 1; }   # not "past signatures:[]"
sn_ver() { dumpsys package $SN_PKG 2>/dev/null | grep -m1 -oE 'versionName=[^ ]+' | cut -d= -f2; }
sn_ok() { pkg_has $SN_PKG && case "$(pkg_state $SN_PKG)" in 2|3) false ;; *) true ;; esac; }   # 0/1/4 pass Now Brief's check
# Now Brief 7.4 and later (a Galaxy Store update over the 7.3 build galaxyai binds) shows News only when the phone's
# Galaxy AI version is 20271 or higher (Rune.SUPPORT_TABOOLA_NEWS_CARD; #96). The S23 reports 20263, and raising it
# for the whole phone isn't safe, so on 7.4+ the card can't show: say so instead of reporting News as on.
nb_ver() { dumpsys package $NB_PKG 2>/dev/null | grep -m1 -oE 'versionName=[^ ]+' | cut -d= -f2; }   # the one that runs
nb_gated() {
  nb_v=$(nb_ver); nb_maj=${nb_v%%.*}; nb_min=0
  case "$nb_v" in *.*) nb_min=${nb_v#*.}; nb_min=${nb_min%%.*} ;; esac
  case "$nb_maj" in ''|*[!0-9]*) return 1 ;; esac; case "$nb_min" in ''|*[!0-9]*) return 1 ;; esac
  [ $nb_maj -gt 7 ] || { [ $nb_maj = 7 ] && [ $nb_min -ge 4 ]; }
}
nowbriefnews_apply() {   # after the framework restart, so the package manager is settled
  if pm path $SN_PKG >/dev/null 2>&1; then
    case "$(pkg_state $SN_PKG)" in 2|3) pm enable --user 0 $SN_PKG >/dev/null 2>&1 && log "nowbriefnews: Samsung News was turned off; turned it back on" ;; esac
  else
    log "nowbriefnews: installing Samsung News from the Galaxy Store"
    T=/data/local/tmp/s23t-samsungnews; rm -f $T.xml $T.apk   # the installer can't read files under /data/adb
    # what the Store itself asks with; mnc and extuk are required but any value works
    dl "https://vas.samsungapps.com/stub/stubDownload.as?appId=$SN_PKG&deviceId=$(getprop ro.product.model)&csc=$(getprop ro.csc.sales_code)&sdkVer=$(getprop ro.build.version.sdk)&mnc=00&extuk=0000000000000000&pd=0" $T.xml ||
      { rm -f $T.xml; log "nowbriefnews: couldn't reach the Galaxy Store (no internet?); skipped"; return 1; }
    snx=$(tr -d '\r\n' < $T.xml); rm -f $T.xml
    snu=$(echo "$snx" | sed -n 's/.*<downloadURI><!\[CDATA\[\([^]]*\)\]\]>.*/\1/p')
    case "$snu" in https://*) ;; *) log "nowbriefnews: the Galaxy Store has no Samsung News for this phone ($(echo "$snx" | sed -n 's/.*<resultMsg>\([^<]*\)<.*/\1/p')); skipped"; return 1 ;; esac
    dl "$snu" $T.apk || { rm -f $T.apk; log "nowbriefnews: the Samsung News download failed; skipped"; return 1; }
    chmod 644 $T.apk && chcon u:object_r:shell_data_file:s0 $T.apk && r=$(pm install -r -i com.sec.android.app.samsungapps $T.apk 2>&1)
    rm -f $T.apk
    case "$r" in *Success*) ;; *) log "nowbriefnews: couldn't install Samsung News: $r"; return 1 ;; esac
    sns=$(pkg_sig $SN_PKG)
    if [ -z "$sns" ] || [ "$sns" != "$(pkg_sig $NB_PKG)" ]; then
      pm uninstall $SN_PKG >/dev/null 2>&1; log "nowbriefnews: the download isn't signed like Now Brief (Samsung); uninstalled it"; return 1
    fi
    mkdir -p $V/undo; touch $V/undo/samsungnews
  fi
  if nb_gated; then
    log "nowbriefnews: Samsung News $(sn_ver) is installed, but Now Brief $(nb_ver) shows News only on phones with Galaxy AI version 20271 (Now Brief 7.4 and later), and the S23 has 20263, so the card won't show. Untested way back: Settings > Apps > Now Brief > Uninstall updates (galaxyai's 7.3 build shows News)"
    return 1
  fi
  case "$(pkg_state $NB_PKG)" in
    2|3) log "nowbriefnews: Samsung News $(sn_ver) is installed, but Now Brief itself is turned off (Settings > Apps > Now Brief > Turn on)" ;;
    *) log "nowbriefnews: on (Samsung News $(sn_ver)); Now Brief shows News when it next refreshes. Audio Brief: Now Brief settings > Show Audio Brief button" ;;
  esac
}
nowbriefnews_off() {
  pm uninstall $SN_PKG >/dev/null 2>&1 && log "nowbriefnews: not picked; Samsung News uninstalled"
  rm -f $V/undo/samsungnews
}

# helpers: apps the picked tweaks need but nobody opens. Samsung's Deep sleeping apps (Settings > Battery >
# Background usage limits) disables an app it holds (DISABLED_UNTIL_USED) until it's opened, so these stay
# off: the lock screen Weather button goes, call screening loses its voice, AirDrop doesn't start.
# Turn them back on; only taking them off that list stops it happening again (it has no shell command, and
# the module doesn't drive the screen).
helpers() {   # "package name" lines for the picked tweaks
  has weather && { echo "$WX_PKG AI_Core_stub_(Weather)"; echo "$WX_LIVE Samsung_live_wallpaper_(Weather)"; }
  has callscreen && echo "$LC_PKG Samsung_Language_Core_(call_screening)"
  has airdrop && echo "com.google.android.mosey Mosey_(AirDrop)"
}
helpers_off() {   # the helpers that are installed but disabled
  d=$(pm list packages -d --user 0 2>/dev/null)
  helpers | while read pk nm; do echo "$d" | grep -qx "package:$pk" && echo "$pk $nm"; done
}
helpers_wake() {
  helpers_off | while read pk nm; do
    pm enable --user 0 $pk >/dev/null 2>&1 &&
      log "$(echo $nm | tr _ ' ') was disabled (Samsung's Deep sleeping apps does this); turned it back on. Take it off Settings > Battery > Background usage limits > Deep sleeping apps, or it goes off again"
  done
}

# fsz FILE: its size for a log line, "12 MB" (by awk: over 2 GB is too big for the shell's own arithmetic)
fsz() { stat -c %s "$1" 2>/dev/null | awk '{ if ($1 >= 1048576) printf "%d MB", $1 / 1048576; else printf "%d KB", $1 / 1024 }'; }
# cs_room: is there room for callscreen's download? It wants 7 GB free: the 3.1 GB download, the same again
# unpacked, and the install. What's already downloaded (whole files and parts; in KB, summed by awk) no longer
# needs room, and with the unpacked copy there nothing is downloaded (callscreen_apply checks the room to
# install). why_not and payload_fetch both ask here, so they agree: a tweak why_not leaves out for want of room
# loses the part payload_fetch kept for it, and its download would start over.
cs_room() {
  cs_free=$(df -k /data | awk 'NR == 2 {print $4}')
  [ "${cs_free:-0}" -ge 7340032 ] && return 0
  [ -e $PL/callscreen/.sha256 ] &&
    [ "$(cat $PL/callscreen/.sha256)" = "$(echo "$PAYLOADS" | awk '$1 == "callscreen" {print $3}' | tr '\n' ' ' | sed 's/ $//')" ] && return 0
  cs_here=$(for f in $(echo "$PAYLOADS" | awk '$1 == "callscreen" {print $2}'); do stat -c %s $V/dl/$f $V/dl/$f.part 2>/dev/null; done | awk '{ s += $1 } END { printf "%d", s / 1024 }')
  [ "${cs_free:-0}" -ge $((7340032 - cs_here)) ]
}
# payload_fetch: download and unpack the files of each picked tweak that has them, unless the
# unpacked copy already matches the pinned checksum. A failed download skips that tweak, not the rest.
# dl <url> <file>: curl if the phone has it, else KernelSU's busybox wget. A server that doesn't answer in 20 s
# or a download that stalls for a minute is given up (it used to hold the apply, and its lock, for 10 minutes
# and more). curl carries on from what <file> already holds, so a big download that broke off isn't started
# over, here or at the next apply. Returns 0: complete. 1: failed, what arrived is worth keeping. 2: failed and
# <file> is no use (the server has nothing after it, so it's whole but wrong; or wget, which starts over anyway).
# 3: curl couldn't write <file> (the phone's storage is full): what arrived is the last of the free space, so
# it must not be kept, and trying again is no use.
dl() {
  if command -v curl >/dev/null; then
    dl_n=0
    while :; do
      dl_s=$(stat -c %s "$2" 2>/dev/null)
      dl_c=$(curl -fsSL -C - --connect-timeout 20 --speed-limit 1024 --speed-time 60 -o "$2" -w '%{http_code}' "$1"); dl_r=$?
      # it can't continue from there: the server has nothing after what <file> holds (HTTP 416, which curl
      # counts as a success when carrying on), or doesn't do ranges
      case "$dl_r:$dl_c" in 33:*|36:*|*:416) return 2 ;; 23:*) return 3 ;; esac
      [ $dl_r = 0 ] && return 0
      dl_n=$((dl_n + 1)); [ $dl_n -ge 3 ] && return 1
      # try again when it timed out or the server said to (what curl --retry did), or when some of it came;
      # no connection ends it at once
      case "$dl_c" in 408|429|500|502|503|504) ;;
        *) [ $dl_r = 28 ] || [ "$(stat -c %s "$2" 2>/dev/null)" != "$dl_s" ] || return 1 ;; esac
      sleep 2
    done
  fi
  for b in /data/adb/ksu/bin/busybox /data/adb/magisk/busybox; do
    [ -x $b ] || continue
    dl_t=""; $b wget --help 2>&1 | grep -q -e '-T' && dl_t="-T 60"   # only a wget built with the timeout option
    $b wget -q $dl_t -O "$2" "$1" && return 0
    return 2
  done
  return 2
}
payload_fetch() {
  pf_parts=""; pf_hk=""; pf_cw=""   # pf_hk, pf_cw: the stock md5 the per-file payloads go by, looked up once
  for k in $(echo "$PAYLOADS" | awk '!s[$1]++ {print $1}'); do
    t=${k%%:*}
    if [ $t = chargewatts ]; then has chargewatts || has wifi7icon || continue   # the one patched SystemUI serves both
    else has $t || continue; fi
    case $k in *:*) case $t in
      hideksu) [ -n "$pf_hk" ] || pf_hk=$(hks_row | cut -d' ' -f1); [ "${k#*:}" = "$pf_hk" ] ;;
      chargewatts) [ -n "$pf_cw" ] || pf_cw=$(cw_row | cut -d' ' -f2); [ "${k#*:}" = "$pf_cw" ] ;;   # rows are "systemui <stock md5> ..."
      *) false ;;
    esac || continue ;; esac
    [ $t = callscreen ] && lc_ok && continue      # installed already; its 3.1 GB isn't kept
    # its checksums, and the ones the unpacked copy was made from, read without starting a program (this loop is
    # in every apply; with a pipeline of four for each tweak it took a second)
    sums=""; while read -r pf_k pf_f pf_s pf_r; do [ "$pf_k" = "$k" ] && sums="$sums${sums:+ }$pf_s"; done <<PF_EOF
$PAYLOADS
PF_EOF
    pf_have=""; [ -f $PL/$t/.sha256 ] && read -r pf_have < $PL/$t/.sha256
    [ "$pf_have" = "$sums" ] && continue
    mkdir -p $V/dl
    files=$(echo "$PAYLOADS" | awk -v k=$k '$1 == k {print $2}')
    for f in $files; do pf_parts="$pf_parts $f.part"; done
    [ $t = callscreen ] && ! cs_room && { log "$t: needs 7 GB free on the phone for its download; skipped"; continue; }
    parts=""; ok=1
    for f in $files; do
      sum=$(echo "$PAYLOADS" | awk -v f=$f '$2 == f {print $3}'); z=$V/dl/$f
      if [ "$(sha256sum $z 2>/dev/null | cut -d' ' -f1)" != "$sum" ]; then
        rm -f $z
        # $z.part is what an earlier try left: the whole file already (take it), or a part to carry on from
        if [ -s $z.part ] && [ "$(sha256sum $z.part | cut -d' ' -f1)" = "$sum" ]; then mv $z.part $z
        else
          if [ -s $z.part ] && command -v curl >/dev/null; then had=1; log "$t: downloading $f (carrying on after the $(fsz $z.part) already here)"
          else had=0; log "$t: downloading $f"; fi
          dl "$PAYLOAD_URL/$f" $z.part; dr=$?
          if [ $dr = 0 ] && mv $z.part $z; then :
          elif [ $dr = 2 ] && [ $had = 1 ]; then
            rm -f $z.part; log "$t: the part of $f already here can't be carried on from; the next apply downloads it from the start; skipped"; ok=0; break
          elif [ $dr = 3 ]; then
            # (the part first: it holds the space the log line needs)
            rm -f $z.part; log "$t: download failed: no room on the phone for it (free some space and apply again); skipped"; ok=0; break
          else
            [ $dr = 1 ] || rm -f $z.part
            log "$t: download failed (no internet?); skipped$([ -s $z.part ] && echo " (the part that arrived is kept for the next apply)")"; ok=0; break
          fi
        fi
        [ "$(sha256sum $z | cut -d' ' -f1)" = "$sum" ] || { rm -f $z; log "$t: $f doesn't match its checksum; skipped"; ok=0; break; }
      fi
      parts="$parts $z"
    done
    [ $ok = 1 ] || continue
    # unpack next to the copy in use and swap only once that worked: a download that won't unpack (storage
    # full) used to leave the tweak with no files at all
    rm -rf $PL/$t.new; mkdir -p $PL/$t.new
    case "$parts" in
      *.tar.gz) tar -xzf $parts -C $PL/$t.new ;;
      *) cat $parts | tar -xf - -C $PL/$t.new ;;
    esac || { rm -rf $PL/$t.new; log "$t: couldn't unpack its download; skipped"; continue; }
    echo "$sums" > $PL/$t.new/.sha256; rm -rf $PL/$t; mv $PL/$t.new $PL/$t; rm -f $parts
    if [ $t = airdrop ]; then
      chmod 755 $AIR/moseyrun $AIR/sqlite3 $AIR/pbflag
      chcon u:object_r:system_file:s0 $AIR/moseyrun   # its exec into mosey_server's domain needs this label
    fi
    sync   # the files and their .sha256 mark together: a mark without its files is never downloaded again
    log "$t: files ready"; PF_NEW="${PF_NEW:-} $t"
  done
  # a part is kept to carry on from; one for a download this apply no longer wants would stay for good
  for f in $V/dl/*.part; do
    [ -f "$f" ] || continue
    case " $pf_parts " in *" ${f##*/} "*) ;; *) rm -f "$f" ;; esac
  done
}

# stage everything, mount the layers, then the single-file binds; returns 0 if any payload tweak ran
payload_apply() {
  ran=1
  has camerahdr && camerahdr_stage && ran=0
  has hdr2023 && hdr2023_check && { ran=0; h23=1; }
  has audioeraser && audioeraser_stage && { ran=0; ae=1; }
  has colortone && colortone_stage && { ran=0; ct=1; }
  has highlights && { ran=0; nh=1; }
  has galaxyai && galaxyai_stage && { ran=0; gai=1; }
  has settingssearch && settingssearch_stage && { ran=0; ssi=1; }
  layers_mount
  [ "${h23:-0}" = 1 ] && hdr2023_bind
  [ "${ae:-0}" = 1 ] && audioeraser_bind
  return $ran   # the APKs are bound later, by apk_binds
}
# An app whose APK is swapped crashes if it starts before the framework restart: Android still has the
# stock APK's parsed manifest, and its resource IDs point at the wrong entries in the new APK
# (SmartSuggestions: "Failed to parse XML configuration from Canadian_dollar"). So bind the APKs
# right before the restart, not ahead of the ~30 s of camera driver restarts.
apk_binds() {
  { [ "${ct:-0}" = 1 ] || [ "${nh:-0}" = 1 ]; } && settings_unstack
  [ "${ct:-0}" = 1 ] && colortone_bind
  [ "${nh:-0}" = 1 ] && highlights_bind   # after colortone: its copy is made from colortone's, and replaces that bind
  [ "${gai:-0}" = 1 ] && galaxyai_bind
  [ "${ssi:-0}" = 1 ] && settingssearch_bind
  return 0
}

# Settings > Battery > Battery information shows health only when an authenticated battery IC
# (sec_auth) exists. Present one whose values mirror /efs/FactoryApp, so syncs are no-ops.
# batt_full_status_usage is optional: Android uses it only when the kernel reports BFSU, and some
# phones (e.g. an S918B) don't have it. Without it the auth IC simply has no such node.
BATT_EFS="HwParamBattQR batt_beginning_date asoc batt_discharge_level"
battery_auth() {
  PS=/sys/class/power_supply; T=/dev/s23tweaks_ps; E=/efs/FactoryApp
  mounted $PS tmpfs && { log "battery: auth IC already present"; return 0; }
  for f in $BATT_EFS; do
    [ -f $E/$f ] || { log "battery: $E/$f missing; skipping the battery health page"; return 1; }
  done
  [ -e $PS/sec_auth ] && { log "battery: this phone already has a battery auth IC"; return 0; }
  owe "battery: auth IC"
  mkdir -p $T
  mount -t tmpfs -o mode=755,context=u:object_r:sysfs:s0 s23tweaks_ps $T
  for e in $(ls $PS); do ln -s "$(readlink $PS/$e)" $T/$e; done
  mkdir $T/sec_auth
  mount -t tmpfs -o mode=755,uid=1000,gid=1000,context=u:object_r:sysfs_battery:s0 s23tweaks_auth $T/sec_auth
  w() { printf '%s' "$1" > $T/sec_auth/$2; }
  w "$(cat $E/HwParamBattQR)" qr_code; w 1 presence; w 1 batt_auth
  w "$(cat $E/batt_beginning_date)" first_use_date; w 0 fai_expired; w "$(cat $E/asoc)" asoc
  w "$(cat $E/batt_discharge_level)" batt_discharge_level
  [ -f $E/batt_full_status_usage ] && w "$(cat $E/batt_full_status_usage)" batt_full_status_usage
  chown 1000:1000 $T/sec_auth/*; chmod 664 $T/sec_auth/*
  mount --rbind $T $PS || fail "power_supply overlay"
  log "battery: auth IC presented"
}

# Disable One UI 6.1+'s 2-second all-core max-frequency app-launch boost (0x00001081 Type 10) while
# keeping all of One UI 9's WALT scheduler and 120 Hz tunings intact. Staged in $R ($V/run, under
# /data/adb/s23tweaks) so mountinfo contains "s23tweaks" and hidemnt hides it from user-installed apps;
# restarts perf-hal-2-3 so Qualcomm's Perf HAL reloads the config immediately.
PBC=/vendor/etc/perf/perfboostsconfig.xml
perfboost_apply() {
  [ -f $PBC ] || return 0
  bound $PBC && { log "perfboost: app-launch max-clock boost already disabled"; return 0; }
  grep -q 'Id="0x00001081" Type="10" Enable="true"' $PBC || return 0
  mkdir -p $R
  sed 's/Id="0x00001081" Type="10" Enable="true"/Id="0x00001081" Type="10" Enable="false"/' $PBC > $R/perfboostsconfig.xml
  grep -q 'Id="0x00001081" Type="10" Enable="false"' $R/perfboostsconfig.xml && grep -q '</BoostConfigs>' $R/perfboostsconfig.xml ||
    { rm -f $R/perfboostsconfig.xml; log "perfboost: perfboostsconfig edit check failed; skipped"; return 1; }
  chmod 644 $R/perfboostsconfig.xml; chcon u:object_r:vendor_configs_file:s0 $R/perfboostsconfig.xml
  mount -o bind,ro $R/perfboostsconfig.xml $PBC || { log "perfboost: couldn't bind $PBC"; return 1; }
  setprop ctl.restart perf-hal-2-3 2>/dev/null
  log "perfboost: 2s all-core max-clock launch boost (0x00001081) disabled in perf-hal-2-3"
}
perfboost_unbind() {
  bound $PBC || return 0
  umount $PBC 2>/dev/null && setprop ctl.restart perf-hal-2-3 2>/dev/null &&
    log "perfboost: stock perfboostsconfig restored (perfboost not picked)"
}
DOZE_PKGS="com.samsung.android.app.parentalcare com.samsung.android.hwresourceshare com.samsung.android.hwresourceshare.storage com.samsung.android.dbsc"
battery_doze_on() {
  settings put global device_idle_constants "inactive_to=300000,sensing_to=0,locating_to=0,location_accuracy=20.0,motion_inactive_to=60000,idle_after_inactive_to=60000,idle_pending_to=60000,max_idle_pending_to=120000,idle_to=1800000,max_idle_to=21600000" >/dev/null 2>&1
  settings put global cached_apps_freezer enabled >/dev/null 2>&1
  for pkg in $DOZE_PKGS; do
    cmd deviceidle sys-whitelist -"$pkg" >/dev/null 2>&1
  done
  touch $V/battery_doze
  log "deepdoze: faster Deep Doze, cached_apps_freezer & system Doze whitelist trim applied"
}
battery_doze_off() {
  [ -e $V/battery_doze ] || return 0
  settings delete global device_idle_constants >/dev/null 2>&1
  settings delete global cached_apps_freezer >/dev/null 2>&1
  cmd deviceidle sys-whitelist reset >/dev/null 2>&1
  rm -f $V/battery_doze
  log "deepdoze: Deep Doze, cached_apps_freezer & system Doze whitelist restored (deepdoze not picked)"
}
FEAT_PKGS="com.samsung.android.game.gos com.sec.android.diagmonagent com.samsung.android.dqagent com.samsung.android.rubin.app"
features_pkgs_off() {
  dis=$(pm list packages -d 2>/dev/null | sed -n 's/^package://p')
  touch $V/features_disabled_pkgs
  for pkg in $FEAT_PKGS; do
    pm path "$pkg" >/dev/null 2>&1 || continue
    if ! printf '%s\n' "$dis" | grep -qxF "$pkg"; then
      grep -qxF "$pkg" $V/features_disabled_pkgs 2>/dev/null || echo "$pkg" >> $V/features_disabled_pkgs
    fi
    if grep -qxF "$pkg" $V/features_disabled_pkgs 2>/dev/null; then
      pm disable-user --user 0 "$pkg" >/dev/null 2>&1
      am force-stop "$pkg" 2>/dev/null
    fi
  done
  log "debloat: GOS, DiagMonAgent, DeviceQualityAgent & Rubin suppressed"
}
features_pkgs_on() {
  [ -f $V/features_disabled_pkgs ] || return 0
  while read -r pkg; do
    [ -n "$pkg" ] && pm enable --user 0 "$pkg" >/dev/null 2>&1
  done < $V/features_disabled_pkgs
  rm -f $V/features_disabled_pkgs
  log "debloat: re-enabled previously suppressed background packages (debloat not picked)"
}

# ---------- CSC (callrec, india): any sales code; the paths come from csc_paths ----------
# csc_unbind: drop the module's binds so the stock files show again (an apply always starts from stock)
csc_unbind() {
  for f in $CSCF $CCF $CUST $PRISM; do
    [ -n "$f" ] || continue; n=0; while bound $f && [ $n -lt 5 ]; do umount $f; n=$((n+1)); done   # nronly may stack on india
  done
  return 0
}
csc_bound() { for f in $CSCF $CCF $CUST $PRISM; do bound $f && return 0; done; return 1; }   # one of them has a bind on it
csc_bind() { cp "$1" $R/$3; chmod 644 $R/$3; chcon u:object_r:vendor_configs_file:s0 $R/$3; mount --bind $R/$3 "$2" || fail "bind $2"; }
# callrec_make <out> [<file>]: the phone's own stock cscfeature.xml, decoded, with call recording allowed in every
# FeatureSet (multi-country files have one per country). Refuses a layout it can't edit line by line.
REC_KEYS="<CscFeature_VoiceCall_ConfigRecording>RecordingAllowed</CscFeature_VoiceCall_ConfigRecording>
<CscFeature_VoiceCall_SupportVoiceRecordingDuringHoldCall>TRUE</CscFeature_VoiceCall_SupportVoiceRecordingDuringHoldCall>"
callrec_make() {   # callrec_make OUT [the phone's cscfeature.xml, where it isn't what $CSCF shows]
  chmod 755 $OMCDEC 2>/dev/null; $OMCDEC ${2:-$CSCF} > $1.dec 2>>$L || { log "callrec: couldn't decode $CSCF"; rm -f $1.dec; return 1; }
  sets=$(grep -c '</FeatureSet>' $1.dec); lines=$(grep -cE '^[[:space:]]*</FeatureSet>[[:space:]]*$' $1.dec)
  if ! grep -q '</SamsungMobileFeature>' $1.dec || [ "$sets" = 0 ] || [ "$sets" != "$lines" ] || grep -q '<CscFeature_.*<CscFeature_' $1.dec; then
    log "callrec: $CSCF isn't laid out one feature per line; skipped"; rm -f $1.dec; return 1
  fi
  echo "$REC_KEYS" | awk 'NR == FNR { k[++n] = $0; next }
    /<CscFeature_VoiceCall_ConfigRecording>|<CscFeature_VoiceCall_SupportVoiceRecordingDuringHoldCall>/ { next }
    /^[ \t]*<\/FeatureSet>/ { i = $0; sub(/<.*/, "", i); for (j = 1; j <= n; j++) print i "  " k[j] }
    { print }' - $1.dec > $1 && rm -f $1.dec
  [ "$(grep -c 'ConfigRecording>RecordingAllowed<' $1)" = "$sets" ] || { log "callrec: editing $CSCF failed"; rm -f $1; return 1; }
}
# callrec_alone: the carrier files are as a callrec apply leaves them: its edited cscfeature.xml bound once, and
# nothing of the module's on the others but nronly's own bind
callrec_alone() {
  set -- $(mnt_roots $CSCF); [ $# = 1 ] || return 1
  case "$1" in */csc_callrec.xml) ;; *) return 1 ;; esac
  for f in $CUST $PRISM; do bound $f && return 1; done
  set -- $(mnt_roots $CCF); [ $# = 0 ] || { [ $# = 1 ] && nr_ours; } || return 1
  return 0
}
# An apply used to take every carrier bind off, make the file again from the phone's own and bind it: a changed
# mount, so a framework restart, every time. Now the file is first made from the copy of the phone's own
# (keep_stock) while the binds stay; they stay for good when ours is the only one there and comes out the same.
callrec_apply() {
  mkdir -p $R; cr_keep=0; cr_src=""
  if callrec_alone && keep_stock $CSCF cscfeature.xml; then cr_keep=1; cr_src=$STOCK
  else
    # owed only when a bind really comes off: with nothing bound and a file that can't be edited (callrec_make
    # below) no mount changes at all, and the framework isn't restarted for it
    csc_bound && owe "callrec: carrier config"
    csc_unbind; keep_stock $CSCF cscfeature.xml
  fi
  if ! callrec_make $R/csc_callrec.new $cr_src; then
    [ $cr_keep = 1 ] && { owe "callrec: carrier config"; csc_unbind; }   # as before: the phone's own files show again
    return 1
  fi
  if [ $cr_keep = 1 ]; then
    if cmp -s $R/csc_callrec.new $CSCF; then
      rm -f $R/csc_callrec.new
      log "callrec: call recording already on in $SC's carrier config (Phone app > Settings > Record calls)"; return 0
    fi
    owe "callrec: carrier config"; csc_unbind
  fi
  mv -f $R/csc_callrec.new $R/csc_callrec.xml
  chmod 644 $R/csc_callrec.xml; chcon u:object_r:vendor_configs_file:s0 $R/csc_callrec.xml
  owe "callrec: carrier config"
  mount --bind $R/csc_callrec.xml $CSCF || fail "bind $CSCF"
  log "callrec: call recording on in $SC's carrier config (Phone app > Settings > Record calls)"
}
# india: the INS (India) files of S918BXXUAGZIF over the phone's own sales code's. Only the config files
# are swapped; the sales code (sales_code.dat, omc.info, mps_code.dat) is never touched.
# Present the phone as the Indian S23 Ultra so Samsung Wallet's India features and the 6 GHz hotspot
# work. Runtime only (see the IN_MODEL comment); the marker lets csc_paths/why_not tell our spoofed INS
# from a phone that is genuinely INS.
india_id_same() {   # every identity property that's set already holds india's value
  for p in $IN_MODEL_PROPS; do ii_v=$(getprop $p); [ -z "$ii_v" ] || [ "$ii_v" = $IN_MODEL ] || return 1; done
  # not persist.audio.sales_code: it doesn't stay (on the S918W, 2026-12-03, it read XAC again after an apply that
  # set it and restarted the framework and the mobile network), so every apply with india found it changed and
  # owed both restarts again
  for p in $IN_SALES_PROPS; do [ $p = persist.audio.sales_code ] && continue
    ii_v=$(getprop $p); [ -z "$ii_v" ] || [ "$ii_v" = INS ] || return 1; done
  [ "$(getprop ro.csc.countryiso_code)" = IN ]
}
india_identity() {
  RP=/data/adb/ksu/bin/resetprop
  [ -x $RP ] || { log "india: KernelSU resetprop not found; device identity unchanged (Samsung Wallet may show 'not supported')"; return 1; }
  # set by an earlier apply in this boot: nothing to change, nothing owed (Samsung Wallet isn't stopped again)
  if [ -e $V/india_identity ] && india_id_same; then
    log "india: device already reported as $IN_MODEL / INS, country IN"; return 0
  fi
  owe "india: device identity"; : > $RIL_OWED
  # keep the real identity (the first time this boot only: later it reads india's own values), for real_ident
  [ "$(getprop ro.product.model)" = $IN_MODEL ] || printf 'model=%s\ncsc=%s\n' "$(getprop ro.product.model)" "$(getprop ro.csc.sales_code)" > $V/india_identity
  for p in $IN_MODEL_PROPS; do [ -n "$(getprop $p)" ] && $RP $p $IN_MODEL; done
  for p in $IN_SALES_PROPS; do [ -n "$(getprop $p)" ] && $RP $p INS; done
  $RP ro.csc.countryiso_code IN
  [ -s $V/india_identity ] || touch $V/india_identity
  for a in com.samsung.android.spay com.samsung.android.spayfw; do am force-stop $a 2>/dev/null; done
  log "india: device reported as $IN_MODEL / INS, country IN (Samsung Wallet India + 6 GHz hotspot)"
  log "india: if Samsung Wallet still says 'not supported', clear its storage (Settings > Apps > Samsung Wallet > Storage > Clear data) and reopen it"
}
# Samsung's CID Manager (com.samsung.android.cidmanager) pops "Switch to <carrier>?" when the SIM's
# carrier wants a different sales code than the phone reports. With india forcing INS on, that nags on
# every boot and the dialog won't dismiss. The dialog is drawn by the com.android.phone process (shared
# uid 1001) under this package's SYSTEM_ALERT_WINDOW appop, so disabling the package alone isn't enough -
# denying that appop is the lever that actually blocks it. We do both. pm/appops persist across reboots,
# so india_simprompt_on undoes it when india isn't picked. Marker: $V/india_simprompt (so we only
# restore what we disabled).
CIDMGR=com.samsung.android.cidmanager
india_simprompt_off() {
  pm disable-user --user 0 $CIDMGR 2>/dev/null
  appops set $CIDMGR SYSTEM_ALERT_WINDOW ignore 2>/dev/null
  for p in $(pidof $CIDMGR 2>/dev/null); do kill $p 2>/dev/null; done
  touch $V/india_simprompt
  log "india: carrier-switch prompt (CID Manager) suppressed"
}
india_simprompt_on() {
  [ -e $V/india_simprompt ] || return 0
  pm enable $CIDMGR 2>/dev/null
  appops set $CIDMGR SYSTEM_ALERT_WINDOW allow 2>/dev/null
  rm -f $V/india_simprompt
  log "india: carrier-switch prompt restored (india not picked)"
}
# india_same: india's files are bound just as india_apply would bind them now (nronly's edit of india's carrier
# features may be bound in their place). They then stay as they are; every apply used to take them off and bind
# them again.
# ks_names: the sales codes whose keystrings file gets the INS keystrings: the phone's own (rcsc) and INS, the
# name it reads once india's identity is on. Only the one it read as the apply ran used to get them, so the first
# apply after a boot (identity set after the boot apply had named them after the phone's own code) found
# INS_keystrings.dat missing, put india's files on again and restarted the mobile network.
ks_names() { echo ${rcsc:-$SC} $([ "${rcsc:-$SC}" = INS ] || echo INS); }
# india_csc OUT: india's cscfeature.xml with the phone's own default browser carried over. Samsung's CSC app
# (CscSBrowser.updateOmc, at every boot) reads CscFeature_Web_ConfigDefaultBrowser: "chrome" sets Chrome, "none"
# leaves the user's choice, anything else or no key makes Samsung Internet the default browser. INS's file has no
# such key, so with india on the user's browser was reset to Samsung Internet at every boot (stock S918W XAC
# says chrome). The value comes from the phone's own file (keep_stock's copy, decoded as callrec_make does); with
# no key there, nothing is added (stock then picks Samsung Internet too). IC_V = the value carried over, or empty.
# Returns 1 when the phone's own file can't be read (a bind on it and no copy kept in this boot).
IC_KEY=CscFeature_Web_ConfigDefaultBrowser
india_csc() {
  IC_V=""; keep_stock $CSCF cscfeature.xml || return 1
  chmod 755 $OMCDEC 2>/dev/null; $OMCDEC $STOCK > $1.dec 2>/dev/null || cp $STOCK $1.dec   # a plain file is read as it is
  IC_V=$(sed -n "s/.*<$IC_KEY>\([A-Za-z0-9._-]*\)<\/$IC_KEY>.*/\1/p" $1.dec | head -n 1); rm -f $1.dec
  if [ -n "$IC_V" ]; then
    awk -v l="    <$IC_KEY>$IC_V</$IC_KEY>" -v k="<$IC_KEY>" 'index($0, k) { next } /^[ \t]*<\/FeatureSet>/ { print l } { print }' $I/cscfeature.xml > $1
    [ "$(grep -c "<$IC_KEY>$IC_V<" $1)" = 1 ] && return 0
    log "india: couldn't add $IC_KEY to the INS carrier config; using it as it is"; IC_V=""
  fi
  cp $I/cscfeature.xml $1
}
india_csc_log() {
  if [ -n "$IC_V" ]; then log "india: default browser setting kept from ${rcsc:-$SC}'s carrier config ($IC_KEY = $IC_V)"
  else log "india: ${rcsc:-$SC}'s carrier config sets no default browser; Samsung picks Samsung Internet as on stock"; fi
}
india_same() {
  I=$D/files/ins
  bound $CSCF && india_csc $R/csc_ins.chk && cmp -s $R/csc_ins.chk $CSCF || { rm -f $R/csc_ins.chk; return 1; }
  rm -f $R/csc_ins.chk
  if [ -f $CCF ]; then
    if nr_ours; then   # nronly's edit, alone, made from india's file. An older version's edit on top of india's
      # bind (two mounts) is made again: the kernel had copied it onto india's file in $R too (see settings_off)
      set -- $(mnt_roots $CCF); [ $# = 1 ] && [ "$(cat $R/$CCF_NR.base 2>/dev/null)" = ins ] || return 1
      cmp -s $I/customer_carrier_feature.json $R/ccf_ins.json || return 1
    else bound $CCF && cmp -s $I/customer_carrier_feature.json $CCF || return 1; fi
  fi
  if [ -f $CUST ]; then bound $CUST && cmp -s $I/customer.xml $CUST || return 1; fi
  if [ -n "$PRISM" ] && [ -d $PRISM ]; then
    set -- $(mnt_roots $PRISM); [ $# = 1 ] || return 1
    case "$1" in */run/prism) ;; *) return 1 ;; esac
    # the INS keystrings, under each name india_apply puts them (ks_names)
    for f in $I/prism/*; do n=${f##*/}
      case $n in INS_keystrings.dat) for c in $(ks_names); do cmp -s $f $PRISM/${c}_keystrings.dat || return 1; done ;;
        *) cmp -s $f $PRISM/$n || return 1 ;; esac
    done
  fi
  return 0
}
india_apply() {
  mkdir -p $R; I=$D/files/ins
  if india_same; then log "india: INS carrier config already on (sales code stays ${rcsc:-$SC} on disk)"; india_csc_log
  else
    owe "india: carrier config"; : > $RIL_OWED
    csc_unbind
    # made from the phone's own file, which shows again now (see india_csc)
    india_csc $R/csc_ins.new || cp $I/cscfeature.xml $R/csc_ins.new
    csc_bind $R/csc_ins.new $CSCF csc_ins.xml; rm -f $R/csc_ins.new
    india_csc_log
    [ -f $CCF ] && csc_bind $I/customer_carrier_feature.json $CCF ccf_ins.json
    [ -f $CUST ] && csc_bind $I/customer.xml $CUST customer_ins.xml
    # prism: full copy of the phone's folder (its sales_code.dat etc. unchanged) plus INS keystrings/images
    if [ -n "$PRISM" ] && [ -d $PRISM ]; then
      rm -rf $R/prism; mkdir $R/prism; cp -p $PRISM/* $R/prism/
      for f in $I/prism/*; do n=${f##*/}
        case $n in INS_keystrings.dat) for c in $(ks_names); do cp $f $R/prism/${c}_keystrings.dat; done ;; *) cp $f $R/prism/$n ;; esac
      done
      chmod 755 $R/prism; chmod 644 $R/prism/*; chcon -R u:object_r:vendor_configs_file:s0 $R/prism
      mount --bind $R/prism $PRISM || fail "bind $PRISM"
    fi
    log "india: INS carrier config on (sales code stays ${rcsc:-$SC} on disk)"
  fi
  india_identity
  india_simprompt_off
}

# nronly: "LTE only" and "5G only" in Network mode (Settings > Connections > Mobile networks). Samsung's
# TelephonyUI has both: after building its list it adds LTE only when the SIM's carrier features ask for it
# (CarrierFeature_Setting_CustNetworkSelMenu4 containing LTEONLY; Jio SIMs always get it), then 5G only
# when CarrierFeature_VoiceCall_ConfigNetworkList contains _Add5gOnly (j7.a.a()). Those are per-carrier
# keys in customer_carrier_feature.json that the S23's files don't set. Add them to every carrier block of
# the file in use (the phone's own, or india's INS one), encode it again (on retail builds
# SemCarrierFeature reads only OMC-encoded files) and bind it. Apps get the values from zygote, so the
# framework restarts. 5G only means 5G standalone: no LTE fallback, so no signal where SA isn't deployed.
CCF_NR=ccf_nr.json
nr_ours() { [ -n "$CCF" ] && grep " $CCF " /proc/self/mountinfo 2>/dev/null | tail -n 1 | grep -q "/$CCF_NR "; }
# Our edit of india's file is bound in place of india's bind, not on top of it (see settings_off): $CCF_NR.base
# says which file the edit was made from, "ins" (india's, $R/ccf_ins.json) or "stock". Taking ours off then puts
# india's back.
nr_drop() {
  # lazily, as settings_off does: the Phone app can have the file open
  owe "nronly: carrier features"; n=0; while nr_ours && [ $n -lt 5 ]; do umount -l $CCF || break; n=$((n+1)); done
  # still on: the record of what it was made from stays, for the next apply
  nr_ours && { log "nronly: warning: couldn't take its carrier features off $CCF; a reboot does"; return 1; }
  if [ $n -gt 0 ] && [ "$(cat $R/$CCF_NR.base 2>/dev/null)" = ins ] && ! bound $CCF && [ -s $R/ccf_ins.json ]; then
    mount --bind $R/ccf_ins.json $CCF || log "nronly: couldn't put india's carrier features back on $CCF; a reboot or applying india again does"
  fi
  rm -f $R/$CCF_NR.base
}
nronly_apply() {
  mkdir -p $R; chmod 755 $OMCDEC 2>/dev/null
  # Made from the file ours stands in for: the phone's or india's. An apply used to take ours off to read it
  # and bind it again: a changed mount, so a framework restart, every time. With that file in reach (india's in
  # $R, or the copy of the phone's own, keep_stock) ours stays on while the edit is made again, and stays for
  # good when the edit comes out as what's bound. Anything else: off it comes, as before. That includes an
  # older version's edit bound on top of india's bind.
  nr_keep=0; nr_src=$CCF; nr_base=stock
  if nr_ours; then
    set -- $(mnt_roots $CCF); nr_b=$(cat $R/$CCF_NR.base 2>/dev/null)
    if [ $# = 1 ] && [ "$nr_b" = ins ] && [ -s $R/ccf_ins.json ]; then nr_keep=1; nr_src=$R/ccf_ins.json; nr_base=ins
    elif [ $# = 1 ] && [ "$nr_b" != ins ] && keep_stock $CCF customer_carrier_feature.json; then nr_keep=1; nr_src=$STOCK
    else nr_drop || return 1; fi
  fi
  if [ $nr_keep = 0 ] && bound $CCF; then
    # what shows is india's bind (ours goes in its place) or one we can't tell (ours goes on top, as before)
    set -- $(mnt_roots $CCF); [ $# = 1 ] && [ "${1##*/}" = ccf_ins.json ] && nr_base=ins
  fi
  [ $nr_keep = 1 ] || bound $CCF || keep_stock $CCF customer_carrier_feature.json   # the phone's own shows: keep a copy for the next apply
  $OMCDEC $nr_src > $R/ccf_nr.dec 2>>$L || { [ $nr_keep = 1 ] && nr_drop; log "nronly: couldn't decode $CCF"; rm -f $R/ccf_nr.dec; return 1; }
  # every "feature": { ... } block holds one "key": "value" per line; anything else and we leave the file alone
  awk 'function v(l) { sub(/^[^:]*: *"/, "", l); sub(/" *,? *$/, "", l); return l }
    /"feature": *\{ *$/ { print; inb = 1; n = 0; next }
    inb && /^[ \t]*\}/ {
      nl = ""; sm = ""; k = 0; ind = ""
      for (i = 1; i <= n; i++) {
        if (b[i] !~ /^[ \t]*"[^"]+": *"[^"]*" *,? *$/) bad = 1
        if (ind == "") { ind = b[i]; sub(/[^ \t].*/, "", ind) }
        if (b[i] ~ /"CarrierFeature_VoiceCall_ConfigNetworkList"/) nl = v(b[i])
        else if (b[i] ~ /"CarrierFeature_Setting_CustNetworkSelMenu4"/) sm = v(b[i])
        else { e = b[i]; sub(/ *, *$/, "", e); o[++k] = e }
      }
      if (ind == "") { ind = $0; sub(/[^ \t].*/, "", ind); ind = ind "  " }
      if (index(nl, "_Add5gOnly") == 0) nl = nl "_Add5gOnly"
      if (index(sm, "LTEONLY") == 0) sm = (sm == "" ? "LTEONLY" : sm ",LTEONLY")
      o[++k] = ind "\"CarrierFeature_Setting_CustNetworkSelMenu4\": \"" sm "\""
      o[++k] = ind "\"CarrierFeature_VoiceCall_ConfigNetworkList\": \"" nl "\""
      for (i = 1; i <= k; i++) print o[i] (i < k ? "," : "")
      print; inb = 0; next }
    inb { b[++n] = $0; next }
    { print }
    END { if (bad || inb) exit 1 }' $R/ccf_nr.dec > $R/ccf_nr.txt; ok=$?
  blocks=$(grep -c '"feature": *{ *$' $R/ccf_nr.dec)
  if [ $ok != 0 ] || [ "$blocks" -lt 1 ] || [ "$(grep -c '_Add5gOnly' $R/ccf_nr.txt)" != "$blocks" ] ||
     [ "$(grep -c '"CarrierFeature_Setting_CustNetworkSelMenu4": "[^"]*LTEONLY' $R/ccf_nr.txt)" != "$blocks" ]; then
    [ $nr_keep = 1 ] && nr_drop
    log "nronly: $CCF isn't laid out the way this edit expects; skipped"; rm -f $R/ccf_nr.dec $R/ccf_nr.txt; return 1
  fi
  if [ $nr_keep = 1 ]; then
    # compared decoded: the same text needn't encode to the same bytes twice
    if $OMCDEC $CCF 2>/dev/null | cmp -s - $R/ccf_nr.txt; then
      rm -f $R/ccf_nr.dec $R/ccf_nr.txt
      log "nronly: 'LTE only' and '5G only' already in Network mode for both SIMs (Settings > Connections > Mobile networks > Network mode)"; return 0
    fi
    nr_drop || { rm -f $R/ccf_nr.dec $R/ccf_nr.txt; return 1; }
  fi
  $OMCDEC -e $R/ccf_nr.txt > $R/$CCF_NR.new 2>>$L && $OMCDEC $R/$CCF_NR.new 2>/dev/null | cmp -s - $R/ccf_nr.txt ||
    { log "nronly: encoding the edited carrier features failed; skipped"; rm -f $R/$CCF_NR.new $R/ccf_nr.dec $R/ccf_nr.txt; return 1; }
  mv $R/$CCF_NR.new $R/$CCF_NR; rm -f $R/ccf_nr.dec $R/ccf_nr.txt
  chmod 644 $R/$CCF_NR; chcon u:object_r:vendor_configs_file:s0 $R/$CCF_NR
  owe "nronly: carrier features"
  # made from india's file: in place of india's bind, not on top of it
  # lazily, as settings_off does. Never on top of a bind that wouldn't come off: the kernel copies it onto india's file
  if [ $nr_base = ins ]; then
    n=0; while covered $CCF && [ $n -lt 5 ]; do umount -l $CCF || break; n=$((n+1)); done
    covered $CCF && { log "nronly: couldn't take india's carrier features off $CCF to put the edit in their place; skipped (a reboot clears it)"; return 1; }
  fi
  mount --bind $R/$CCF_NR $CCF || {
    [ $nr_base = ins ] && ! bound $CCF && mount --bind $R/ccf_ins.json $CCF
    log "nronly: couldn't bind $CCF"; return 1; }
  echo $nr_base > $R/$CCF_NR.base
  log "nronly: 'LTE only' and '5G only' added to Network mode for both SIMs (Settings > Connections > Mobile networks > Network mode)"
}
nronly_off() {
  nr_ours || return 1
  nr_drop || return 1
  log "nronly: not picked; Network mode is back to Samsung's list"
}

# natroam: an Indian SIM on another circle's network of its own operator (an Airtel UP East SIM, 405-54, on
# Airtel Karnataka, 404-45) is on national roaming: the modem reports roaming, Android shows "R" and the
# data-roaming switch applies, though national roaming has been free in India since 2017. Android's carrier
# config key gsm_nonroaming_networks_string_array lists networks to treat as home; set it to India's MCCs
# for every Indian SIM (ICCID 8991...) through the Phone app's persistent override file, the one
# CarrierConfigManager.overrideConfig(persistent) writes (`cmd phone cc` refuses on user builds). Roaming
# abroad still shows. Our files are listed in $V/natroam; un-picking or cleanup deletes them.
CC_DIR=/data/user_de/0/com.android.phone/files; NROAM=$V/natroam
natroam_files() {   # "<default cache file> <override file>" for each Indian SIM the Phone app has a config for
  for f in $CC_DIR/carrierconfig-*-8991*-*.xml; do
    [ -f "$f" ] || continue; case $f in *-override-*) continue ;; esac
    b=${f##*/}; b=${b#carrierconfig-}; b=${b%.xml}       # <package>-<iccid>-<carrier id>
    cid=${b##*-}; b=${b%-*}; iccid=${b##*-}; pkg=${b%-*}
    case $iccid in 8991[0-9]*) echo "$f $CC_DIR/carrierconfig-$pkg-override-$iccid-$cid.xml" ;; esac
  done
}
natroam_apply() {
  natroam_files > $R/natroam.list
  [ -s $R/natroam.list ] || { log "natroam: no Indian SIM (ICCID 8991...) has a carrier config yet; insert one and apply again"; return 1; }
  changed=1
  while read f o; do
    ver=$(sed -n 's|.*name="__carrier_config_package_version__">\([^<]*\)<.*|\1|p' $f | head -n 1)
    [ -n "$ver" ] || { log "natroam: no package version in ${f##*/}; skipped that SIM"; continue; }
    if [ -f $o ] && ! grep -qxF "$o" $NROAM 2>/dev/null; then
      log "natroam: an override for one SIM already exists (not ours); left alone"; continue
    fi
    printf '%s\n' '<bundle>' '<string-array name="gsm_nonroaming_networks_string_array" num="3">' \
      '<item value="404" />' '<item value="405" />' '<item value="406" />' '</string-array>' \
      "<string name=\"__carrier_config_package_version__\">$ver</string>" '</bundle>' > $R/natroam.xml
    if ! cmp -s $R/natroam.xml $o 2>/dev/null; then
      owe "natroam: carrier config override"
      cat $R/natroam.xml > $o; chown 1001:1001 $o; chmod 600 $o; chcon u:object_r:radio_data_file:s0 $o
      grep -qxF "$o" $NROAM 2>/dev/null || echo "$o" >> $NROAM
      changed=0
    fi
  done < $R/natroam.list
  rm -f $R/natroam.xml $R/natroam.list
  log "natroam: Indian networks (404/405/406) count as home on Indian SIMs; national roaming no longer shows 'R'"
  return $changed   # 0: a file changed, so the Phone app has to reload it
}
natroam_on() { [ -s $NROAM ] || return 1; while read o; do [ -f "$o" ] || return 1; done < $NROAM; }
natroam_off() {   # delete our override files; 0 if any was removed
  [ -s $NROAM ] || { rm -f $NROAM; return 1; }
  while read o; do rm -f "$o"; done < $NROAM; rm -f $NROAM
}

# ---------- Notification highlights (Galaxy AI priority + summaries) ----------
# One UI 8.5's Notification highlights sorts the notifications Android thinks important to the top of
# the panel and summarizes long or repeated chat notifications. The S23 firmware already carries all of
# it: NotificationManagerService's summarize path (NotiSummaryManager/NotiSummarizer), the Settings
# pages and com.samsung.android.intellivoiceservice's SummarizationService. What's off is the gate:
# NotificationManagerService's NmRune flags read SEC_FLOATING_FEATURE_GENAI_CONFIG_LLM_VERSION (the
# second number must be >= 70), COMMON_CONFIG_AI_VERSION (>= 20261) and
# FRAMEWORK_SUPPORT_PERSONALIZED_DATA_CORE, and the S23 firmware has no LLM version at all. The two
# switches are Secure settings that the Settings page (Notification highlights) would write; that page
# is hidden on the S23 because SecSettings' bool/config_na_enable is false, so they're set here.
# Summaries run on the phone (intellivoiceservice, no network) when the screen is off and the phone is
# idle, and need a Samsung account signed in. The model weights aren't on this phone though: Samsung
# ships them as com.samsung.android.offline.language.model, whose version list covers sm8650 and
# newer, not the S23's sm8550, so SIS answers pfd is null and no summary appears yet.
NH_UNDO=$V/undo/noti_intelligence   # the three settings as they were before the first apply
NH_KEYS="noti_intelligence_summarize_content noti_intelligence_priority_content noti_intelligence_priority_conversation"
nh_on() { [ "$(settings get secure noti_intelligence_summarize_content)" = 1 ]; }
nh_apply() {
  [ "$(getprop sys.user.0.ce_available)" = true ] ||
    log "highlights: storage is locked until the first unlock, so the summarization service wasn't checked; kept on as the last apply left it"
  if [ ! -f $NH_UNDO ]; then mkdir -p $V/undo; for k in $NH_KEYS; do echo "$k $(settings get secure $k)" >> $NH_UNDO; done; fi
  ff_set GENAI_CONFIG_LLM_VERSION 0.81
  ff_set COMMON_CONFIG_AI_VERSION 20263
  ff_set FRAMEWORK_SUPPORT_PERSONALIZED_DATA_CORE TRUE
  for k in $NH_KEYS; do settings put secure $k 1; done
  nh_on || { log "highlights: couldn't write the notification intelligence settings"; return 1; }
  [ -n "$(nh_row)" ] || log "highlights: no Settings patch for $(getprop ro.build.PDA), so its page stays hidden (the switches above still work)"
  log "highlights: notification priority and summaries on"
}
nh_off() {   # 0 if anything we set was still there
  c=1
  if [ -f $NH_UNDO ]; then   # put back what was there before (wideflash's pattern)
    while read k v; do
      if [ "$v" = null ]; then settings delete secure $k >/dev/null 2>&1 && c=0
      else settings put secure $k "$v" >/dev/null 2>&1 && c=0; fi
    done < $NH_UNDO
    rm -f $NH_UNDO; return $c
  fi
  for k in $NH_KEYS; do
    [ "$(settings get secure $k)" = 1 ] || continue
    settings delete secure $k && c=0
  done
  return $c
}

# rambler: Gboard's Rambler voice typing (Gemini dictation that drops filler words and takes spoken edits),
# which Google turns on only for Pixel 10 and 11. Gboard 18.x has all of it; the server sends
# enable_agentic_dictation=false and switches off Rambler's toolbar and motion flags elsewhere. Gboard
# reads its flags in this order: hermetic override, its own local override store (shared_prefs/
# flag_override.xml, the in-app flag editor's), then the server's values, so a value there wins and stays
# until Gboard's storage is cleared. The set below is PixelBoard's (github.com/Akshayykadam/PixelBoard,
# GboardRambler1803StockPolicy), the patched Gboard reported to bring the Pixel's Rambler to other phones.
# Other overrides in the file are kept; the file as it was is saved once and put back on undo.
GB_PKG=com.google.android.inputmethod.latin; GB_PREFS=/data/user/0/$GB_PKG/shared_prefs
GB_OVR=$GB_PREFS/flag_override.xml; RB_UNDO=$V/undo/gboard_flag_override
RB_TRUE="enable_agentic_dictation config_agentic_dictation enable_jetson_in_toolbar filter_rambler_contributed_input_view_session
  enable_rambler_al_toolbar_overflow_menu enable_hide_rambler_al_idling_state rambler_motion_with_gradient_color
  agentic_dictation_spot_light2 agentic_dictation_new_gi_motion enable_jetson_s3_quota_experiment_override
  agentic_dictation_disable_pre_session_quota_check enable_pcm_audio_caching_for_offline_fallback show_rambler_dict_settings"
RB_FALSE="enable_rambler_al_toolbar agentic_dictation_enable_proactive_parallel_asr agentic_dictation_enable_seamless_fallback"
RB_LONG="ad_activation_type=2"
rb_names() { echo $RB_TRUE $RB_FALSE ${RB_LONG%%=*} | tr ' ' '|'; }
rambler_on() { grep -q 'name="enable_agentic_dictation" value="true"' $GB_OVR 2>/dev/null; }
rambler_write() {   # $1: new file content's path; keeps an existing file's owner and label, sets them on a new one
  # Swapped in whole with a rename and Gboard stopped after it (#153): Android restarts the keyboard right
  # away, so writing in place after the stop let a fresh Gboard read the file half-written (cat truncates
  # first) or still old, and save that copy back over ours later. A leftover .bak would replace the file
  # at Gboard's next load, as Android's preferences do after an interrupted write.
  rb_ref=$GB_OVR; [ -f $GB_OVR ] || rb_ref=$GB_PREFS
  cp "$1" $GB_OVR.s23new; chown $(stat -c %u:%g $rb_ref) $GB_OVR.s23new; chmod 660 $GB_OVR.s23new
  chcon $(ls -Zd $rb_ref | awk '{print $1}') $GB_OVR.s23new
  am force-stop $GB_PKG
  rm -f $GB_OVR.bak; mv -f $GB_OVR.s23new $GB_OVR
  am force-stop $GB_PKG   # Gboard reads the overrides when it starts
}
rambler_apply() {
  # Gboard's storage is locked until the first unlock after a boot; the file from the last apply stays in effect,
  # so it counts as on when that apply left it on (its undo copy is there until rambler_off)
  if [ ! -d $GB_PREFS ]; then
    if [ "$(getprop sys.user.0.ce_available)" != true ] && { [ -e $RB_UNDO ] || [ -e $RB_UNDO.absent ]; }; then
      log "rambler: Gboard's storage is locked until the first unlock; the flag overrides from the last apply stay on"; return 0
    fi
    log "rambler: Gboard's storage isn't readable yet (locked until the first unlock, or Gboard was never opened); open Gboard once and apply again"; return 1
  fi
  mkdir -p $R $V/undo
  if [ ! -e $RB_UNDO ] && [ ! -e $RB_UNDO.absent ]; then
    if [ -f $GB_OVR ]; then cp $GB_OVR $RB_UNDO; else : > $RB_UNDO.absent; fi
  fi
  # Android writes a preferences file with no entries as <map /> (self-closing); that, an empty file or no
  # file at all starts a new map. Anything else without <map> isn't a file we understand.
  if grep -q '<map>' $GB_OVR 2>/dev/null; then rb_base=keep
  elif [ ! -s $GB_OVR ] || grep -qE '<map ?/>' $GB_OVR; then rb_base=new
  else log "rambler: Gboard's flag_override.xml isn't a preferences file this understands; left alone"; return 1; fi
  { if [ $rb_base = keep ]; then grep -vE "name=\"($(rb_names))\"|</map>" $GB_OVR
    else echo '<?xml version="1.0" encoding="utf-8" standalone="yes" ?>'; echo '<map>'; fi
    for k in $RB_TRUE; do echo "    <boolean name=\"$k\" value=\"true\" />"; done
    for k in $RB_FALSE; do echo "    <boolean name=\"$k\" value=\"false\" />"; done
    for kv in $RB_LONG; do echo "    <long name=\"${kv%%=*}\" value=\"${kv#*=}\" />"; done
    echo '</map>'; } > $R/gboard_flags.xml
  if cmp -s $R/gboard_flags.xml $GB_OVR; then log "rambler: on (Gboard's flag overrides already in place)"; rm -f $R/gboard_flags.xml; return 0; fi
  rambler_write $R/gboard_flags.xml; rm -f $R/gboard_flags.xml
  rambler_on || { log "rambler: couldn't write Gboard's flag overrides"; return 1; }
  log "rambler: on; pick it in Gboard settings > Voice typing > Dictation type > Rambler"
}
rambler_off() {   # put Gboard's flag_override.xml back as it was; 0 if it changed
  [ -e $RB_UNDO ] || [ -e $RB_UNDO.absent ] || return 1
  [ -d $GB_PREFS ] || return 1   # locked: try again next time
  if [ -e $RB_UNDO.absent ]; then am force-stop $GB_PKG; rm -f $GB_OVR
  else rambler_write $RB_UNDO; fi
  rm -f $RB_UNDO $RB_UNDO.absent
}

# ---------- usbncm: USB tethering over CDC-NCM (for Macs) ----------
# Samsung's USB tethering is RNDIS (gsi.rndis, Qualcomm's IPA path), which macOS has no driver for. macOS (AppleUSBNCM,
# interface class 2 subclass 13), Linux (cdc_ncm) and Windows 11 (UsbNcm.sys) drive CDC-NCM without extra drivers.
# AOSP's Tethering module can do USB tethering over NCM, and the S23 has every other piece:
# - Tethering (com.google.android.tethering 373041100, TetheringConfiguration): mUsbTetheringFunction comes from the
#   Settings.Global key tether_force_usb_functions (not DeviceConfig), defaulting to config_tether_usb_functions (0
#   = RNDIS, 1 = NCM). With 1, setUsbTethering() asks UsbManager for FUNCTION_NCM (1024) instead of FUNCTION_RNDIS (32),
#   and tetherableUsbRegexs becomes config_tether_ncm_regexs ([ncm\d]). Tethering watches the key (SettingsObserver):
#   a change re-reads the config and stops USB/NCM tethering, so no framework restart. dumpsys tethering prints
#   "mUsbTetheringFunction: RNDIS|NCM".
# - Samsung's UsbDeviceManager (legacy handler, vendor.usb.use_gadget_hal=0) passes NCM through (areSettableFunctions;
#   Knox's restriction policy only filters adb) as sys.usb.config=ncm[,adb], and init.qcom.usb.rc links
#   functions/ncm.0 for both (CONFIG_USB_CONFIGFS_NCM=y).
# - The catch: the kernel names the NCM interface usb0 (u_ether's default), which doesn't match ncm\d, so Tethering
#   would find no interface to serve. Before the function's first use in a boot its configfs ifname takes a pattern
#   (u_ether, "support configuring interface names", Linux 5.12): ncm%d gives ncm0. configfs is in RAM, so a reboot
#   puts the kernel's default back.
# Samsung's Settings switch (SecUsbTetherPreferenceController) starts TETHERING_USB, so it brings NCM up; but with a
# tethered ncm interface it shows itself off and greyed out, "Unable to enable USB tethering. USB port being used by
# MirrorLink." (usb_tethering_disabled_ncm_subtext). Unplugging the cable stops it (UsbDeviceManager goes back to the
# default functions), as does picking another mode in the USB notification.
# The setting is stored by Android and stays after a reboot: un-picking or removing the module deletes it. While it's
# 1 and the module didn't run in a boot (no root, module disabled), USB tethering comes up with no IP serving; without
# root, adb shell settings delete global tether_force_usb_functions puts RNDIS back.
UN_KEY=tether_force_usb_functions
UN_FN=/config/usb_gadget/g1/functions/ncm.0
UN_UNDO=$V/undo/usbncm   # the setting as it was before the first apply
# The phone's name on the computer: the gadget's product string (Samsung's init.qcom.usb.rc writes SAMSUNG_Android to g1
# and g2 once, at post-fs-data; nothing rewrites it later) becomes Settings > About phone > Name (the Bluetooth name if
# that's empty), so macOS calls the network port e.g. "Ankur's S23 Ultra". The host reads it at enumeration, so it
# shows from the next replug; each apply writes the current name. configfs is RAM: a reboot brings SAMSUNG_Android back.
# The string the name replaced is kept per gadget in $UN_UNDO.name.<gadget> and written back on undo. Cosmetic: usbncm
# counts as on whether or not the rename took.
UN_GADGETS="g1 g2"
un_name() {   # the name to show; no control characters, at most 126 bytes (the kernel's USB string limit, so also at most
              # 126 UTF-16 units), cut between characters; 1 if there's none
  for un_k in "global device_name" "secure bluetooth_name"; do
    un_s=$(settings get $un_k 2>/dev/null | tr -d '[:cntrl:]')
    [ -n "$un_s" ] && [ "$un_s" != null ] && break; un_s=
  done
  [ -n "$un_s" ] || return 1
  un_n=0; un_c=0
  for un_b in $(printf '%s' "$un_s" | od -An -tu1 -v); do
    { [ $un_b -lt 128 ] || [ $un_b -ge 192 ]; } && un_c=$un_n   # a character starts at this byte
    [ $un_n -eq 126 ] && { printf '%s' "$un_s" | head -c $un_c; return 0; }
    un_n=$((un_n+1))
  done
  printf '%s' "$un_s"
}
un_rename() {   # show the phone's name as the USB product string; always 0
  un_s=$(un_name) || return 0
  un_ok=0
  for un_g in $UN_GADGETS; do
    un_p=/config/usb_gadget/$un_g/strings/0x409/product; [ -e $un_p ] || continue
    un_v=$(cat $un_p 2>/dev/null)
    if [ ! -f $UN_UNDO.name.$un_g ] && [ -n "$un_v" ]; then   # keep the first string replaced, not our own
      [ "$un_v" = "$un_s" ] && un_v=SAMSUNG_Android   # renamed already with nothing kept: Samsung's init value
      mkdir -p $V/undo; printf '%s' "$un_v" > $UN_UNDO.name.$un_g
    fi
    [ "$un_v" = "$un_s" ] || printf '%s' "$un_s" > $un_p 2>/dev/null
    [ "$(cat $un_p 2>/dev/null)" = "$un_s" ] && un_ok=1
  done
  [ $un_ok = 1 ] && log "usbncm: the phone shows up on computers as \"$un_s\" (after replugging)"
  return 0
}
un_unname() {   # put the product strings back as they were
  for un_g in $UN_GADGETS; do
    [ -f $UN_UNDO.name.$un_g ] || continue
    un_p=/config/usb_gadget/$un_g/strings/0x409/product
    [ -e $un_p ] && printf '%s' "$(cat $UN_UNDO.name.$un_g)" > $un_p 2>/dev/null
    rm -f $UN_UNDO.name.$un_g
  done
}
un_tether() { dumpsys tethering 2>/dev/null | grep -m1 -o 'mUsbTetheringFunction: [A-Z]*' | cut -d' ' -f2; }
un_ifname_ok() { case "$(cat $UN_FN/ifname 2>/dev/null)" in ncm*) return 0 ;; esac; return 1; }
un_on() { [ "$(settings get global $UN_KEY 2>/dev/null)" = 1 ] && un_ifname_ok; }
un_ifname() {   # the NCM interface must be called ncm<N> (Tethering's regex); 0 when it is or will be
  un_ifname_ok && return 0
  un_n=$(cat $UN_FN/ifname 2>/dev/null)
  case "$un_n" in
    usb[0-9]*)   # the NCM function was already used in this boot: rename the interface while it's down
      ip link show "$un_n" 2>/dev/null | grep -q '[<,]UP[,>]' || ip link set dev "$un_n" name ncm0 2>/dev/null ;;
    *) echo 'ncm%d' > $UN_FN/ifname 2>/dev/null ;;   # not used yet: the kernel names it at the first use
  esac
  un_ifname_ok
}
usbncm_apply() {
  un_ifname || { log "usbncm: skipped: the NCM interface is $(cat $UN_FN/ifname 2>/dev/null) and can't be renamed to ncm0 while it's in use; unplug the cable and apply again, or reboot"; return 1; }
  [ "$(settings get global $UN_KEY 2>/dev/null)" = 1 ] && [ "$(un_tether)" = NCM ] && { log "usbncm: on (USB tethering uses NCM)"; un_rename; return 0; }
  [ -f $UN_UNDO ] || { mkdir -p $V/undo; v=$(settings get global $UN_KEY 2>/dev/null); echo "$v" > $UN_UNDO; }   # through the shell (see wifi_down)
  dumpsys tethering 2>/dev/null | grep -q '^ *rndis[0-9]* - TetheredState' && un_was=1 || un_was=0
  settings put global $UN_KEY 1
  un_i=0; until [ "$(un_tether)" = NCM ] || [ $un_i -ge 10 ]; do un_i=$((un_i+1)); sleep 0.5; done   # the observer runs on Tethering's thread
  if [ "$(un_tether)" != NCM ]; then
    log "usbncm: Tethering still reports $(un_tether | grep . || echo nothing) after setting $UN_KEY=1; putting it back"; un_off; return 1
  fi
  [ $un_was = 1 ] && log "usbncm: USB tethering was on over RNDIS; Android stopped it: turn it on again to tether over NCM"
  log "usbncm: on; plug in the Mac, then Settings > Connections > Mobile Hotspot and Tethering > USB tethering (the switch then greys out with a MirrorLink note while NCM is on; unplug to stop)"
  un_rename
}
un_off() {   # put the setting back as it was; 0 if it changed
  c=1
  if [ -f $UN_UNDO ]; then
    v=$(cat $UN_UNDO); rm -f $UN_UNDO
    case "$v" in *[!0-9]*) v=null ;; esac   # not a number: unset (older versions saved an error message here)
    if [ "$v" = null ] || [ -z "$v" ]; then
      [ "$(settings get global $UN_KEY 2>/dev/null)" = null ] || { settings delete global $UN_KEY >/dev/null 2>&1; c=0; }
    elif [ "$(settings get global $UN_KEY 2>/dev/null)" != "$v" ]; then settings put global $UN_KEY "$v"; c=0; fi
  elif [ "$(settings get global $UN_KEY 2>/dev/null)" = 1 ]; then settings delete global $UN_KEY >/dev/null 2>&1; c=0; fi
  # an interface the kernel hasn't made yet gets its default name back; a made one keeps ncm0 until a reboot (harmless)
  [ "$(cat $UN_FN/ifname 2>/dev/null)" = 'ncm%d' ] && echo 'usb%d' > $UN_FN/ifname 2>/dev/null
  un_unname   # cosmetic: doesn't count as a change
  return $c
}

# ---------- nosecure: screenshots everywhere ----------
# Screenshots, screen recording and Circle to Search in apps that block them (FLAG_SECURE). Android's own developer
# switch, nothing patched: WindowState.isSecureLocked() returns false first thing while
# WindowManagerService.mDisableSecureWindows is set, so no window gets a secure surface (FLAG_SECURE, and the
# Knox/admin capture policies checked after it). The window manager copies the secure setting disable_secure_windows
# into that field when the setting changes, but only if ro.debuggable is 1 at that moment
# (SettingsObserver.updateDisableSecureWindows reads it each time). So: ro.debuggable 1 for about a second, flip the
# setting, wait until dumpsys shows the field on, put ro.debuggable back, and set the setting back to 0 (ignored now
# that ro.debuggable is 0 again, so the field stays on and the settings database stays stock). It lasts until
# system_server restarts; the apply sets it again after its own framework restart, and the boot apply at every boot.
nsec_on() { dumpsys window windows 2>/dev/null | grep -q 'mDisableSecureWindows=true'; }
nsec_known() { dumpsys window windows 2>/dev/null | grep -q 'mDisableSecureWindows='; }
nsec_set() {   # nsec_set 1|0: turn the window manager's field on or off
  RP=/data/adb/ksu/bin/resetprop; [ -x $RP ] || { log "nosecure: KernelSU resetprop not found; skipped"; return 1; }
  nsec_dbg=$(getprop ro.debuggable); [ -n "$nsec_dbg" ] || nsec_dbg=0
  $RP ro.debuggable 1 || { log "nosecure: couldn't set ro.debuggable; skipped"; return 1; }
  settings put secure disable_secure_windows $((1 - $1)); settings put secure disable_secure_windows $1   # a change, so the observer runs
  n=15; while [ $n -gt 0 ]; do if [ $1 = 1 ]; then nsec_on && break; else nsec_on || break; fi; sleep 0.2; n=$((n - 1)); done
  $RP ro.debuggable $nsec_dbg
  settings delete secure disable_secure_windows >/dev/null 2>&1   # it was unset; the field keeps its value
  [ $n -gt 0 ]
}
nosecure_apply() {
  nsec_on && { log "nosecure: on (apps can't block screenshots)"; return 0; }
  if nsec_set 1; then log "nosecure: on; apps can no longer block screenshots, screen recording or Circle to Search (until a reboot; set again at boot)"
  else log "nosecure: the window manager didn't take the switch; apps can still block screenshots"; return 1; fi
}

# ---------- lmkfix: fewer background apps killed ----------
# Samsung's lmkd (One UI 7 and later) kills cached apps when a memory watermark is breached and swap is "low". The
# low line comes from RAM Plus (sys.lmk.slmk_16up_swap_used_threshold_kb: 90% of RAM Plus in use, so 40-46% of swap
# still free), and it takes free swap as the smaller of SwapFree and the reclaimable RAM x swap_compression_ratio,
# which is 1 unless set. zram holds about 3 times the RAM it uses (2.3 GB in 0.73 GB on an S918W), so at ratio 1 a
# phone with 8 GB of swap free counts as low on swap nearly all the time, and lmkd killed cached apps every few
# seconds ("low watermark is breached and swap is low (8036604kB < 4823444kB)": 809 kills in a day, up to 113 an hour). The ratio
# is lmkd's own setting. Set through device_config (lmkd_native) it doesn't last: Google's config sync replaces a
# server namespace whole, so on the next sync (one ran a minute after a framework restart on an S918W) the key is
# deleted and lmkd goes back to 1. So this sets lmkd's fallback, ro.lmk.swap_compression_ratio (resetprop), which it
# reads when persist.device_config.lmkd_native.swap_compression_ratio is unset or empty and which no sync touches.
# It lasts until a reboot (the boot apply sets it again). lmkd re-reads its settings on lmkd.reinit, so nothing
# restarts. The value the property had is kept in $LMK_UNDO and put back on undo.
LMK_RO=ro.lmk.swap_compression_ratio; LMK_DC=persist.device_config.lmkd_native.swap_compression_ratio; LMK_VAL=3
LMK_UNDO=$V/undo/lmkfix
lmk_eff() {   # the ratio lmkd uses: the device_config value if it's a number, else the ro.lmk one, else 1
  v=$(getprop $LMK_DC); case "$v" in ''|*[!0-9]*) v=$(getprop $LMK_RO) ;; esac
  case "$v" in ''|*[!0-9]*) v=1 ;; esac; echo $v
}
lmk_on() { [ "$(lmk_eff)" = $LMK_VAL ]; }
lmkfix_apply() {
  lmk_on && { log "lmkfix: on (lmkd counts zram at ${LMK_VAL}x)"; return 0; }
  RP=/data/adb/ksu/bin/resetprop; [ -x $RP ] || { log "lmkfix: KernelSU resetprop not found; skipped"; return 1; }
  mkdir -p $V/undo; [ -f $LMK_UNDO ] || { v=$(getprop $LMK_RO); echo "$v" > $LMK_UNDO; }
  $RP $LMK_RO $LMK_VAL; setprop lmkd.reinit 1
  lmk_on || { log "lmkfix: set $LMK_RO=$LMK_VAL, but lmkd uses $(lmk_eff): a config push set $LMK_DC=$(getprop $LMK_DC), which comes first"; return 1; }
  log "lmkfix: on; lmkd counts zram at ${LMK_VAL}x and kills fewer background apps"
}
lmk_off() {   # put the property back as it was; 0 if it changed
  [ -f $LMK_UNDO ] || return 1   # only what an apply set
  v=$(cat $LMK_UNDO 2>/dev/null); rm -f $LMK_UNDO; RP=/data/adb/ksu/bin/resetprop
  case "$v" in ''|*[!0-9]*) $RP -d $LMK_RO >/dev/null 2>&1 ;; *) $RP $LMK_RO "$v" ;; esac   # unset, or not a number
  setprop lmkd.reinit 1; return 0
}

# ---------- netspeed: network speed in the status bar ----------
# SystemUI has Samsung's network speed meter (NetspeedView). NetspeedViewController shows it while the screen is on
# and Settings.System network_speed is 1 (SettingsHelper.isShowNetworkSpeedInStatusBar) or Good Lock QuickStar's
# quickstar_indicator_show_netspeed is. Settings offers the switch (Notifications > Advanced settings > Network speed)
# only where SUPPORT_NETWORK_SPEED is set, which it isn't on most S23 firmware, so this sets the setting. SystemUI
# watches it: no restart. The value it had is kept in $NS_UNDO and put back on undo.
NS_KEY=network_speed; NS_UNDO=$V/undo/netspeed
ns_on() { [ "$(settings get system $NS_KEY 2>/dev/null)" = 1 ]; }
netspeed_apply() {
  ns_on && { log "netspeed: on"; return 0; }
  mkdir -p $V/undo; [ -f $NS_UNDO ] || { v=$(settings get system $NS_KEY 2>/dev/null); echo "$v" > $NS_UNDO; }   # through the shell, as lmkfix
  settings put system $NS_KEY 1 >/dev/null 2>&1
  ns_on || { log "netspeed: couldn't set $NS_KEY"; return 1; }
  log "netspeed: on; the status bar shows the network speed"
}
ns_off() {   # put the setting back as it was; 0 if it changed
  [ -f $NS_UNDO ] || return 1   # only what an apply set
  v=$(cat $NS_UNDO 2>/dev/null); rm -f $NS_UNDO
  case "$v" in ''|null|*[!0-9]*) settings delete system $NS_KEY >/dev/null 2>&1 ;;
    *) settings put system $NS_KEY "$v" >/dev/null 2>&1 ;; esac
  return 0
}

# ---------- wifilog: stop Qualcomm's Wi-Fi debug logger ----------
# Samsung's /vendor/etc/init/hw/init.target.rc starts "service vendor.cnss_diag /system/vendor/bin/cnss_diag -q -f -t
# HELIUM" (class main, oneshot) at every boot, on user/release-keys builds too. It writes the Wi-Fi firmware's and
# host driver's DEBUG logs (a line for every packet) to /data/vendor/log/wifi/ (cnss_fw_logs_*.txt,
# host_driver_logs_*.txt, 30 MB files, about 220 MB kept): on an S918W about 13 GB written a day (70 GB in 5.4 days,
# a new file every 1-2 minutes with traffic) and 90 minutes of CPU, for logs only a bug report reads. Wi-Fi doesn't
# need it: cnss-daemon is the real Wi-Fi helper and vendor.cnss_dumpcollector keeps the firmware crash dumps, and
# neither is touched. This asks init to stop the service (ctl.stop) and deletes the logs it left (not the ramdump
# link). It lasts until a reboot; the boot apply stops it again. init starts it again only at boot and on
# vold.decrypt=trigger_restart_framework, which the apply's zygote restart doesn't set; the apply checks after it
# all the same (wl_again). $WL_MARK (in /dev, so a reboot clears it) says an apply of this boot stopped it, and only
# then does un-picking start it again.
WL_SVC=vendor.cnss_diag; WL_DIR=/data/vendor/log/wifi; WL_MARK=/dev/s23tweaks_wifilog
wl_state() { getprop init.svc.$WL_SVC; }
wl_on() { [ "$(wl_state)" = stopped ]; }
wl_known() { [ -n "$(wl_state)" ] || grep -qs "^service $WL_SVC " /vendor/etc/init/hw/*.rc /vendor/etc/init/*.rc; }
wl_stop() {   # 0 once init says it's stopped (up to 5 s)
  setprop ctl.stop $WL_SVC
  n=25; until wl_on; do n=$((n-1)); [ $n = 0 ] && return 1; sleep 0.2; done
}
wifilog_apply() {
  if wl_on; then log "wifilog: on (Qualcomm's Wi-Fi debug logger is stopped)"
  else
    : > $WL_MARK   # before the stop, so un-picking starts it again even if this one is cut short
    wl_stop || { log "wifilog: asked init to stop $WL_SVC, but it's still $(wl_state | grep . || echo "?")"; return 1; }
    log "wifilog: on; Qualcomm's Wi-Fi debug logger ($WL_SVC) is stopped until a reboot (stopped again at boot)"
  fi
  wl_f=$(ls $WL_DIR/cnss_fw_logs_*.txt $WL_DIR/host_driver_logs_*.txt 2>/dev/null); [ -n "$wl_f" ] || return 0
  wl_mb=$(du -k $wl_f 2>/dev/null | awk '{s += $1} END {print int(s / 1024)}')
  rm -f $wl_f; log "wifilog: deleted the logs it had written in $WL_DIR (${wl_mb:-?} MB)"
  return 0
}
wl_off() {   # start it again if an apply of this boot stopped it; 0 if it did
  [ -e $WL_MARK ] || return 1
  rm -f $WL_MARK; wl_on && setprop ctl.start $WL_SVC
  return 0
}
wl_again() {   # after the framework restart: stopped still?
  wl_on && return 0
  if wl_stop; then log "wifilog: the Wi-Fi debug logger came back after the framework restart; stopped again"
  else log "wifilog: the Wi-Fi debug logger came back after the framework restart and didn't stop ($(wl_state))"; return 1; fi
}

# ---------- uiprotect: keep the always-visible UI out of swap ----------
# On an 8 GB S23 Ultra with lmkfix the phone keeps many apps cached and swaps hard (about 24 MB/s idle at swappiness
# 130), and the kernel swapped out the processes that are always on screen as readily as cached apps: SystemUI 104 MB,
# the launcher 62 MB, Gboard 81 MB, the live wallpaper 75 MB, system_server 126 MB (SM-S918B, 2026-12-15). Their
# "slow UI thread" frames were swap-in major faults, not the GPU, heat or the CPU. cgroup v2 has the memory controller
# (memory in cgroup.controllers, mounted with memory_recursiveprot), but Android leaves the root's subtree_control
# empty, so memory.low can't be set. This turns the controller on for the root, apps and system groups (never inside a
# uid_N group: pages charge to uid_N, the level memory.low is set on) and sets memory.low on the UI apps' uid groups
# and on system/uid_1000 (system_server, surfaceflinger). Reclaim then takes from everything else first; background
# apps can still be swapped out or closed. memory.low is best-effort: under extreme pressure the kernel still reclaims
# it, so it can't lock the phone up. Measured live: SystemUI janky frames 8.7% -> 6.8%, the UI apps' major faults in
# a 2.5-minute app-switching run 9917/11103/2135 -> 347/97/30, and lmkd still made no kills.
#  - Charges stay where they were made: memory used before the controller was on stays in the root group, and pages
#    swapped out then come back there. So module/post-fs-data.sh turns it on before zygote starts (with "Turn features
#    back on after a restart"), and an apply that has to turn it on itself owes the framework restart.
#  - Android makes apps/uid_N when an app's first process starts and can remove it when the app dies, which loses its
#    memory.low. The "uiwatch" helper puts the values back every 15 s (file reads only), and looks the packages up again
#    every 5 minutes: the home app, the keyboard and the live wallpaper can change.
#  - With memory_recursiveprot a parent's memory.low larger than the sum of its children's is spread over all its
#    children by usage, cached apps too: apps/memory.low is kept equal to the sum of the values set.
#  - cgroup v2 refuses a controller in subtree_control of a group with processes of its own: apps/ and system/ must have
#    none (both had none on the phones checked).
# Only cgroup files (kernel memory) change: nothing on a partition, so a reboot without it is stock. Un-picking stops the
# helper and puts every memory.low it set back to 0; the controller stays on until a reboot (harmless).
# Sizes in MB, defaults below; /data/adb/s23tweaks/uiprotect.conf can override them, one "name=MB" a line
# (systemui, launcher, ime, wallpaper, system), read when the helper looks the packages up.
UP_CG=/sys/fs/cgroup; UP_CONF=$V/uiprotect.conf
UP_EARLY=/dev/s23tweaks_uiprotect_early   # post-fs-data.sh turned it on before zygote (what, and when)
UP_SET=/dev/s23tweaks_uiprotect_set       # every group whose memory.low this boot's helper wrote, for up_off
UP_CHK=$V/uiprotect.bootcheck; UP_NOEARLY=$V/uiprotect.noearly   # post-fs-data.sh's boot fail-safe (see there)
up_has() { up_s=""; read -r up_s 2>/dev/null < $1/cgroup.subtree_control; case " $up_s " in *" memory "*) return 0 ;; esac; return 1; }
up_empty() { up_p=""; read -r up_p 2>/dev/null < $1/cgroup.procs; [ -z "$up_p" ]; }
up_ctl_on() { up_has $UP_CG && up_has $UP_CG/apps && up_has $UP_CG/system; }
up_on() { up_ctl_on && running uiwatch; }
up_known() { grep -qw memory $UP_CG/cgroup.controllers 2>/dev/null; }
up_can() {   # every group can take the controller; why not in UP_WHY
  UP_WHY=""
  for up_g in apps system; do
    if [ ! -d $UP_CG/$up_g ]; then UP_WHY="there's no $UP_CG/$up_g group"; return 1; fi
    up_has $UP_CG/$up_g || up_empty $UP_CG/$up_g || { UP_WHY="$UP_CG/$up_g has processes of its own"; return 1; }
  done
}
up_enable() {
  up_has $UP_CG || { echo +memory > $UP_CG/cgroup.subtree_control; } 2>/dev/null
  for up_g in system apps; do
    up_has $UP_CG/$up_g || { echo +memory > $UP_CG/$up_g/cgroup.subtree_control; } 2>/dev/null
  done
  up_ctl_on
}
up_mb() {   # NAME DEFAULT: the size in MB from uiprotect.conf (a whole number up to 4096), else DEFAULT
  up_v=$(sed -n "s/^[[:space:]]*$1[[:space:]]*=[[:space:]]*\([0-9][0-9]*\)[[:space:]]*\$/\1/p" $UP_CONF 2>/dev/null | tail -n 1)
  case "$up_v" in ''|*[!0-9]*) up_v=$2 ;; esac
  [ "$up_v" -le 4096 ] 2>/dev/null || up_v=$2
  echo $up_v
}
# up_targets: the groups and their sizes, in UP_T ("uid:MB:bytes:label:package" each; one entry a uid) and UP_SYS_B.
# Bytes from awk: the shell's sums are 32-bit. UP_MISS=1 when a lookup got no answer (the framework is restarting):
# the helper asks again sooner, as it does before the first unlock. UP_NOHOME=1: the home app is still FallbackHome.
up_targets() {
  UP_T=""; UP_MISS=0; UP_NOHOME=0; up_seen=" "; up_l=""
  up_add() {   # PACKAGE MB LABEL
    [ -n "$1" ] && [ "$1" != android ] || return 0
    up_u=$(stat -c %u /data/user_de/0/$1 2>/dev/null)
    case "$up_u" in ''|*[!0-9]*) return 0 ;; esac
    [ "$up_u" -ge 10000 ] || return 0   # a system uid's group is under system/
    case "$up_seen" in *" $up_u "*) return 0 ;; esac   # the wallpaper can be SystemUI's own (ImageWallpaper)
    up_seen="$up_seen$up_u "; up_l="$up_l $up_u:$2:$3:$1"
  }
  up_add com.android.systemui $(up_mb systemui 500) SystemUI
  up_h=$(cmd package resolve-activity --brief -a android.intent.action.MAIN -c android.intent.category.HOME 2>/dev/null | tail -n 1)
  # before the first unlock the home app is Settings' FallbackHome (uid 1000, skipped): the launcher isn't known yet, so
  # it counts as a miss and the helper asks again every 30 s until the real one answers
  case "$up_h" in
    *FallbackHome*) UP_MISS=1; UP_NOHOME=1 ;;
    */*) up_add "${up_h%%/*}" $(up_mb launcher 300) launcher ;;
    *) UP_MISS=1 ;;
  esac
  [ "$(getprop sys.user.0.ce_available)" = true ] || UP_MISS=1   # the home app can still change at the unlock
  up_i=$(settings get secure default_input_method 2>/dev/null)
  case "$up_i" in */*) up_add "${up_i%%/*}" $(up_mb ime 200) keyboard ;; *) UP_MISS=1 ;; esac
  up_wp=$(dumpsys wallpaper 2>/dev/null | grep -m 1 mWallpaperComponent)
  case "$up_wp" in
    *ComponentInfo\{*/*) up_wp=${up_wp#*ComponentInfo\{}; up_add "${up_wp%%/*}" $(up_mb wallpaper 160) wallpaper ;;
    '') UP_MISS=1 ;;
  esac
  UP_T=$(echo $up_l | awk '{ for (i = 1; i <= NF; i++) { split($i, f, ":"); printf "%s:%s:%.0f:%s:%s ", f[1], f[2], f[2] * 1048576, f[3], f[4] } }')
  UP_SYS_M=$(up_mb system 900); UP_SYS_B=$(awk -v m=$UP_SYS_M 'BEGIN { printf "%.0f", m * 1048576 }')
  UP_SUM_M=""
}
up_w() {   # GROUP BYTES: write memory.low only when it differs; 0 when it's set
  up_c=""; read -r up_c 2>/dev/null < $1/memory.low || [ -n "$up_c" ] || return 1   # no file: no controller there
  [ "$up_c" = "$2" ] && return 0
  { echo $2 > $1/memory.low; } 2>/dev/null || return 1
  case " $UP_DONE " in *" $1 "*) ;; *) echo $1 >> $UP_SET; UP_DONE="${UP_DONE:-} $1" ;; esac
}
up_tick() {   # put every memory.low back; apps/ gets the sum of the ones set
  up_sum=0
  for up_e in $UP_T; do
    up_u=${up_e%%:*}; up_r=${up_e#*:}; up_m=${up_r%%:*}; up_r=${up_r#*:}; up_b=${up_r%%:*}
    [ -d $UP_CG/apps/uid_$up_u ] && up_w $UP_CG/apps/uid_$up_u $up_b && up_sum=$((up_sum + up_m))
  done
  [ "$up_sum" = "$UP_SUM_M" ] || { UP_SUM_M=$up_sum; UP_SUM_B=$(awk -v m=$up_sum 'BEGIN { printf "%.0f", m * 1048576 }'); }
  up_w $UP_CG/apps $UP_SUM_B
  up_w $UP_CG/system/uid_1000 $UP_SYS_B; up_w $UP_CG/system $UP_SYS_B
  return 0
}
up_start() {   # (re)start the helper: an edited uiprotect.conf counts at once
  daemon_kill uiwatch
  (exec setsid sh $D/tweaks.sh uiwatch </dev/null >/dev/null 2>&1) &
  n=10; until running uiwatch; do n=$((n-1)); [ $n = 0 ] && return 1; sleep 0.3; done
}
uiprotect_apply() {
  [ "${S23T_BOOT:-0}" = 1 ] || rm -f $UP_NOEARLY   # applied by hand: the next boot may turn it on early again
  if up_ctl_on; then
    if [ -s $UP_EARLY ]; then up_how="on since before Android started ($(cat $UP_EARLY))"; else up_how="already on"; fi
  else
    up_can || { log "uiprotect: skipped: can't turn on the memory controller: $UP_WHY"; return 1; }
    owe "uiprotect: memory controller"   # system_server and the apps restart charged to their own groups
    up_enable || { log "uiprotect: the kernel refused the memory controller for the app and system groups"; return 1; }
    up_how="turned on now (the framework restart charges system_server and the apps to their own groups)"
  fi
  [ -s $UP_NOEARLY ] && log "uiprotect: not turned on before Android started at this boot: $(cat $UP_NOEARLY); apply from the module page to allow that again"
  up_start || { log "uiprotect: the helper that keeps memory.low set didn't start"; return 1; }
  up_targets; UP_DONE=""; up_tick   # now, for the line below; the helper keeps them
  up_say=$(for up_e in $UP_T; do echo "$up_e"; done | awk -F: '{ printf "%s%s %s MB", (NR > 1 ? ", " : ""), ($4 == "SystemUI" ? "SystemUI" : $4 " (" $5 ")"), $2 }')
  [ "$UP_NOHOME" = 1 ] && up_say="${up_say:+$up_say; }the launcher once the phone is unlocked (the helper adds it)"
  log "uiprotect: on; memory controller $up_how; memory.low on ${up_say:-no UI app found yet}, system ${UP_SYS_M} MB"
}
up_off() {   # stop the helper and put every memory.low it set back to 0; 0 if there was something to undo
  up_r=1
  running uiwatch && { daemon_kill uiwatch; up_r=0; }
  [ -f $UP_SET ] || return $up_r
  for up_g in $(sort -u $UP_SET); do
    [ -f $up_g/memory.low ] && { echo 0 > $up_g/memory.low; } 2>/dev/null
  done
  rm -f $UP_SET; return 0
}
up_status() {   # one line a group: use / memory.low / swap, in MB
  echo "uiprotect: $(up_on && echo on || echo off) (memory controller $(up_ctl_on && echo on || echo off)$([ -s $UP_EARLY ] && echo ", on before Android started: $(cat $UP_EARLY)")$([ -s $UP_NOEARLY ] && echo "; early enable off: $(cat $UP_NOEARLY)"))"
  up_ctl_on || return 0
  up_targets
  up_g1() { printf '  %-28s %s\n' "$2" "$(cat $1/memory.current $1/memory.low $1/memory.swap.current 2>/dev/null | awk '{ a[NR] = int($1 / 1048576) } END { if (NR < 2) print "no group"; else printf "use %s MB, low %s MB, swap %s MB\n", a[1], a[2], (NR > 2 ? a[3] : "?") }')"; }
  for up_e in $UP_T; do
    up_u=${up_e%%:*}; up_n=$(echo "$up_e" | cut -d: -f4)
    up_g1 $UP_CG/apps/uid_$up_u "$up_n (uid $up_u)"
  done
  up_g1 $UP_CG/apps "apps (all)"; up_g1 $UP_CG/system/uid_1000 "system_server (uid 1000)"; up_g1 $UP_CG/system "system (all)"
}

# ---------- aa60: Android Auto at 60 fps while the phone shows Always On Display ----------
# On Always On Display, SystemUI's AOD plugin takes Samsung's refresh-rate token "RefreshRateMaxLimitToken:
# PluginAODManager" at 30 Hz. In services.jar (com.android.server.display.mode.RefreshRateController) that is a
# global vote at PRIORITY_REFRESH_RATE_MAX_LIMIT (1), and SurfaceFlinger then composes every display at 30 Hz,
# Android Auto's virtual display too: the car screen runs at 30 fps while the phone's own screen is on AOD
# (`dumpsys SurfaceFlinger --timestats -dump`: displayRefreshRate = 30). A RefreshRateMinLimitToken is
# Vote.forPolicyRate(hz, inf) at PRIORITY_REFRESH_RATE_MIN_LIMIT (2), which outranks it.
# IDisplayManager.acquireRefreshRateMinLimitToken(IBinder, int hz, String tag) gives one only to a caller that
# checkSignatures(1000, uid) accepts (DisplayManagerService$BinderService.isAllowedRefreshRateToken), so the helper,
# files/aahelper.dex (src/aahelper), runs as uid 1000. It polls IUiModeManager.getActiveProjectionTypes() every 2 s and holds
# one token at 60 Hz, tag s23tweaks_aa60, only while PROJECTION_TYPE_AUTOMOTIVE is set. Measured on an S918W
# (S918WVLU8GZIF, wired, 800x480 at 60 fps) with a test build holding the same token on AOD: SurfaceFlinger at 60
# instead of 30, Google Maps' layer on the car screen at 53.1 fps instead of 28.0 while panning.
#  - The "aawatch" daemon starts the helper only while Android Auto's car process
#    (com.google.android.projection.gearhead:car) runs: pidof every 3 s while it isn't there, a look at /proc/<pid>
#    every 2 s while it is. When that process ends the helper stays 30 s more, so a car process that restarts
#    mid-drive (a new pid) finds it still running: the helper sees the new projection within its 2 s poll and takes
#    the token again. A helper that dies is started again (KernelSU's su failing at once: as root instead).
#  - On by default: the module's installer adds aa60 to the saved picks (unless an apply took it off, aa60.optout),
#    and "boot" starts the watcher at every boot, whether or not the saved picks re-apply then (aa_boot).
#  - uid 1000 through KernelSU's "su 1000 -c" (tested). Not by setuid inside the helper: app_process opens the
#    binder driver before main(), and binder takes the caller's uid from the credentials the driver was opened with,
#    so system_server would still see uid 0. If the helper started through su ends on its own, aawatch starts it
#    as root once instead, and the helper switches to uid 1000 and runs itself again in a new process (untested).
#  - The helper's stdin is a FIFO that aawatch keeps open: closing it is the cue to release the token and end.
#    If aawatch or the helper is killed, system_server drops the vote by itself: the token is linked to the death of
#    the binder the helper passed (RefreshRateToken is an IBinder.DeathRecipient).
# The cost: while Android Auto is connected, the phone's own screen can't go below 60 Hz either, so the AOD panel
# runs at 60 Hz instead of 30 Hz (a little more battery). No framework restart; nothing on a partition. Lines in
# $V/aa60.log (the helper's too).
AA_PKG=com.google.android.projection.gearhead; AA_CAR=$AA_PKG:car
AA_NAME=s23tweaks_aa60; AA_CLASS=s23tweaks.Aa60; AA_HZ=60   # the helper's process name (and token tag), class, rate
AA_DEX=/dev/s23tweaks_aahelper.dex   # uid 1000 can't read /data/adb: the helper runs from a copy in /dev
AA_FIFO=/dev/s23tweaks_aa60.in   # the helper's stdin; aawatch holds the other end open
AA_LOG=$V/aa60.log
AA_API=/dev/s23tweaks_aa60.api   # aa_known's answer for this boot (services.jar is 28 MB to read)
AA_OPTOUT=$V/aa60.optout   # an apply took aa60 off: the installer doesn't add it to the saved picks again
aa_on() { running aawatch; }
# aa_known: Samsung's refresh-rate token API is there. The tag prefix RefreshRateController gives min-limit tokens is
# a string in services.jar's dex (stored uncompressed; the vdex has it too when it isn't)
aa_has_api() { grep -qF 'RefreshRateMinLimitToken:' /system/framework/services.jar /system/framework/oat/arm64/services.vdex 2>/dev/null; }
aa_known() {
  [ -s $AA_API ] || { if aa_has_api; then echo 1; else echo 0; fi; } > $AA_API 2>/dev/null
  case "$(cat $AA_API 2>/dev/null)" in 1) return 0 ;; 0) return 1 ;; esac
  aa_has_api   # couldn't keep the answer
}
aa_up() {   # the helper aawatch started is still running (a finished one can be a zombie until it's waited for)
  [ -n "${AA_PID:-}" ] || return 1
  aa_s=""; read -r aa_x aa_c aa_s aa_r 2>/dev/null < /proc/$AA_PID/stat
  [ -n "$aa_s" ] && [ "$aa_s" != Z ]
}
aa_go() {   # start the helper (AA_VIA: su = "su 1000", root = as root, it switches to uid 1000 itself)
  cp -f $D/files/aahelper.dex $AA_DEX && chmod 644 $AA_DEX || { log "aa60: couldn't copy the helper to $AA_DEX"; return 1; }
  rm -f $AA_FIFO; mkfifo -m 600 $AA_FIFO || { log "aa60: couldn't make $AA_FIFO"; return 1; }
  exec 3<>$AA_FIFO   # read-write: doesn't wait for a reader; the helper's end is opened below
  aa_cmd="export CLASSPATH=$AA_DEX; exec /system/bin/app_process /system/bin --nice-name=$AA_NAME $AA_CLASS $AA_HZ"
  if [ "$AA_VIA" = su ]; then su 1000 -c "$aa_cmd" <$AA_FIFO >>$AA_LOG 2>&1 3>&- &
  else sh -c "$aa_cmd" <$AA_FIFO >>$AA_LOG 2>&1 3>&- &
  fi
  AA_PID=$!; AA_T0=$(cut -d. -f1 /proc/uptime)
  log "aa60: helper started (pid $AA_PID, $([ "$AA_VIA" = su ] && echo "uid 1000 through su" || echo "as root; it switches to uid 1000"))"
}
aa_stop() {   # close the helper's stdin: it releases the token and ends; after 5 s it's killed (the vote goes with it)
  exec 3>&-
  if [ -n "${AA_PID:-}" ]; then
    n=25; while aa_up && [ $n -gt 0 ]; do n=$((n-1)); sleep 0.2; done
    aa_up && { kill -9 $AA_PID 2>/dev/null; log "aa60: the helper didn't end by itself; killed"; }
    wait $AA_PID 2>/dev/null; AA_PID=""
  fi
  for aa_p in $(pidof $AA_NAME); do kill -9 $aa_p 2>/dev/null; done   # the uid 1000 copy of one started as root
  rm -f $AA_FIFO
}
# aa_ended: the helper ended by itself (aawatch). Codes 3 and 4 (refused, no API) wait for the next Android Auto
# session. One started through su that ends within 10 s is started as root next. Any other end is started again,
# up to 3 starts in a row that each lasted under a minute (tries, which a new session resets).
aa_ended() {
  wait $AA_PID 2>/dev/null; aa_rc=$?; AA_PID=""; exec 3>&-; rm -f $AA_FIFO
  aa_t=$(( $(cut -d. -f1 /proc/uptime) - ${AA_T0:-0} ))
  case $aa_rc in
    3|4) tries=9; log "aa60: the helper ended (code $aa_rc; the line above says why); not started again until Android Auto connects again" ;;
    *) [ $aa_t -ge 60 ] && tries=0
       if [ "$AA_VIA" = su ] && [ $aa_t -lt 10 ]; then
         AA_VIA=root; log "aa60: the helper started through su ended after $aa_t s (code $aa_rc); starting it as root instead"
       else log "aa60: the helper ended after $aa_t s (code $aa_rc)$([ $tries -lt 3 ] && echo "; starting it again" || echo "; not started again until Android Auto connects again")"; fi ;;
  esac
}
# aa_boot PICKS: at boot, the Android Auto watchers of the saved picks (aa60's aawatch, aaextras' aaxwatch), once
# Android is up, whether or not "Apply at every boot" is on and also on a boot its fail-safe skips. They write
# nothing to storage or the framework, so no boot loop can come from them; the apply at boot finds them running.
aa_boot() {
  mkdir /dev/s23tweaks_aaboot.lock 2>/dev/null || return 0   # KernelSU can call the boot script twice
  n=600; until [ "$(getprop sys.boot_completed)" = 1 ]; do n=$((n-1)); [ $n = 0 ] && return 0; sleep 1; done
  case " $1 " in *" aa60 "*)
    if pkg_has $AA_PKG && aa_known && ! aa_on; then
      (exec setsid sh $D/tweaks.sh aawatch </dev/null >/dev/null 2>&1) & dver_set aawatch
      L=$AA_LOG; log "aa60: watcher started at boot"
    fi ;;
  esac
  case " $1 " in *" aaextras "*)
    if pkg_has $AA_PKG && ! ae_on; then
      (exec setsid sh $D/tweaks.sh aaxwatch </dev/null >/dev/null 2>&1) & dver_set aaxwatch
      L=$AE_LOG; log "aaextras: watcher started at boot"
    fi ;;
  esac
  return 0
}
aa60_apply() {
  daemon_fresh aawatch
  aa_on || { (exec setsid sh $D/tweaks.sh aawatch </dev/null >/dev/null 2>&1) & dver_set aawatch; }
  n=10; until aa_on; do n=$((n-1)); [ $n = 0 ] && { log "aa60: the helper that watches for Android Auto didn't start"; return 1; }; sleep 0.5; done
  if pidof $AA_CAR >/dev/null; then log "aa60: on; Android Auto is connected: the car screen gets 60 fps on AOD within a few seconds"
  else log "aa60: on; while Android Auto is connected, the screen keeps a 60 Hz minimum, so the car screen runs at 60 fps with the phone on AOD"; fi
}
aa_off() {   # stop the watcher; its helper releases the token as its pipe closes. 0 if it was running
  aa_on || return 1
  daemon_kill aawatch
  n=15; while pidof $AA_NAME >/dev/null && [ $n -gt 0 ]; do n=$((n-1)); sleep 0.2; done
  for aa_p in $(pidof $AA_NAME); do kill -9 $aa_p 2>/dev/null; done
  rm -f $AA_FIFO
  return 0
}
aa_status() {
  echo "aa60:     $(aa_on && echo on || echo off) (Android Auto $(pidof $AA_CAR >/dev/null && echo connected || echo "not connected"), helper $(pidof $AA_NAME >/dev/null && echo running || echo "not running"))"
  [ -s $AA_LOG ] && tail -n 3 $AA_LOG | sed 's/^/  /' | cut -c1-200
  return 0
}

# ---------- aaextras: YouTube stays on Android Auto's launcher; Android Auto's diagnostic logs ----------
# The separate "Android Auto extras" module (aa_extras v1) as a tweak. Its installer marks that module for removal
# (customize.sh, install.sh); until the reboot that removes it, the watcher here waits for it to go, so the two never
# both run.
#  - YouTube turns its Android Auto entry (the activity alias com.google.android.apps.youtube.app.watchwhile.
#    CarLauncherActivity) off at every start of its process unless two of its server flags (45831779, 45870798) are
#    on; Android Auto then doesn't list YouTube, and crashes when it launches the alias while it's off. The helper
#    s23tweaks.AaYouTube (files/aahelper.dex, src/aahelper) turns it on again through IPackageManager.
#    setComponentEnabledSetting with DONT_KILL_APP (pm enable would kill YouTube): once when the watcher starts, then
#    checks at 0.3 to 31 s after each YouTube process start (am_proc_start in the events log). It finds the method by
#    name, so no transaction number is assumed (aa_extras called transaction 91 by number and ran only on
#    S918WVLU8GZIF). It runs as root and writes only when the alias isn't enabled.
#  - Three logcat captures for tracing Android Auto problems afterwards, in $AE_LOGS (the old module's
#    /data/adb/aa_extras_logs is moved there): voice.log (the assistant and voice button), keys.log (the car's key
#    events), video.log (the video configs the car offers and the one Android Auto picks; their tags are set to
#    VERBOSE while it runs). Each file is kept to about 1 MB, with 3 older ones (.1 to .3): 16 MB at most. They can
#    hold what was said to the assistant; the bug report doesn't take them.
# No restart; nothing on a partition. Lines in $V/aaextras.log.
AE_YT=com.google.android.youtube; AE_NAME=s23tweaks_aayt
AE_OLD=/data/adb/modules/aa_extras; AE_OLD_LOGS=/data/adb/aa_extras_logs
AE_LOGS=$V/aa-logs; AE_LOG=$V/aaextras.log
AE_TAGS="CAR.VIDEO CAR.WM.FrameRateLimit CAR.FR.InteractiveMode"
ae_on() { running aaxwatch; }
ae_old_running() { ps -A -o ARGS 2>/dev/null | grep -q '[a]a_extras/service\.sh'; }
ae_yt() {   # ae_yt once|burst: the helper, as root
  CLASSPATH=$D/files/aahelper.dex /system/bin/app_process /system/bin --nice-name=$AE_NAME s23tweaks.AaYouTube $1 >> $AE_LOG 2>&1
}
# ae_cap FILE FILTER...: logcat from now on into $AE_LOGS/FILE, turned over at 1 MB (counted here, not a stat per line)
ae_cap() {
  ac_f=$AE_LOGS/$1; shift
  while true; do
    ac_n=$(wc -c 2>/dev/null < $ac_f || echo 0)
    logcat -v threadtime -T 1 "$@" 2>/dev/null | while IFS= read -r ac_l; do
      printf '%s\n' "$ac_l" >> $ac_f; ac_n=$((ac_n + ${#ac_l} + 1))
      if [ $ac_n -gt 1048576 ]; then
        mv -f $ac_f.2 $ac_f.3 2>/dev/null; mv -f $ac_f.1 $ac_f.2 2>/dev/null; mv -f $ac_f $ac_f.1; ac_n=0
      fi
    done
    sleep 5
  done
}
aaextras_apply() {
  daemon_fresh aaxwatch
  [ -d $AE_OLD ] && [ ! -e $AE_OLD/remove ] && touch $AE_OLD/remove && log "aaextras: the old aa_extras module is marked for removal (it goes at the next reboot)"
  ae_on || { (exec setsid sh $D/tweaks.sh aaxwatch </dev/null >/dev/null 2>&1) & dver_set aaxwatch; }
  n=10; until ae_on; do n=$((n-1)); [ $n = 0 ] && { log "aaextras: the watcher didn't start"; return 1; }; sleep 0.5; done
  if ae_old_running; then log "aaextras: on; the old aa_extras module runs until the next reboot, then this takes over"
  else log "aaextras: on; YouTube's Android Auto entry is kept on; Android Auto's voice, key and video logs go to $AE_LOGS"; fi
}
ae_off() {   # stop the watcher, its captures and any check still running; 0 if it was running
  ae_on || return 1
  daemon_kill aaxwatch
  for ae_p in $(pidof $AE_NAME); do kill $ae_p 2>/dev/null; done
  for ae_t in $AE_TAGS; do setprop log.tag.$ae_t "" 2>/dev/null; done
  return 0
}
ae_status() {
  echo "aaextras: $(if ae_on; then echo on; elif ae_old_running; then echo "the old aa_extras module runs"; else echo off; fi) (logs: $(du -sk $AE_LOGS 2>/dev/null | awk '{print $1 " KB"}' | grep . || echo none) in $AE_LOGS)"
  [ -s $AE_LOG ] && tail -n 2 $AE_LOG | sed 's/^/  /' | cut -c1-200
  return 0
}

# ---------- aanewui: Android Auto's new look (Google's server-side flags, set on the phone) ----------
# Android Auto (config package com.google.android.projection.gearhead) gets its flags from Play services' phenotype
# store. Ten overrides there turn on the redesign Google is rolling out from its servers: the expressive look
# (ApolloFeature__expressive_enabled) and settings, and the "Cielo"/"Earth" launcher and dashboard with the
# system theme (AN_BOOLS, AN_STRS). An eleventh, CradleFeature__pdk_bypass_enabled, lets video apps such as
# YouTube (aaextras keeps its car entry on) onto head units with an Android Auto protocol below 6, which allow
# them only with that flag; it affects nothing else (gearhead 18.3: read in one place, besides a flag dump). Seen
# on an S918W with a Hyundai reporting protocol 1.0: "areVideoAppsSupported: false, devHU: false, pdkBypass: true",
# then "Package is allowed native app category 2 [com.google.android.youtube]", and YouTube played on the car. They go in two places, as wearretry's flag does:
#  - Play services' database: phenotype.db flag_overrides, account 0, source 0, linked from every experiment state
#    of the config (so Play services' next sync keeps them). Its config_package_id is looked up, not assumed.
#  - the snapshot Android Auto actually reads, in the newer store (app_phenotype_shared/<hash>/<hash>.pb, the one
#    whose header names the config). An override only in the database didn't take effect (S918W). That file is an
#    8-byte header, then a length-prefixed message: the header string, then the overrides as plain field-5 entries
#    {1: name, 2: {2: boolean or 4: string, 10: name}}; after it the flags themselves (compressed), left as they
#    are. Our entries are cut out and (on) written again, and the length before the message is set to match.
# Settled when the database rows, their links and each snapshot's entries already are what "on" writes: nothing is
# written or stopped then (the phone this was made on had them set by hand). Otherwise Play services is stopped for
# the write, and Android Auto too unless its car process runs (then it takes effect at Android Auto's next start).
# Android Auto's car process reads its flags once, when it starts: it is stopped only after both writes (a restart
# that raced the write kept the old values). Other overrides of the config (anyone's own experiments, such as
# AppValidation__should_bypass_validation) aren't touched. Off (un-picked) removes only these eleven,
# and only after an apply set them (AN_MARK). Needs the airdrop download's sqlite3.
AN_CFG=com.google.android.projection.gearhead
AN_BOOLS="ApolloFeature__expressive_enabled Settings__expressive_settings_redesign_enabled CieloFeature__cielo_focus_enabled
  CieloFeature__use_draggable_dashboard CieloFeature__earth_enabled CieloFeature__earth_focus_enabled
  CieloFeature__earth_dashboard_widget_combo_enabled CieloFeature__earth_mini_dashboard_card_enabled
  CradleFeature__pdk_bypass_enabled"
AN_STRS="CieloFeature__cielo_status=system_theme CieloFeature__earth_status=CAR.SYS"
AN_MARK=$V/gms-aanewui.ok; AN_SNAPS=$V/aanewui.snaps   # the snapshots the last apply found (is_on reads them)
an_names() { for x in $AN_BOOLS; do echo $x; done; for x in $AN_STRS; do echo ${x%%=*}; done; }
# an_entry NAME [VALUE]: one override as a snapshot entry; no VALUE: boolean true
an_entry() {
  { if [ $# -ge 2 ]; then pb_oct 34; pb_varint ${#2}; printf '%s' "$2"; else pb_oct 16; pb_oct 1; fi
    pb_oct 82; pb_varint ${#1}; printf '%s' "$1"; } > $W/an.v
  { pb_oct 10; pb_varint ${#1}; printf '%s' "$1"; pb_oct 18; pb_varint $(wc -c < $W/an.v); cat $W/an.v; } > $W/an.i
  pb_oct 42; pb_varint $(wc -c < $W/an.i); cat $W/an.i
}
# an_want: $W/an.bin, every override's entry; $W/an.want, "name hex" for each, sorted (what an_fix compares with)
an_want() {
  : > $W/an.bin; : > $W/an.w
  for x in $AN_BOOLS $AN_STRS; do
    case $x in *=*) an_entry ${x%%=*} "${x#*=}" > $W/an.e ;; *) an_entry $x > $W/an.e ;; esac
    cat $W/an.e >> $W/an.bin; echo "${x%%=*} $(od -An -v -tx1 $W/an.e | tr -d ' \n')" >> $W/an.w
  done
  sort $W/an.w > $W/an.want
}
# an_snaps: the newer store's snapshots of Android Auto's config (exact match of the header's first token)
an_snaps() {
  pb_grep " $AN_CFG " | while read -r f; do
    [ "$(head -c 100 "$f" | grep -aoE ' [A-Za-z0-9_.#]+ -?[0-9]+' | head -1 | cut -d' ' -f2)" = $AN_CFG ] && echo "$f"
  done
}
# an_walk FILE: "A start end" (the message after the header), then "C start end name hex" for each of our entries in
# it; "X" when the file isn't laid out as expected
an_walk() {
  od -An -v -tx1 "$1" | awk -v names="$(an_names | tr '\n' ' ')" "$PB_AWK"'
    END { if (n < 12 || b[0] != 1) { print "X"; exit }
      for (k = 1; k < 8; k++) if (b[k] != 0) { print "X"; exit }
      i = 8; len = varint(); a0 = i; a1 = i + len
      if (a1 > n || byte(a0) != 10) { print "X"; exit }
      split(names, NM, " "); for (k in NM) want[NM[k]] = 1
      print "A", a0, a1
      while (i < a1) {
        st = i; key = varint(); wt = key % 8; fn = int(key / 8)
        if (wt == 0) varint()
        else if (wt == 1) i += 8
        else if (wt == 5) i += 4
        else if (wt == 2) { l = varint(); p = i; i += l
          if (fn == 5 && byte(p) == 10) { e = i; i = p + 1; nl = varint(); nm = ""
            for (k = i; k < i + nl && k < n; k++) nm = nm sprintf("%c", b[k])
            i = e
            if (nm in want) { h = ""; for (k = st; k < e; k++) h = h sprintf("%02x", b[k]); print "C", st, e, nm, h } } }
        else { print "X"; exit }
      }
      if (i != a1) print "X" }'
}
# an_fix FILE on|off: FILE with our entries as the tweak wants them, in $W/an.pb. 0: written there (FILE differs),
# 1: FILE already is so, 2: FILE isn't laid out as expected (left alone)
an_fix() {
  af_r=$(an_walk "$1"); case "$af_r" in *X*|'') return 2 ;; esac
  af_cuts=""; af_cut=0
  : > $W/an.have
  while read -r af_k af_s af_e af_n af_h; do
    case $af_k in
      A) af_a0=$af_s; af_a1=$af_e ;;
      C) af_cuts="$af_cuts $af_s:$af_e"; af_cut=$((af_cut + af_e - af_s)); echo "$af_n $af_h" >> $W/an.have ;;
    esac
  done <<AF_EOF
$af_r
AF_EOF
  if [ $2 = on ]; then sort $W/an.have | cmp -s - $W/an.want && return 1
  else [ -z "$af_cuts" ] && return 1; fi
  af_len=$((af_a1 - af_a0 - af_cut)); [ $2 = on ] && af_len=$((af_len + $(wc -c < $W/an.bin)))
  { head -c 8 "$1"; pb_varint $af_len
    af_p=$af_a0
    for af_c in $af_cuts; do
      af_s=${af_c%:*}; [ $af_s -gt $af_p ] && tail -c +$((af_p + 1)) "$1" | head -c $((af_s - af_p))
      af_p=${af_c#*:}
    done
    [ $af_a1 -gt $af_p ] && tail -c +$((af_p + 1)) "$1" | head -c $((af_a1 - af_p))
    [ $2 = on ] && cat $W/an.bin
    tail -c +$((af_a1 + 1)) "$1"; } > $W/an.pb
  cmp -s $W/an.pb "$1" && return 1
  return 0
}
# an_sql on|off ID: the statements that make the database what the tweak wants, in $sql (after an integrity check)
an_sql() {
  an_in=""; for x in $(an_names); do an_in="${an_in:+$an_in, }'$x'"; done
  sql="PRAGMA integrity_check;
    DELETE FROM experiment_states_to_overrides WHERE override_id IN (SELECT override_id FROM flag_overrides WHERE config_package_id=$2 AND account_id=0 AND name IN ($an_in));
    DELETE FROM flag_overrides WHERE config_package_id=$2 AND account_id=0 AND name IN ($an_in);"
  [ $1 = on ] || return 0
  for x in $AN_BOOLS; do
    sql="$sql INSERT INTO flag_overrides (config_package_id, account_id, name, value, type, source) VALUES ($2, 0, '$x', 1, 2, 0);"
  done
  for x in $AN_STRS; do
    sql="$sql INSERT INTO flag_overrides (config_package_id, account_id, name, value, type, source) VALUES ($2, 0, '${x%%=*}', '${x#*=}', 4, 0);"
  done
  sql="$sql INSERT OR IGNORE INTO experiment_states_to_overrides (experiment_state_id, override_id)
    SELECT s.experiment_state_id, o.override_id FROM experiment_states s, flag_overrides o
    WHERE s.config_package_id=$2 AND o.config_package_id=$2 AND o.account_id=0 AND o.name IN ($an_in);"
}
# an_db_ok on|off ID: the database copy in $W already is what an_sql would make (the links tried on the copy)
an_db_ok() {
  an_sql on $2   # for $an_in
  an_good="sum(type = 2 AND value = 1 AND name IN ($(for x in $AN_BOOLS; do printf "'%s'," $x; done | sed 's/,$//')))"
  for x in $AN_STRS; do an_good="$an_good + sum(type = 4 AND name = '${x%%=*}' AND value = '${x#*=}')"; done
  ao=$($SQ $W/p.db "PRAGMA integrity_check;
    INSERT OR IGNORE INTO experiment_states_to_overrides (experiment_state_id, override_id)
      SELECT s.experiment_state_id, o.override_id FROM experiment_states s, flag_overrides o
      WHERE s.config_package_id=$2 AND o.config_package_id=$2 AND o.account_id=0 AND o.name IN ($an_in);
    SELECT 'changed', total_changes();
    SELECT 'rows', count(*), coalesce($an_good, 0) FROM flag_overrides WHERE config_package_id=$2 AND account_id=0 AND name IN ($an_in);" 2>/dev/null | tr '\n' ' ')
  an_n=$(an_names | grep -c .)
  if [ $1 = on ]; then [ "$ao" = "ok changed|0 rows|$an_n|$an_n " ]; else [ "$ao" = "ok changed|0 rows|0|0 " ]; fi
}
an_set() {   # an_set on|off. AN_DID: what was done, for the caller's line
  G=/data/data/com.google.android.gms; DB=$G/databases/phenotype.db; SQ=$AIR/sqlite3; W=$R/gmsn; AN_DID=""
  [ -x $SQ ] || { log "aanewui: needs the AirDrop download (its sqlite3); pick AirDrop and apply again"; return 1; }
  if [ ! -f $DB ]; then
    # locked at boot: what the last apply wrote is in Play services' storage and stays in effect (as wearretry's)
    if [ "${S23T_BOOT:-0}" = 1 ] && [ $1 = on ] && [ -f $AN_MARK ]; then
      log "aanewui: Play services storage is locked until first unlock; the overrides from the earlier run stay on"; return 0
    elif [ "${S23T_BOOT:-0}" = 1 ]; then log "aanewui: Play services storage is locked until first unlock; the overrides from the earlier run stay"
    else log "aanewui: Play services database not found; not changed"; fi
    return 1
  fi
  rm -rf $W; mkdir -p $W; an_want
  db_copy $DB $W   # a copy taken while Play services wrote still says whether it's settled (it was, or wasn't, a moment ago)
  id=$($SQ $W/p.db "select config_package_id from config_packages where name='$AN_CFG'" 2>/dev/null)
  [ -n "$id" ] || { log "aanewui: Play services has no Android Auto config yet (start Android Auto once, then apply again); not changed"; rm -rf $W; return 1; }
  an_db=""; an_db_ok $1 $id && an_db=ok
  rm -f $W/p.db $W/p.db-wal
  an_snaps > $W/snaps; cat $W/snaps > $AN_SNAPS
  an_todo=""; an_bad=""
  while read -r f; do an_fix "$f" $1; case $? in 0) an_todo="$an_todo $f" ;; 2) an_bad="$an_bad $f" ;; esac; done < $W/snaps
  [ -n "$an_bad" ] && log "aanewui: left alone, not laid out as expected:$an_bad"
  [ -s $W/snaps ] || [ $1 = off ] || log "aanewui: Play services has no snapshot of Android Auto's config yet; the overrides take effect once it writes one"
  if [ -n "$an_db" ] && [ -z "$an_todo" ]; then
    rm -rf $W; AN_DID=settled
    if [ $1 = on ]; then an_names | tr '\n' ' ' > $AN_MARK; else rm -f $AN_MARK; fi
    return 0
  fi
  am force-stop com.google.android.gms; GMS_RESTART=1
  if [ -z "$an_db" ]; then
    cp $DB $W/p.db; [ -f $DB-wal ] && cp $DB-wal $W/p.db-wal
    an_sql $1 $id
    ok=$($SQ $W/p.db "$sql PRAGMA wal_checkpoint(TRUNCATE);" | head -1)
    [ "$ok" = ok ] || { log "aanewui: Play services database check failed ($ok); not changed"; rm -rf $W; return 1; }
    am force-stop com.google.android.gms
    cat $W/p.db > $DB && rm -f $DB-wal $DB-shm; sync    # cat keeps the file's owner and SELinux label
  fi
  # each snapshot read again now Play services is stopped (it may have written one since), then written over in place
  for f in $an_todo; do an_fix "$f" $1 && cat $W/an.pb > "$f"; done
  sync; rm -rf $W
  if [ $1 = on ]; then an_names | tr '\n' ' ' > $AN_MARK; else rm -f $AN_MARK; fi
  if pidof $AA_CAR >/dev/null; then AN_DID="written; Android Auto is connected, so it isn't stopped: the change shows at its next start"
  else am force-stop $AA_PKG; AN_DID="written; Android Auto stopped so its next start reads them"; fi
  return 0
}
# an_on: an apply set the overrides (AN_MARK), and every snapshot it found that's still there has their names
an_on() {
  [ -f $AN_MARK ] || return 1
  [ -s $AN_SNAPS ] || return 0
  while read -r f; do
    [ -f "$f" ] || continue
    for x in $(an_names); do grep -qaF "$x" "$f" || return 1; done
  done < $AN_SNAPS
  return 0
}
an_step() {
  if has aanewui; then
    an_set on && log "aanewui: on; Android Auto's new look (expressive design, Cielo/Earth launcher and dashboard) and video apps on older head units ($AN_DID)"
  elif [ -f $AN_MARK ]; then
    an_set off && log "aanewui: not picked; the eleven overrides are removed and Android Auto follows Google's own setting again ($AN_DID)"
  fi
}

# Samsung's Mobile Hotspot offers 6 GHz only when SemWifiApServiceImpl.supportWifiAp6GBasedOnCountry() says
# so, and that wants the CSC country (ro.csc.countryiso_code) on a hard-coded list (isRegionFor6GCountry).
# Most S23 CSCs aren't on it, though the hardware and the stock hostapd run a 6 GHz hotspot fine.
# Setting the country to IN passes, but Samsung's servers then see a non-Indian model in India and refuse
# it: Samsung Wallet won't open (v1.3.3 and earlier did that). Instead this uses the method's own debug
# override, vendor.wifiap.6gbandcountry=1. system_server honours it only when SemWifiManager.MHSDBG is true,
# which is SemWifiApCust.DBG, read once from ro.product_ship=false. So: ro.product_ship false and the
# override (resetprop), restart the framework, wait for system_server to report 6g_Country:true (that
# call latches the flag), then put ro.product_ship back. The country is never changed. Until a reboot,
# Samsung's debug logging stays on in the processes that started during the restart (logcat only).
# With india the country is IN anyway, so nothing is needed.
H6_PROP=vendor.wifiap.6gbandcountry
h6_offered() { dumpsys sem_wifi 2>/dev/null | grep -q '6g_Country:true'; }
# A firmware that doesn't take the override cost every apply a framework restart and a minute's wait for
# nothing. H6_NO remembers it, for this firmware and module version; only the apply at boot goes by it, an
# apply from the module page tries again.
H6_NO=$V/hotspot6g.no
h6_key() { echo "$(getprop ro.build.PDA) $(mod_ver)"; }
# before the framework restart: returns 0 when the restart is needed for it
hotspot6g_pre() {
  RP=/data/adb/ksu/bin/resetprop; [ -x $RP ] || { log "hotspot6g: KernelSU resetprop not found; skipped"; return 1; }
  [ "$(getprop ro.csc.countryiso_code)" = IN ] && { log "hotspot6g: CSC country is IN, which already offers 6 GHz"; return 1; }
  if [ "${S23T_BOOT:-0}" = 1 ] && [ -f $H6_NO ] && [ "$(cat $H6_NO)" = "$(h6_key)" ]; then
    log "hotspot6g: skipped: this firmware didn't take Samsung's 6 GHz override last time; apply from the module page to try it again"; return 1
  fi
  $RP $H6_PROP 1
  h6_offered && { rm -f $H6_NO; log "hotspot6g: already on"; return 1; }
  owe "hotspot6g: 6 GHz override"
  H6_SHIP=$(getprop ro.product_ship); [ "$H6_SHIP" = false ] && H6_SHIP=""
  [ -n "$H6_SHIP" ] && $RP ro.product_ship false
  H6_WAIT=1
  log "hotspot6g: Samsung's 6 GHz hotspot override set; it loads with the framework restart (country stays $(getprop ro.csc.countryiso_code))"
}
# after the restart
hotspot6g_post() {
  [ "${H6_WAIT:-0}" = 1 ] || return 0
  RP=/data/adb/ksu/bin/resetprop; n=30; until h6_offered; do n=$((n-1)); [ $n = 0 ] && break; sleep 2; done
  [ -n "$H6_SHIP" ] && $RP ro.product_ship "$H6_SHIP"
  H6_SHIP=""   # put back: apply_exit has nothing left to do
  if h6_offered; then rm -f $H6_NO; log "hotspot6g: Mobile hotspot > Band now offers 6 GHz (needs WPA3); country unchanged, Samsung Wallet unaffected"
  else h6_key > $H6_NO; log "hotspot6g: this firmware didn't take Samsung's 6 GHz override; 6 GHz not offered"; fi
}

# ---------- applehotspot: Macs and iPhones see the hotspot as a Personal Hotspot ----------
# macOS (checked on 27.2.1) decides a Wi-Fi network is an iPhone's Personal Hotspot from one vendor element in its
# beacons and probe responses, Apple's iOS element: OUI 00:17:F2, type 6. IO80211.framework's
# Apple80211ParseAppleiOSIE puts it in the scan record as IOS_IE (records of id, version 1, length: 1 = feature flags,
# bit 0 "no Wake on Wireless"; 2 = Bluetooth MAC; 4 = NAN PH info; no battery or signal, those come over Bluetooth
# with Instant Hotspot). CoreWiFi's isPersonalHotspot is just "has IOS_IE"; -[CWFScanResult isMetered] is
# isPersonalHotspot (or CarPlay, or a chargeable Passpoint/captive network), and configd's KernelEventMonitor marks
# Wi-Fi expensive (SIOCSIFEXPENSIVE, then Low Data Mode where supported) when the current network isMetered. The
# element below is the one hostapd users add (one feature record, flags 01 00 00).
# Samsung's hostapd (vendor/bin/hw/hostapd, ISehHostapd) writes vendor_elements= into hostapd_<iface>.conf from the
# property vendor.wifiap.vendorie, over whatever the framework sent (SoftApConfiguration's vendor elements are
# dropped), and SemSoftApConfiguration.setSoftApConfiguration sets that property at every hotspot start: Samsung's
# own element (OUI 00:16:32) and Microsoft's network cost element, which Windows reads as metered. So the element can't
# be set once: a helper (the "hotspotie" daemon) waits on the property (resetprop -w, no polling) and adds the Apple
# element each time Samsung rewrites it, before hostapd reads it. RAM only: a reboot stops it until the apply at boot.
AH_PROP=vendor.wifiap.vendorie
AH_IE=DD0A0017F206010103010000
AH_HOSTAPD=/vendor/bin/hw/hostapd
ah_on() { running hotspotie; }
ah_live() { grep -qs "^vendor_elements=.*$AH_IE" /data/vendor/wifi/hostapd/hostapd_*.conf && pidof hostapd >/dev/null; }
ah_add() {   # add the element to Samsung's value; nothing to add to before Samsung has set it in this boot
  ah_v=$($RP $AH_PROP 2>/dev/null)
  case "$ah_v" in ""|*$AH_IE*) return 0 ;; esac
  $RP $AH_PROP "$ah_v$AH_IE"
}
applehotspot_apply() {
  RP=/data/adb/ksu/bin/resetprop
  daemon_fresh hotspotie
  ah_on || { (exec setsid sh $D/tweaks.sh hotspotie </dev/null >/dev/null 2>&1) & dver_set hotspotie; }
  n=10; until ah_on; do n=$((n-1)); [ $n = 0 ] && { log "applehotspot: the helper didn't start"; return 1; }; sleep 0.5; done
  if ah_live; then log "applehotspot: on; the hotspot sends Apple's Personal Hotspot element"
  elif pidof hostapd >/dev/null; then log "applehotspot: on; turn Mobile Hotspot off and on once: the running hotspot started without the element"
  else log "applehotspot: on; Macs and iPhones see the hotspot as a Personal Hotspot from its next start"; fi
}
ah_off() {   # stop the helper and take the element off the property; 0 if the helper was running
  ah_on || return 1
  daemon_kill hotspotie
  RP=/data/adb/ksu/bin/resetprop; ah_v=$($RP $AH_PROP 2>/dev/null)
  case "$ah_v" in *$AH_IE*) $RP $AH_PROP "$(printf '%s' "$ah_v" | sed "s/$AH_IE//g")" ;; esac
  return 0
}

# display: Always On Display auto brightness. The AOD app (BrightnessManager) builds its brightness curve
# from two framework tables, config_autoBrightnessLevels_doze (lux) and config_autoBrightnessDisplayValuesNits_doze
# (nits). The S23 ships both empty, so every light reading logs "getBrightnessValues not matched!" and the
# AOD gets 0 nits: the wallpaper on AOD shows bright, then drops to the minimum, whatever the room light.
# files/aodbright.apk (built from src/aodbright) is a static overlay with the S24 Ultra's two tables and
# nothing else. The AOD app reads them through Resources.getSystem(), which only has the overlays zygote
# found in the partitions' overlay folders when it started: so it goes on /product/overlay (an overlay
# layer, nothing written) and the framework restarts.
AODB=/product/overlay/s23tweaks-aodbright.apk
aodb_apply() {
  [ -f $AODB ] && { log "display: AOD brightness curve already in"; return 1; }
  [ -f $D/files/aodbright.apk ] || { log "display: files/aodbright.apk missing; AOD brightness curve skipped"; return 1; }
  owe "display: AOD brightness curve"
  T=/dev/s23tweaks_aodb; mkdir -p $T; mounted $T tmpfs || mount -t tmpfs -o mode=755 s23tweaks_aodb $T
  cp $D/files/aodbright.apk $T/${AODB##*/} && chmod 644 $T/${AODB##*/} && chcon -R u:object_r:system_file:s0 $T || fail "aodbright copy"
  mount -t overlay s23tweaks_product_overlay -o ro,lowerdir=$T:/product/overlay /product/overlay || fail "overlay on /product/overlay"
  log "display: AOD brightness curve added (/product/overlay)"
}
# Samsung's package manager skips it ("Package is not in allowed list"), so cmd overlay never lists it; zygote
# still loads it into every process's system resources, which is all the AOD app reads. On = system_server has it.
aodb_on() { grep -q s23tweaks-aodbright /proc/$(pidof system_server)/maps 2>/dev/null; }

# HideKSU: hide the KernelSU manager (me.weishu.kernelsu) from third-party apps, so their root/tamper
# checks (CRED, banking apps) can't enumerate it and stop crashing. The patched services.jar carries a
# helper (s23tweaks/H) called at the top of AppsFilterBase.shouldFilterApplicationInternal: it filters
# the manager out for any caller with appId >= 10000 except df.root (DFRoot loads root at boot) and the
# launcher (so its icon still shows). Nothing is injected into the apps themselves, so an app's own
# /proc/self/maps scan stays clean. Takes effect on a framework restart (system_server reloads the jar).
KSUJAR=/system/framework/services.jar
# The patched jar replaces the whole file, so it only goes on a phone whose stock services.jar is the exact
# one it was made from, whatever the firmware name. One row per stock jar: md5 stock, md5 patched, where
# it came from. tools/hideksupatch.sh makes the payload for another jar and prints its row; each payload
# is a PAYLOADS line "hideksu:<stock md5>".
HIDEKSU_JARS="30d17f5d60b0d42585b97a94412f6e12 fb5a27141c0ed605264460c5aba0cd53 SM-S918W S918WVLU8GZIF (XAC)
7dc62286f9f0675f84459943cdc397b6 8f6160871ad23edf01b823d939a61884 SM-S918B (INS)
c438dd27a76486855d01e74379e13b5d 163e0c3bcae291cd4ad08df1e5ec2fb5 SM-S918U1
80e4e864af2fb04dc0290a00d639821d 72c99ea2a9a640c9f8a31a710fd7a40a SM-S918B S918BXXSAGZK4
5555d2bd3636300e066c91298d9b391d c88be23ed6cc382db0fb6e29727ae11b SM-S9180 S9180ZHS8GZK4
c1384c86ca46dd1e9d946b56f23e74b4 f8133741eddde37f1421ae5b65b31513 SM-S918N S918NKSS8GZK3
e8abde9aafab90d6bed1a81006922289 811b97e4b5deb371224c29a0d1a521ad SC-52D SC52DOMS1FZK7
75c8485bd538c7a38887a89d5ba73d9d effdf7126b80fe9a563268972e759823 SM-S918U1 S918U1UES8GZK4
85308b827e10fa588d273db14f40a0d4 2507a9b64bb19d835336198b6a42d35d SM-S918W S918WVLS8GZK4
76a2aac498d87278539f9b4eeb90bba0 20ca79369d3faddedab94f27f3d13ab3 SM-S918U S918USQS8GZK4"
# services.jar is bound from our tmpfs (hideksu_apply's, or a test build put there by hand)
hks_ours() { grep -F " $KSUJAR " /proc/self/mountinfo 2>/dev/null | grep -q " - tmpfs s23tweaks_svc "; }
# the row for the services.jar in place now (stock, or our patched copy bound over it)
hks_row() { m=$(md5 $KSUJAR); echo "$HIDEKSU_JARS" | awk -v m="$m" '$1 == m || $2 == m'; }
# Compiled code for the patched jar. The stock services.odex is made for the stock jar, so with ours bound
# system_server ran the whole jar without it: about 28 MB of dex copied into its memory, run by the interpreter
# and the JIT (more CPU and stutters, worst after a restart). This makes the odex and vdex the firmware's own
# build would: compiler filter speed-profile, Samsung's profile for services.jar (its methods carried over by
# name: the profile is keyed to the stock dex), and the class loader context in the stock odex. ART still checks
# them against the jar and the boot classpath at load and falls back to the jar alone if they don't match.
# Runs on the little cores at the lowest priority; a few seconds when idle. $KSUJAR must be the stock jar here.
# The odex and vdex are kept on storage ($HKS_OAT_KEEP) and reused while nothing they're made from has changed: the
# firmware, the patched jar, the stock jar, its profile and odex (class loader context), the boot class path, the ART
# module and the boot image odrefresh made for it, and HKS_OAT_V. They used to be made again at every boot, which
# took 47 s of the boot apply's 3 minutes on the S918W (load ~40 then; 4 s idle). ART checks them against the jar
# and the boot image at load whichever apply made them, and hks_oat_check drops a kept copy the framework didn't
# load, so the next apply makes it again. Bump HKS_OAT_V when the profman or dex2oat command below changes.
KSUOAT=/system/framework/oat/arm64
HKS_OAT_KEEP=$V/oat; HKS_OAT_V=1
hks_oat_key() {   # what the kept copy was made from; needs ho_clc, ho_bcp (the jar is the download hideksu_apply copied)
  echo "v$HKS_OAT_V $(getprop ro.build.fingerprint)"
  echo "jar $(md5 $PL/hideksu/services.jar) stock $(md5 $KSUJAR) prof $(md5 $KSUJAR.prof) odex $(md5 $KSUOAT/services.odex)"
  echo "clc $ho_clc"; echo "bcp $ho_bcp"
  # the active ART module (its modulePath is a dm device numbered anew at each boot, so only these two)
  echo "art $(grep -o '<apex-info [^>]*>' /apex/apex-info-list.xml 2>/dev/null | grep 'moduleName="com.android.art"' | grep 'isActive="true"' |
    grep -oE 'versionCode="[0-9]*"|lastUpdateMillis="[0-9]*"' | tr '\n' ' ')"
  stat -c 'boot %n %s %Y' /data/misc/apexdata/com.android.art/dalvik-cache/arm64/boot* 2>/dev/null
}
hks_oat() {
  A=/apex/com.android.art/bin
  [ -x $A/dex2oat64 ] && [ -x $A/profman ] && [ -f $KSUOAT/services.odex ] && [ -f $KSUJAR.prof ] ||
    { log "hideksu: warning: no ART compiler or stock odex here; the framework runs the patched jar without compiled code"; return 1; }
  ho_clc=$(grep -a -o -m 1 'PCL\[[^]]*\]' $KSUOAT/services.odex | head -n 1 | sed 's/\*[0-9]*//g')
  ho_bcp=${BOOTCLASSPATH:-$(tr '\0' '\n' < /proc/$(pidof zygote64 | cut -d' ' -f1)/environ 2>/dev/null | sed -n 's/^BOOTCLASSPATH=//p')}
  [ -n "$ho_clc" ] && [ -n "$ho_bcp" ] || { log "hideksu: warning: couldn't read the stock odex's class path; the framework runs the patched jar without compiled code"; return 1; }
  ho_key=$(hks_oat_key)
  if [ -s $HKS_OAT_KEEP/services.odex ] && [ -s $HKS_OAT_KEEP/services.vdex ] && [ "$(cat $HKS_OAT_KEEP/key 2>/dev/null)" = "$ho_key" ] &&
     cp $HKS_OAT_KEEP/services.odex $HKS_OAT_KEEP/services.vdex $T/ &&
     chmod 644 $T/services.odex $T/services.vdex && chcon u:object_r:system_file:s0 $T/services.odex $T/services.vdex; then
    log "hideksu: compiled code for the patched jar reused (made at an earlier apply from the same jar, firmware and ART)"
    return 0
  fi
  rm -f $T/services.odex $T/services.vdex
  log "hideksu: compiling the patched jar for the framework (once per firmware, ART or patch update; up to a minute while the phone is busy)"
  $A/profman --profile-file=$KSUJAR.prof --apk=$KSUJAR --dex-location=$KSUJAR --dump-classes-and-methods > $T/prof.txt 2>/dev/null &&
  $A/profman --create-profile-from=$T/prof.txt --apk=$T/services.jar --dex-location=$KSUJAR --reference-profile-file=$T/services.prof 2>/dev/null &&
  nice -n 19 $A/dex2oat64 --dex-file=$T/services.jar --dex-location=$KSUJAR --oat-file=$T/services.odex --output-vdex=$T/services.vdex \
    --instruction-set=arm64 --compiler-filter=speed-profile --profile-file=$T/services.prof --compilation-reason=prebuilt \
    --boot-image=/apex/com.android.art/javalib/boot.art:/system/framework/boot-framework.art --class-loader-context="$ho_clc" \
    --runtime-arg -Xbootclasspath:$ho_bcp --runtime-arg -Xbootclasspath-locations:$ho_bcp \
    --cpu-set=0,1,2 -j3 --runtime-arg -Xms64m --runtime-arg -Xmx1024m > /dev/null 2>&1 &&
  [ -s $T/services.odex ] && [ -s $T/services.vdex ] &&
  chmod 644 $T/services.odex $T/services.vdex && chcon u:object_r:system_file:s0 $T/services.odex $T/services.vdex
  ho_rc=$?; rm -f $T/prof.txt $T/services.prof
  if [ $ho_rc = 0 ]; then
    log "hideksu: compiled code made for the patched jar"
    # kept for the next boot: a whole new copy goes in place of the old one, or none is kept
    rm -rf $HKS_OAT_KEEP.new; mkdir -p $HKS_OAT_KEEP.new &&
      cp $T/services.odex $T/services.vdex $HKS_OAT_KEEP.new/ && echo "$ho_key" > $HKS_OAT_KEEP.new/key &&
      rm -rf $HKS_OAT_KEEP && mv $HKS_OAT_KEEP.new $HKS_OAT_KEEP || rm -rf $HKS_OAT_KEEP.new
  else log "hideksu: warning: compiling the patched jar failed; the framework runs it without compiled code"; fi
  return $ho_rc
}
# hks_oat_check, after the framework restart: system_server maps the odex it loaded. When it hasn't mapped ours, ART
# turned it down (something the key doesn't cover changed) and runs the jar without it: the kept copy goes, and the
# next apply makes a new one.
hks_oat_check() {
  [ -f /dev/s23tweaks_svc/services.odex ] && bound $KSUOAT/services.odex || return 0
  hc_i=$(stat -c %i /dev/s23tweaks_svc/services.odex 2>/dev/null); hc_p=$(pidof system_server)
  [ -n "$hc_i" ] && [ -n "$hc_p" ] || return 0
  awk -v i="$hc_i" '$5 == i && $6 ~ /services\.odex$/ { f = 1 } END { exit !f }' /proc/$hc_p/maps 2>/dev/null && return 0
  rm -rf $HKS_OAT_KEEP
  log "hideksu: warning: the framework didn't load the compiled code for the patched jar, so it runs the jar without it; the next apply makes it again"
}
hideksu_apply() {
  [ -f $PL/hideksu/services.jar ] || { log "hideksu: payload missing; skipped"; return 1; }
  hideksu_on && { log "hideksu: patched services.jar already loaded"; return 1; }
  T=/dev/s23tweaks_svc; mkdir -p $T; mounted $T tmpfs || mount -t tmpfs -o mode=755 s23tweaks_svc $T
  # owed when a bind comes off and again right before ours goes on, not for an apply that stops at "skipped" below
  bound $KSUJAR && { owe "hideksu: services.jar"; umount -l $KSUJAR 2>/dev/null; }   # drop any earlier bind so one clean layer remains
  for f in $KSUOAT/services.odex $KSUOAT/services.vdex; do bound $f && umount -l $f 2>/dev/null; done   # and its compiled code
  set -- $(hks_row)
  [ "$(md5 $KSUJAR)" = "$1" ] || { log "hideksu: this phone's services.jar isn't one a patch was made from; skipped"; return 1; }
  [ "$(md5 $PL/hideksu/services.jar)" = $2 ] || { log "hideksu: the downloaded services.jar isn't the one for this phone's; skipped"; return 1; }
  cp $PL/hideksu/services.jar $T/services.jar && chmod 644 $T/services.jar && chcon u:object_r:system_file:s0 $T $T/services.jar || fail "hideksu stage"
  hks_oat || rm -f $T/services.odex $T/services.vdex
  owe "hideksu: services.jar"
  mount -o bind $T/services.jar $KSUJAR || fail "bind services.jar"
  if [ -f $T/services.odex ]; then
    mount -o bind $T/services.odex $KSUOAT/services.odex && mount -o bind $T/services.vdex $KSUOAT/services.vdex ||
      { bound $KSUOAT/services.odex && umount -l $KSUOAT/services.odex 2>/dev/null; log "hideksu: warning: couldn't bind the compiled code; the framework runs the jar without it"; }
  fi
  pidof system_server > $T/ss_at_bind   # hideksu_on: a system_server started after this loaded the jar
  HKS_BOUND=1   # for hks_oat_check after the restart
  log "hideksu: patched services.jar bound; the KernelSU manager is hidden from apps after the restart"
}
# On = the system_server that's running mapped OUR bound jar (its inode), not the stock one. Before a
# restart the bind is in place but the stock jar is still loaded, so the inode won't match yet.
hideksu_on() {
  # system_server runs the jar's dex from memory (the stock odex no longer matches), so the jar never shows
  # in its maps; instead: our jar is bound and system_server has restarted since it was bound
  bound $KSUJAR && [ -f /dev/s23tweaks_svc/ss_at_bind ] || return 1
  ss=$(pidof system_server) && [ "$ss" != "$(cat /dev/s23tweaks_svc/ss_at_bind)" ]
}

# chargewatts: the charging line on the lock screen and on the Always On Display also shows the
# power going into the battery, and what holds it back when that's well under 45 W: "54% • 20.9 W (tapering at
# 54%)", "45 m until full • 12.9 W (phone warm, 25 W charger)". A helper class (S23Watts, in a new dex) reads
# /sys/class/power_supply/battery whenever the line is redrawn: watts = averaged current x voltage; the reason is
# the kernel's winning charge-current vote in voter_status (heat, use, battery protection), else the battery being
# near its step voltage, plus hv_charger_status when the charger isn't a 45 W one.
#   SystemUI: one call before KeyguardSecIndicationController.addInitialIndication() posts the BATTERY text.
#   AOD (com.samsung.android.app.aodservice, runs as a plugin inside SystemUI): every return of the method that
#   builds the "until full" line: the built-in copy in /system, or a Galaxy Store update in /data/app. On a
#   framework restart the package manager re-checks the signature of a /data/app apk whose time changed
#   (collectCertificatesLI: "<path> changed; collecting certs") and uninstalled a bound, patched update in
#   v1.8.12 testing. So the patched copy gets the stock file's time (the stored signature is reused, as for an
#   untouched apk), and the module's own framework restart runs with that bind off.
# tools/chargewatts/build.sh makes both from the stock APKs. Each patched APK keeps every stock byte up to its
# signing block, so the download holds only the tails, and fits only the exact APK it was made from.
# Rows: kind, md5 stock, md5 patched, stock bytes kept, where it came from.
SYSUI=/system_ext/priv-app/SystemUI/SystemUI.apk
AOD_PKG=com.samsung.android.app.aodservice
# aod rows cover both the built-in AODService_v80 and any Galaxy Store update of the app (whichever is the
# active apk); each tail in the payload is named AOD-<patched md5>.tail so several can live side by side.
# A Store update is the same file on every model, so its tail goes into every model's payload (v1.8.14 left it
# out of the S918B's, #56).
CW_ROWS="systemui adcea3e330bb75ab20c8a3602d5a3a65 030c2e854baf05a2ad929da5aed96418 62025728 S918WVLU8GZIF
aod 8765be536661cd4f6f8c2e29a6006766 90f34f5d1af98bea2e5ed71594f73339 52326400 8.9.65.90
aod ea75116a19018c6cb95a0701f506522c 5516690875ece0aa5c48c6f70d72f403 40398848 8.9.67.3
systemui fbd2cd7e81ccce52bf1f4720f973ddb7 e11054e2fc01140485fd3eaeeb09a775 95891456 S918BXXUAGZIF
aod cb572b0e9e3fcdfd7416af8a116ff4cb bba34e790b4ced94f36f13871d36baca 52326400 8.9.65.90
systemui 9d3a90880399e5cba90b0d7bb29982ef ce8b3fe0d263283323b52578393efbb4 68894720 S918NKSS8GZK3
aod c1388ca616344d91949e65884b1fe013 8f619c1e95cc8188befff004ea68084d 52326400 S918NKSS8GZK3
systemui 91aa54cbf49180ff57763abd70ea01ce 8bc81d9b913434066398ca7993ef5444 95891456 S918BXXSAGZK4
aod 76bc5be9bd6d9d5aaf45dc69d0712067 e00a61ec09bb5ba13762f8e8bf43c14a 52326400 S918BXXSAGZK4
systemui 45c6131582e61a90d1896a9e6feac730 4b31dec8daa8819d8347ab3f9c79306d 62029824 S918WVLS8GZK4
aod 3d8d0ecb23a1937d6dfffc240e0c4afd c4693150abed2bd922f3ac6edab281d6 52326400 S918WVLS8GZK4
systemui 4dde6aee86f7b10948017953c60fe97e 37a72a1da1ab3084bd33ef87c82081b0 64225280 S918USQS8GZK4
aod bb245af9a4509d9d47a962376ef97a14 6c7819c4eb353b0d86cb6a3bd44b1658 52326400 S918USQS8GZK4"
AOD_SYS=/system/priv-app/AODService_v80/AODService_v80.apk
aod_apk() { pm path $AOD_PKG 2>/dev/null | sed -n 's/^package://p' | head -n 1; }
cw_rowof() { m=$(md5 "$2"); echo "$CW_ROWS" | awk -v k=$1 -v m="$m" '$1 == k && ($2 == m || $3 == m)'; }   # cw_rowof <kind> <apk>
cw_row() { cw_rowof systemui $SYSUI; }
cw_patched() { [ -n "$2" ] && bound "$2" && [ "$(md5 "$2")" = "$(cw_rowof $1 "$2" | cut -d' ' -f3)" ]; }
# One patched SystemUI serves both tweaks, so the bind alone doesn't say which is on: each needs its own switch
# file too (CW_FLAG, W7_FLAG below). The file is tested first: without it there's no SystemUI.apk to hash.
cw_on() { [ -f $CW_FLAG ] && cw_patched systemui $SYSUI; }
w7icon_on() { [ -f $W7_FLAG ] && cw_patched systemui $SYSUI; }
cw_ours() { grep " $1 " /proc/1/mountinfo | grep -q "/payload/chargewatts/"; }   # bound by chargewatts (any version)
cw_aod_data() { a=$(aod_apk); case "$a" in /data/*) cw_ours "$a" && echo "$a" ;; esac; }   # our bind over a Store update
cw_aod_on() { a=$(aod_apk); cw_patched aod "$a"; }   # the active AOD apk (built-in or a Store update) is patched
sysui_restart() { p=$(pidof com.android.systemui) && kill $p; }   # persistent: Android starts it again at once
# sysui_stable <uptime second, taken before the restart>: SystemUI came back and has kept one pid for 10 s.
# The check runs late in the apply (cw_settle), so a SystemUI that started after the restart and is 10 s old by
# then passes at once (its start time is field 22 of /proc/<pid>/stat, in 1/100 s since boot). Otherwise it's
# looked at once a second until the same pid was there 10 times in a row, for up to a minute. A healthy
# SystemUI changes pid at most once (the restart), so the third time the pid seen a second earlier is gone or
# is another one, it's a crash loop and the answer is no right then, not after the full minute.
sysui_stable() {
  ss_n=0; ss_p=""; ss_c=0; ss_x=0
  while [ $ss_n -lt 60 ]; do
    ss_q=$(pidof com.android.systemui | cut -d' ' -f1)
    if [ -n "$ss_q" ]; then
      ss_s=$(sed 's/.*) //' /proc/$ss_q/stat 2>/dev/null | cut -d' ' -f20); ss_s=${ss_s%??}
      case "$ss_s" in ''|*[!0-9]*) ;; *) [ $ss_s -ge $1 ] && [ $(($(cut -d. -f1 /proc/uptime) - ss_s)) -ge 10 ] && return 0 ;; esac
      if [ "$ss_q" = "$ss_p" ]; then ss_c=$((ss_c + 1)); [ $ss_c -ge 10 ] && return 0; else ss_c=0; fi
    else ss_c=0; fi
    [ -n "$ss_p" ] && [ "$ss_q" != "$ss_p" ] && { ss_x=$((ss_x + 1)); [ $ss_x -ge 3 ] && return 1; }
    ss_p=$ss_q
    [ $ss_n = 0 ] && log "chargewatts/wifi7icon: checking that SystemUI stays up with the patched copy (about 10 s)"
    sleep 1; ss_n=$((ss_n + 1))
  done
  return 1
}
# A patched SystemUI that doesn't stay up is taken off again (cw_rollback) and its md5 kept here, so the
# automatic apply at boot doesn't bind it at every boot. An apply from the module page tries it again, and
# so does a boot apply once an update brings another patched copy (another md5).
# The md5 goes in before SystemUI restarts into the patched copy too (cw_mark), followed by " ?" (not checked
# yet), and cw_settle takes it out again once SystemUI stayed up: a crash loop can make Android reboot the
# phone before the check gets its turn, and the boot apply mustn't bind that copy again then either. An apply
# cut short for another reason between the restart and the check leaves the same mark.
CW_BAD=$V/cw.bad
cw_bad() { [ "${S23T_BOOT:-0}" = 1 ] && [ -s $CW_BAD ] && [ "$(cut -d' ' -f1 $CW_BAD)" = "$(cw_row | cut -d' ' -f3)" ]; }
cw_mark() { set -- $(cw_row); [ -n "$3" ] && echo "$3 ?" > $CW_BAD && sync; }
cw_rollback() {
  set -- $(cw_row); [ -n "$3" ] && echo "$3" > $CW_BAD
  if cw_off; then sysui_restart; cr_w="so the stock one is back"
  else cr_w="and it couldn't be taken off; reboot to get the stock one back"; fi
  for cr_x in chargewatts wifi7icon; do
    has $cr_x && log "$cr_x: skipped: SystemUI didn't stay up with the patched copy, $cr_w. Apply again to retry; until then the apply at boot leaves it off"
  done
}
# cw_settle: the check of the patched SystemUI this apply restarted into (cw_check=1; cw_t0 is from before the
# restart), done once: it's marked live when it stayed up and taken off again when it didn't.
cw_settle() {
  [ "${cw_check:-0}" = 1 ] || return 0
  cw_check=0
  if sysui_stable $cw_t0; then rm -f $CW_BAD; touch /dev/s23tweaks_cw; else cw_rollback; fi
}
# cw_bind <kind> <apk>: rebuild the patched copy from the stock APK + its tail and bind it read-only. The tail
# is SystemUI.tail for systemui, AOD-<patched md5>.tail for aod (so the built-in and a Store update can both
# ship in one payload). 0 = newly bound, 1 = failed, 2 = already bound. A bind is read-write whatever "ro"
# says, and Android then won't precompile the app and runs it from bytecode, so hidemnt remounts it read-only.
cw_bind() {
  k=$1; t=$2; set -- $(cw_rowof $k "$t")   # $1 kind, $2 stock md5, $3 patched md5, $4 keep bytes
  [ -n "$4" ] || { log "chargewatts: no patched copy is made for $t; left as it is"; return 1; }   # no row: nothing to name or build a copy from
  [ $k = systemui ] && n=SystemUI || n=AOD-$3
  cw_patched $k "$t" && return 2
  bound "$t" && umount -l "$t"   # someone else's or an older copy: start from stock
  P=$PL/chargewatts/$n.apk
  if [ "$(md5 $P)" != $3 ]; then
    [ -f $PL/chargewatts/$n.tail ] || { log "chargewatts: $n: download missing"; return 1; }
    head -c $4 "$t" > $P.new && cat $PL/chargewatts/$n.tail >> $P.new
    [ "$(md5 $P.new)" = $3 ] || { rm -f $P.new; log "chargewatts: the rebuilt $n isn't the expected one"; return 1; }
    mv $P.new $P
  fi
  # The stock file's label (system_file or apk_data_file) and its time, so the package manager doesn't re-check
  # the signature (see above). Each is set only when it differs (set_meta), so the copy is hashed once in a
  # boot, not after every bind.
  set_meta $P 644 "$(ls -Z "$t" | cut -d' ' -f1)"
  cb_t=$(stat -c %y "$t" 2>/dev/null)   # the full time, to the nanosecond
  [ -n "$cb_t" ] && [ "$(stat -c %y $P 2>/dev/null)" = "$cb_t" ] || touch -r "$t" $P
  mount -o bind $P "$t" || { log "chargewatts: couldn't bind the patched $n"; return 1; }
  [ -x $HIDEMNT ] || chmod 755 $HIDEMNT 2>/dev/null
  $HIDEMNT rdonly "$t" 2>/dev/null || log "chargewatts: warning: couldn't make the $n bind read-only, so it runs uncompiled (slower)"
  return 0
}
# The direct-charging step table (device tree, big-endian u32s), copied to a file in SystemUI's device-protected
# data, which SystemUI can read (the device tree is plain sysfs to it): line 1 the battery level each step ends
# at, line 2 each step's battery current in mA. S23Watts uses it to say where the current next drops.
CW_STEPS=/data/user_de/0/com.android.systemui/files/s23tweaks_dcsteps
dtu32() { for h in $(od -An -tx1 -v "$1" 2>/dev/null | tr -d ' \n' | sed 's/\(........\)/\1 /g'); do echo $((0x$h)); done | tr '\n' ' '; }
cw_steps() {
  T=/proc/device-tree/samsung_mobile_device/battery; F=${CW_STEPS%/*}
  [ -d $F ] && [ -f $T/battery,dc_step_chg_val_iout ] || return 0
  n=$(dtu32 $T/battery,dc_step_chg_step | cut -d' ' -f1)
  soc=$(dtu32 $T/battery,dc_step_chg_cond_soc | cut -d' ' -f1-$n); iout=$(dtu32 $T/battery,dc_step_chg_val_iout | cut -d' ' -f1-$n)
  [ -n "$n" ] && [ -n "$soc" ] && [ -n "$iout" ] || return 0
  printf '%s\n%s\n' "$soc" "$iout" > $CW_STEPS.new && chown $(stat -c %u:%g $F) $CW_STEPS.new && chmod 644 $CW_STEPS.new &&
    chcon "$(ls -Zd $F | cut -d' ' -f1)" $CW_STEPS.new && mv $CW_STEPS.new $CW_STEPS || rm -f $CW_STEPS.new
}
# chargewatts and wifi7icon share this one patched SystemUI (built from both hooks); each SystemUI hook is
# gated in S23Wifi7 on a flag the module writes here, so either tweak can be off while the other keeps the bind.
# The Always On Display hook has no flag (it calls S23Watts directly): without chargewatts cw_apply takes the
# patched AOD copy off instead.
CW_FLAG=/data/user_de/0/com.android.systemui/files/s23tweaks_chargewatts
W7_FLAG=/data/user_de/0/com.android.systemui/files/s23tweaks_wifi7icon
cw_flag() {   # cw_flag <path> 1|0 <tweak>: touch (owner/label like SystemUI's own files) or remove the gate flag
  if [ "$2" = 1 ]; then
    [ -f "$1" ] && return 0; F=${1%/*}
    [ -d "$F" ] && : > "$1.new" && chown $(stat -c %u:%g "$F") "$1.new" && chmod 644 "$1.new" &&
      chcon "$(ls -Zd "$F" | cut -d' ' -f1)" "$1.new" && mv "$1.new" "$1" && return 0
    rm -f "$1.new"; log "$3: couldn't write its switch file in SystemUI's storage ($F), so it stays off"; return 1
  else rm -f "$1"; fi
}
cw_flags() { cw_flag $CW_FLAG $(has chargewatts && echo 1 || echo 0) chargewatts; cw_flag $W7_FLAG $(has wifi7icon && echo 1 || echo 0) wifi7icon; }
# cw_apply: bind the one patched SystemUI for chargewatts and/or wifi7icon (AOD only for chargewatts), writing
# each tweak's gate flag. Returns 0 when SystemUI has to restart: to load a newly bound patched copy, or the
# stock Always On Display once its patched copy came off.
cw_apply() {
  cw_ours $SYSUI && [ -z "$(cw_row)" ] && umount -l $SYSUI   # an older copy: back to stock, which has a row
  [ -n "$(cw_row)" ] || { log "chargewatts/wifi7icon: this phone's SystemUI (md5 $(md5 $SYSUI)) isn't one the patch was made for; skipped"; return 1; }
  cwf=0; [ -f $CW_FLAG ] && cwf=1; w7f=0; [ -f $W7_FLAG ] && w7f=1   # which was on before, for the log
  cw_flags                      # gate flags first, so a flag-only change takes effect live without a restart
  has chargewatts && cw_steps
  ch=0; cw_bind systemui $SYSUI; r=$?
  [ $r = 1 ] && return 1; [ $r = 0 ] && ch=1
  aod=0; aodoff=0
  a=$(aod_apk)   # whichever AOD apk is active: the built-in, or a Galaxy Store update in /data/app
  if ! has chargewatts; then
    # wifi7icon alone: the AOD hook has no flag, so a patched AOD left from chargewatts would keep showing
    # the watts. Take our AOD copies off; SystemUI runs the AOD as a plugin and restarts to load the stock one.
    for t in $AOD_SYS "$a"; do [ -n "$t" ] && cw_ours "$t" && umount -l "$t" && aodoff=1; done
    rm -f $CW_STEPS
  else
    [ -n "$a" ] && cw_ours "$a" && [ -z "$(cw_rowof aod "$a")" ] && umount -l "$a"   # an older AOD copy
    if [ -z "$a" ]; then log "chargewatts: no Always On Display app; lock screen only"
    elif [ -z "$(cw_rowof aod "$a")" ]; then
      log "chargewatts: this Always On Display (md5 $(md5 "$a"), $(dumpsys package $AOD_PKG | sed -n 's/^ *versionName=//p' | head -n 1)) isn't one the patch was made for ($(echo "$CW_ROWS" | awk '$1 == "aod" {print $NF}' | sort -u | tr '\n' ' ' | sed 's/ $//')); lock screen only"
    else
      [ "$a" != $AOD_SYS ] && bound $AOD_SYS && umount -l $AOD_SYS   # drop a stale built-in bind left from before a Store update
      cw_bind aod "$a"; r=$?; [ $r = 0 ] && ch=1; [ $r != 1 ] && aod=1
    fi
  fi
  # the tweak that isn't picked: its flag is gone (cw_flags), and for chargewatts the patched AOD too
  if ! has chargewatts && { [ $cwf = 1 ] || [ $aodoff = 1 ]; }; then
    log "chargewatts: not picked; the charging watts are off$([ $aodoff = 1 ] && echo " (stock Always On Display back)")"; fi
  ! has wifi7icon && [ $w7f = 1 ] && log "wifi7icon: not picked; the Wi-Fi 7 icon is off"
  if [ $ch = 0 ] && [ -f /dev/s23tweaks_cw ]; then   # SystemUI already runs the patched copy; the flag writes above took effect
    has chargewatts && [ -f $CW_FLAG ] && log "chargewatts: $([ $cwf = 1 ] && echo "already on" || echo "on (the patched SystemUI was already loaded)")"
    has wifi7icon && [ -f $W7_FLAG ] && log "wifi7icon: $([ $w7f = 1 ] && echo "already on" || echo "on (the patched SystemUI was already loaded)")"
    [ $aodoff = 1 ] || return 1
    # only the patched AOD came off: SystemUI's own copy is unchanged, so only the AOD is looked at again
    cmd package compile -m speed-profile $AOD_PKG >/dev/null 2>&1
    return 0
  fi
  # No -f: a compile is skipped when the code compiled at an earlier boot still fits this exact file (Android
  # checks it by the dex checksums), and done when it doesn't. -f compiled both again at every boot.
  cmd package compile -m speed-profile com.android.systemui >/dev/null 2>&1 ||
    log "chargewatts/wifi7icon: warning: precompiling SystemUI failed; it runs uncompiled until Android does it"
  { [ $aod = 1 ] || [ $aodoff = 1 ]; } && cmd package compile -m speed-profile $AOD_PKG >/dev/null 2>&1
  has chargewatts && [ -f $CW_FLAG ] && log "chargewatts: $([ $aod = 1 ] && echo "lock screen, Always On Display and charging notification show" || echo "lock screen and charging notification show") the charging watts"
  has wifi7icon && [ -f $W7_FLAG ] && log "wifi7icon: a Wi-Fi 7 connection now shows the Wi-Fi 7 status icon (experimental; if the status bar misbehaves, unpick this)"
  return 0
}
cw_off() {
  a=$(aod_apk); aodp=0; [ -n "$a" ] && cw_patched aod "$a" && aodp=1
  for t in $SYSUI $AOD_SYS "$a"; do [ -n "$t" ] && bound "$t" && umount -l "$t"; done
  bound $SYSUI && return 1
  rm -f /dev/s23tweaks_cw $CW_STEPS $CW_FLAG $W7_FLAG
  # not forced either: Android compiles the stock files again only when the compiled code it has doesn't fit them
  cmd package compile -m speed-profile com.android.systemui >/dev/null 2>&1
  [ $aodp = 1 ] && cmd package compile -m speed-profile $AOD_PKG >/dev/null 2>&1
  return 0
}

# hideksu part 2: hide the module's mounts from apps that shouldn't see them. The module binds every
# tweak into init's mount namespace, so every app inherits them and a detector flags them as
# suspicious/inconsistent mounts. KernelSU's own umount is all-or-nothing (every non-root app at spawn),
# which would also strip the mounts from the Samsung apps the tweaks modify (Camera, Gallery, Settings,
# the galaxyai apps, ...) and break them. files/hidemnt (src/hidemnt) instead watches process spawns via
# the kernel's process-event connector and, by install origin, hides the mounts only from apps that
# never consume them: every user-installed app (banking, root detectors) is hidden from by default,
# while every preinstalled system/Samsung app keeps the mounts (a system app updated via the store keeps
# FLAG_SYSTEM, so updated consumers are safe too). It enters only that app's mount namespace and detaches
# the module's mounts there (one native setns+umount pass, fast enough to finish before the app's own code
# runs). init and every other process keep the mounts. $HIDEAPPS is an optional override list: a plain
# package force-hides a system app, a leading '-' force-keeps a user-installed one; re-apply or reboot
# (or just edit it - the watcher reloads it on change) to apply.
HIDEMNT=$D/files/hidemnt
HIDEAPPS=$V/hide-apps.txt; HIDESYS=$V/hidemnt-system.txt
seed_hideapps() {
  [ -f $HIDEAPPS ] && return
  cat > $HIDEAPPS <<'EOF'
# hideksu overrides (optional). By default the module's mounts are hidden from every user-installed app
# (banking, root detectors) and kept for every preinstalled system/Samsung app, so you usually need
# nothing here. One package per line, '#' starts a comment. The watcher reloads this file when it changes.
#   <package>     force-hide this app even if it is a system app
#   -<package>    force-keep this app (don't hide) even if it is user-installed
# Examples:
#   com.google.android.gms
#   -com.example.myrootedapp
EOF
  chmod 644 $HIDEAPPS
}
hidemnt_count() { grep -cvE '^[[:space:]]*(#|$)' $HIDEAPPS 2>/dev/null || echo 0; }
hidemnt_running() { ps -A -o ARGS 2>/dev/null | grep -q "[h]idemnt daemon"; }
hidemnt_stop() {
  for p in $(ps -A -o PID,ARGS 2>/dev/null | grep "[h]idemnt daemon" | awk '{print $1}'); do kill "$p" 2>/dev/null; done
  rm -f $V/hidemnt.pid
}
hidemnt_list() {
  pm list packages -s -u 2>/dev/null | sed -n 's/^package://p' > $HIDESYS.tmp && mv $HIDESYS.tmp $HIDESYS
  HM_LISTED=1
}
hidemnt_start() {
  [ -x $HIDEMNT ] || { chmod 755 $HIDEMNT 2>/dev/null; [ -x $HIDEMNT ] || { log "hideksu: files/hidemnt missing; app mount-hiding skipped"; return 1; }; }
  seed_hideapps
  hidemnt_stop                          # restart so an edited override list takes effect
  # The system packages, from the package manager: One UI 7+ stores packages.xml as binary XML (ABX),
  # which hidemnt can't read. Apps installed later aren't system apps, so the list needn't be refreshed
  # until an update adds system apps, and every boot rewrites it. -u: also those removed for this user.
  # Taken before the framework restart when there is one (hidemnt_list): the package manager just after it is slow
  # to answer (~1 s), and the restart doesn't change which packages are system apps.
  [ "${HM_LISTED:-0}" = 1 ] || hidemnt_list
  ns=$(grep -c . $HIDESYS 2>/dev/null); ns=${ns:-0}
  setsid $HIDEMNT daemon $HIDEAPPS $HIDESYS </dev/null >/dev/null 2>&1 &
  echo $! > $V/hidemnt.pid
  n=$(hidemnt_count)
  [ "$n" -gt 0 ] 2>/dev/null && ov=" ($n override(s) in ${HIDEAPPS##*/})" || ov=""
  if [ "$ns" -lt 32 ] 2>/dev/null; then
    log "hideksu: warning: the package manager listed only $ns system apps; hiding mounts only from the apps in ${HIDEAPPS##*/}"
  else
    log "hideksu: hiding the module's mounts from user-installed apps ($ns system apps keep them)$ov"
  fi
}

# After a framework restart SystemUI can come up while Wi-Fi is still reconnecting and then drop the
# Wi-Fi *signal* icon from the status bar (Wi-Fi Calling stays), even though Wi-Fi is connected. Cycling
# the Wi-Fi slot through SystemUI's icon blocklist makes it rebuild the slot from the live state; it's a
# display-only nudge and never touches the radio. The user's existing blocklist is preserved exactly, and
# if they've deliberately hidden the Wi-Fi icon (wifi already in the list) it's left alone.
# In two halves, so the apply's last checks run in the second SystemUI is given: sb_hide adds the slot (nothing
# to redraw while Wi-Fi is off), sb_show takes it out again once that second is over.
sb_hide() {
  SB_T=""; wifi_off && return 0
  SB_CUR=$(settings get secure icon_blacklist 2>/dev/null); [ "$SB_CUR" = null ] && SB_CUR=""
  case ",$SB_CUR," in *,wifi,*) return 0 ;; esac
  settings put secure icon_blacklist "${SB_CUR:+$SB_CUR,}wifi" 2>/dev/null || return 0
  sleep 1 & SB_T=$!
}
sb_show() {
  [ -n "${SB_T:-}" ] || return 0
  wait $SB_T; SB_T=""
  sb_restore() { if [ -n "$SB_CUR" ]; then settings put secure icon_blacklist "$SB_CUR" >/dev/null 2>&1
                 else settings delete secure icon_blacklist >/dev/null 2>&1; fi; }
  wait_for 10 sb_restore || log "status bar: couldn't restore icon_blacklist; the Wi-Fi icon may stay hidden until you reset it"
  log "status bar: nudged SystemUI to redraw the Wi-Fi icon after the framework restart"
}
# apply_up: what the apply does once the package manager answers after its framework restart, while the lock screen
# comes back (~9 s; restart_framework runs it as RF_UP). Each needs the new framework and not the screen: the
# mount-hiding daemon (the sooner the better: it catches the apps as they respawn), whether system_server loaded
# hideksu's compiled code, Mosey's sharing service, and the on: round (ON_E: the picks that are on; the rest are
# looked at again at the end, chargewatts and wifi7icon too when cw_settle has yet to check SystemUI's new copy).
apply_up() {
  if has hideksu; then hidemnt_start
  elif hidemnt_running; then hidemnt_stop; log "hideksu: app mount-hiding stopped (not picked)"; fi
  [ "${HKS_BOUND:-0}" = 1 ] && hks_oat_check   # did the framework load the compiled code
  # Mosey checks for IMoseyService when it starts and turns its sharing service off when it isn't there. mosey_server
  # runs through the restart, so it is; enabled again all the same, without a line, in case Mosey came up first.
  has airdrop && pm enable --user 0 com.google.android.mosey/.ExternalSharingService >/dev/null 2>&1
  MNT=$(cat /proc/mounts 2>/dev/null); ON_E=""   # (the package list is from before the restart: PKGS)
  for x in $picks; do
    case $x in
      chargewatts|wifi7icon) [ "${cw_restart:-0}" = 1 ] && continue ;;
      aptxhd) continue ;;   # check what Bluetooth mapped at the end
      # Samsung's Wi-Fi service works out whether the country offers a 6 GHz hotspot again after the restart, and
      # its dump is a big one to ask for while the framework starts: at the end
      hotspot6g) continue ;;
    esac
    is_on $x && ON_E="$ON_E $x"
  done
  MNT=""   # the steps after the restart look at the mounts as they are
}

# dual5g: 5G standalone on both SIMs at once (5G+5G DSDS). The modem's Qualcomm policyman decides it:
# device_config.xml has <msim_config mode="5G_PLUS_5G" list="msim_plmns"/>, and global_defines.xml limits
# msim_plmns to 460-* 712-* (China, Costa Rica). Anywhere else the modem runs 5G_PLUS_4G, and
# disable_sa_ndds.xml takes the SA bands away from the SIM that isn't the data SIM. This adds the MCCs of
# the SIMs in the phone to msim_plmns. It is a file in the modem's own storage (EFS), so unlike the other
# tweaks it stays after a reboot: dual5g_restore puts the original back. files/efstool (src/efstool) reads
# and writes EFS through the stock /vendor/bin/diag_socket_log; policyman reads the file when the modem
# boots, so a write is followed by a modem-only restart (remoteproc, ~15 s without signal).
D5G=$V/dual5g; D5G_F=/policyman/global_defines.xml; D5G_SD=/sdcard/Download/s23tweaks-modem-backup
EFST=$D/files/efstool   # module files ship 0644; cleanup runs from /dev after the module folder is gone
if [ -f $EFST ]; then [ -x $EFST ] || chmod 755 $EFST 2>/dev/null; else EFST=/dev/s23tweaks_efstool; fi
d5g_mccs() {   # MCCs of the SIMs and of the networks they're on; countries with several MCCs get all of them
  for n in $(getprop gsm.sim.operator.numeric | tr ',' ' ') $(getprop gsm.operator.numeric | tr ',' ' '); do
    m=$(echo "$n" | cut -c1-3)
    case $m in
      404|405|406) echo 404 405 406 ;;                       # India (a carrier's SIM and towers can differ)
      310|311|312|313|314|315|316) echo 310 311 312 313 314 315 316 ;;   # United States
      440|441) echo 440 441 ;;                               # Japan
      234|235) echo 234 235 ;;                               # United Kingdom
      [0-9][0-9][0-9]) echo $m ;;
    esac
  done | tr ' ' '\n' | grep -E '^[0-9]{3}$' | sort -u | tr '\n' ' '
}
d5g_line() { grep -v '<!--' "$1" | grep '<plmn_list name="msim_plmns"'; }   # skips the commented-out stock line
d5g_list() { d5g_line "$1" | sed -E 's/.*<plmn_list name="msim_plmns"[^>]*>([^<]*)<\/plmn_list>.*/\1/'; }
d5g_added() { grep -m1 -o 's23tweaks dual5g added:[ 0-9]*' "$1" 2>/dev/null | cut -d: -f2; }
d5g_strip() {   # $1 -> $2 without what dual5g added (used only when there is no stock backup)
  rm_list=$(d5g_added "$1")
  awk -v rm="$rm_list" 'BEGIN { n = split(rm, a, " ") }
    /s23tweaks dual5g added:/ { next }
    /<plmn_list name="msim_plmns"/ && !/<!--/ { for (i = 1; i <= n; i++) gsub(" " a[i] "-\\*", "") }
    { print }' "$1" > "$2"
}
d5g_modem_restart() {
  r=""; for x in /sys/class/remoteproc/remoteproc*; do grep -q 'remoteproc-mss' $x/name 2>/dev/null && r=$x; done
  [ -n "$r" ] || { log "dual5g: can't find the modem's remoteproc; reboot the phone to use the new setting"; return 1; }
  log "dual5g: restarting the modem so it reads the new setting (no signal for ~15 s)"
  sync   # what was written to the modem is on record ($D5G/applied) before it restarts
  echo stop > $r/state 2>/dev/null; sleep 2
  d5g_running() { [ "$(cat $r/state)" = running ]; }
  for i in 1 2 3; do echo start > $r/state 2>/dev/null; wait_for 20 d5g_running && break; done
  [ "$(cat $r/state)" = running ] || { log "dual5g: the modem didn't come back; reboot the phone"; return 1; }
  wait_for 60 sh -c 'getprop gsm.sim.state | grep -q LOADED'; log "dual5g: modem back up"
}
d5g_put() {   # $1 new file, $2 the file it replaces (rollback). Write, read back, compare; roll back on mismatch
  sync   # the backups of the file this replaces are on storage before the modem's copy changes
  $EFST put "$1" $D5G_F 2>>$L && $EFST get $D5G_F $R/d5g_check.xml 2>>$L && cmp -s "$1" $R/d5g_check.xml && return 0
  log "dual5g: the write didn't verify; putting the previous file back"
  $EFST put "$2" $D5G_F 2>>$L && $EFST get $D5G_F $R/d5g_check.xml 2>>$L && cmp -s "$2" $R/d5g_check.xml &&
    { log "dual5g: previous file restored"; return 1; }
  log "dual5g: COULD NOT RESTORE the modem file. The original is in $D5G/stock and $D5G_SD; run 'tweaks.sh dual5g-restore', or use *#27663368378# > ETC > MCFG > MCFG HW & SW RELOAD"
  return 1
}
# Reading the modem's file takes ~4 s, nearly all of it waiting for the modem's first answer after diag_socket_log
# connects (the request sent again every 250 ms made no difference). d5g_prefetch starts the read near the start of
# the apply, in the background, and d5g_get takes that copy when dual5g gets to it (modem_job, after the mobile network
# restart); the read needs neither the SIMs nor rild. Only one efstool runs at a time (it listens on one port).
d5g_prefetch() {
  mkdir -p $R; rm -f $R/d5g_pre.*; : > $R/d5g_pre.run
  ( $EFST get $D5G_F $R/d5g_pre.tmp 2>>$L && mv $R/d5g_pre.tmp $R/d5g_pre.xml; rm -f $R/d5g_pre.run ) </dev/null >/dev/null 2>&1 &
}
d5g_get() {   # d5g_get FILE: the modem's $D5G_F into FILE
  dg_n=150; while [ -e $R/d5g_pre.run ] && [ $dg_n -gt 0 ]; do dg_n=$((dg_n-1)); sleep 0.1; done
  if [ ! -e $R/d5g_pre.run ] && [ -s $R/d5g_pre.xml ] && mv $R/d5g_pre.xml "$1"; then rm -f $R/d5g_pre.*; return 0; fi
  [ -e $R/d5g_pre.run ] && return 1   # still running after 15 s: a second efstool couldn't get its port
  rm -f $R/d5g_pre.*; $EFST get $D5G_F "$1" 2>>$L
}
d5g_backup_stock() {   # once, before the first write ever; never overwritten
  [ -f $D5G/stock/global_defines.xml ] && return 0
  mkdir -p $D5G/stock
  if [ -n "$(d5g_added $1)" ]; then d5g_strip $1 $D5G/stock/global_defines.xml   # ours already: rebuild the original
  else cp $1 $D5G/stock/global_defines.xml; fi
  for f in device_config.xml disable_sa_ndds.xml; do $EFST get /policyman/$f $D5G/stock/$f 2>/dev/null; done
  mkdir -p $D5G_SD && cp $D5G/stock/* $D5G_SD/ && cat > $D5G_SD/README.txt <<EOF
Original modem files from before s23-ultra-tweaks' "dual5g" tweak changed /policyman/global_defines.xml
(model $(getprop ro.product.model), firmware $(getprop ro.build.PDA), saved $(date '+%Y-%m-%d %H:%M')).
To put the original back: un-pick dual5g and apply, or run as root: sh <module folder>/tweaks.sh dual5g-restore
Without the module: dial *#27663368378# > ETC > MCFG > MCFG HW & SW RELOAD (rewrites the modem's stock config).
EOF
  log "dual5g: original modem file backed up to $D5G/stock and $D5G_SD"
}
# 0 once a SIM is loaded. Gives up after 90 s, or as soon as every slot has said ABSENT for 6 s in a row: with
# no SIM in the phone every apply waited out the 90 s. A slot that is empty, UNKNOWN or NOT_READY is a SIM
# still starting, so that keeps waiting. d5g_why says which it was.
d5g_sim_wait() {
  d5g_n=90; d5g_ab=0; d5g_why="no SIM is ready"
  while [ $d5g_n -gt 0 ]; do
    d5g_s=$(getprop gsm.sim.state)
    case "$d5g_s" in *LOADED*) return 0 ;; esac
    case "$d5g_s" in ABSENT,ABSENT|ABSENT,ABSENT,ABSENT) d5g_ab=$((d5g_ab + 1)) ;; *) d5g_ab=0 ;; esac
    [ $d5g_ab -ge 6 ] && { d5g_why="no SIM in the phone"; return 1; }
    d5g_n=$((d5g_n - 1)); sleep 1
  done
  return 1
}
# d5g_settled: every SIM slot is in a state it stays in (loaded, empty, locked or failed: not READY, NOT_READY or
# UNKNOWN, which come before LOADED), and the phone is on a network whose code d5g_mccs can read
d5g_settled() {
  for d5g_x in $(getprop gsm.sim.state | tr ',' ' '); do
    case "$d5g_x" in LOADED|ABSENT|PIN_REQUIRED|PUK_REQUIRED|NETWORK_LOCKED|PERM_DISABLED|CARD_IO_ERROR|CARD_RESTRICTED) ;; *) return 1 ;; esac
  done
  case "$(getprop gsm.sim.state)" in ''|,*|*,|*,,*) return 1 ;; esac   # an empty field is a slot still starting
  getprop gsm.operator.numeric | grep -qE '(^|,)[0-9]{5,6}(,|$)'
}
# d5g_same: every country the SIMs report now is in the list the modem had at the last apply ($D5G/applied), so a
# quick apply needn't read the modem's file again. Not when the SIMs report none yet: the full step waits for them.
d5g_same() {
  [ -f $D5G/applied ] && d5g_m=$(d5g_mccs) && [ -n "$d5g_m" ] || return 1
  for m in $d5g_m; do grep -q " $m-\* " $D5G/applied || return 1; done
}
dual5g_apply() {
  mkdir -p $R $D5G
  d5g_sim_wait || { log "dual5g: skipped: $d5g_why"; return 1; }
  # 3 s for the other SIM and the network codes to come in after a SIM has just loaded; not when every slot has long
  # settled and a network code is there (the apply at boot gets here minutes after the SIMs loaded)
  d5g_settled || sleep 3; mccs=$(d5g_mccs)
  [ -n "$mccs" ] || { log "dual5g: skipped: the SIMs report no network code yet (try again later)"; return 1; }
  d5g_get $R/d5g_live.xml || { log "dual5g: can't read $D5G_F from the modem"; return 1; }
  [ "$(d5g_line $R/d5g_live.xml | wc -l)" = 1 ] || { log "dual5g: skipped: this modem has no single msim_plmns list in $D5G_F"; return 1; }
  d5g_backup_stock $R/d5g_live.xml || { log "dual5g: couldn't back up the original; not changing anything"; return 1; }
  cur=" $(d5g_list $R/d5g_live.xml) "; add=""
  for m in $mccs; do case "$cur" in *" $m-* "*) ;; *) add="$add $m" ;; esac; done
  if [ -z "$add" ]; then
    log "dual5g: on; the modem already allows 5G on both SIMs for $(echo $mccs | sed 's/[0-9][0-9]*/&-*/g')"
    echo "$cur" > $D5G/applied; return 0
  fi
  cp $R/d5g_live.xml $D5G/before-$(date +%Y%m%d-%H%M%S).xml   # every write gets its own backup
  ours=$(echo $(d5g_added $R/d5g_live.xml) $add | tr ' ' '\n' | sort -u | tr '\n' ' ' | sed 's/ $//')
  plmns=$(echo $add | sed 's/[0-9][0-9]*/&-*/g')
  awk -v plmns="$plmns" -v ours="$ours" '
    /s23tweaks dual5g added:/ { next }
    /<plmn_list name="msim_plmns"/ && !/<!--/ { sub(/ *<\/plmn_list>/, " " plmns " </plmn_list>"); print
      print "    <!-- s23tweaks dual5g added: " ours " -->"; next }
    { print }' $R/d5g_live.xml > $R/d5g_new.xml
  [ "$(d5g_line $R/d5g_new.xml | wc -l)" = 1 ] && grep -q '</policy>' $R/d5g_new.xml || { log "dual5g: building the new file failed; nothing changed"; return 1; }
  d5g_put $R/d5g_new.xml $R/d5g_live.xml || return 1
  log "dual5g: msim_plmns is now$(d5g_list $R/d5g_new.xml)"
  echo " $(d5g_list $R/d5g_new.xml) " > $D5G/applied
  d5g_modem_restart
}
dual5g_restore() {   # put the original modem file back
  mkdir -p $R
  $EFST get $D5G_F $R/d5g_live.xml 2>>$L || { log "dual5g: can't read $D5G_F from the modem"; return 1; }
  if [ -f $D5G/stock/global_defines.xml ]; then src=$D5G/stock/global_defines.xml
  elif [ -f $D5G_SD/global_defines.xml ]; then src=$D5G_SD/global_defines.xml
  elif [ -n "$(d5g_added $R/d5g_live.xml)" ]; then d5g_strip $R/d5g_live.xml $R/d5g_orig.xml; src=$R/d5g_orig.xml
  else log "dual5g: no backup and no change of ours in the modem file; nothing to restore"; rm -f $D5G/applied; return 0; fi
  if cmp -s $src $R/d5g_live.xml; then log "dual5g: the modem file is already the original"; rm -f $D5G/applied; return 0; fi
  d5g_put $src $R/d5g_live.xml || return 1
  rm -f $D5G/applied; log "dual5g: original modem file restored (msim_plmns:$(d5g_list $src))"
  d5g_modem_restart
}

# ril_settle: a restart of the mobile network that india started (RIL_OLD: the rild it replaces) and that isn't
# through is waited for, up to 10 s, before the framework restarts. In a phone test (2026-12-03) the framework
# restarted 2 s after it, while rild was still going down (the new one came 5 s after the request), and the
# new system_server died at once (DeadSystemException) and was started a second time: one more boot for Rescue
# Party and 5 s more. The steps used to take long enough between the two that it didn't happen.
ril_settle() {
  [ -n "${RIL_OLD:-}" ] || return 0
  rs_n=50; rs_w=0
  while [ $rs_n -gt 0 ]; do
    case " $(pidof rild) " in "  "|*" $RIL_OLD "*) ;; *) [ "$(getprop init.svc.ril-daemon)" = running ] && break ;; esac
    [ $rs_w = 1 ] || { rs_w=1; log "waiting for the mobile network restart to finish before the framework restart"; }
    rs_n=$((rs_n-1)); sleep 0.2
  done
  RIL_OLD=""
}
restart_framework() {
  ril_settle
  old=$(pidof system_server); log "restarting the Android framework (screen goes black for ~20 s)"
  sync
  # Some Android 17 setups run a separate native zygote service, zygote_next, which a restart of zygote alone
  # leaves running with dead file descriptors ("Failed to poll server file descriptors: Bad file descriptor").
  # Chromium's native sandboxed processes then fail to start, and system_server's watchdog restarts it (#213).
  # Restart it first when it's there: wait for its new pid and for zygote.zygote_next.server_ready (its rc sets it
  # false on restart, the service sets it true once it serves), then 3 s more before zygote follows. Restarting
  # zygote 0.5 s after it came back still broke Edge on S918BXXSAGZK4. Phones without it are unchanged.
  if [ "$(getprop init.svc.zygote_next)" = running ]; then
    zn_old=$(getprop init.svc_debug_pid.zygote_next); zn_rdy=$(getprop zygote.zygote_next.server_ready)
    log "restarting zygote_next first"
    setprop ctl.restart zygote_next
    [ -n "$zn_old" ] || sleep 3   # no pid prop on this build: wait for running only
    n=50; until [ "$(getprop init.svc.zygote_next)" = running ] && { [ -z "$zn_old" ] || { zn=$(getprop init.svc_debug_pid.zygote_next); [ -n "$zn" ] && [ "$zn" != "$zn_old" ]; }; } \
        && { [ -z "$zn_rdy" ] || [ "$(getprop zygote.zygote_next.server_ready)" = true ]; }; do
      n=$((n-1)); [ $n = 0 ] && { log "zygote_next didn't come back ready with a new pid in 10 s; restarting zygote anyway"; break; }; sleep 0.2; done
    sleep 3
    zn=$(getprop init.svc_debug_pid.zygote_next)
    log "zygote_next: pid ${zn_old:-?} -> ${zn:-?}, $(getprop init.svc.zygote_next), server_ready=$(getprop zygote.zygote_next.server_ready)"
  fi
  setprop ctl.restart zygote
  n=600; until p=$(pidof system_server) && [ -n "$p" ] && [ "$p" != "$old" ] && pm path android >/dev/null 2>&1; do
    n=$((n-1)); [ $n = 0 ] && fail "framework did not come back"; sleep 0.25; done
  # Back is when the screen is: SurfaceFlinger starts the boot animation again when system_server dies (and sets
  # service.bootanim.exit to 0), and the window manager ends it once the lock screen can show. That, for up to 20 s
  # more, where a fixed 10 s used to follow.
  log "framework up (the package manager answers); waiting for the screen"
  # The restart parsed the bound APKs and cached the result in package_cache, under the stock app's name
  # and newer than the stock file. After a reboot (binds gone) Android would keep using that parse for
  # the stock app, and the app crashes looking for the other build's resources. Drop those entries so
  # the next boot parses the stock app again. (The package manager's scan is through once it answers.)
  for a in $(awk '$2 ~ /\.apk$/ {print $2}' /proc/mounts | sort -u); do
    n=${a%/*}; n=${n##*/}; rm -f /data/system/package_cache/*/$n-[0-9]*
  done
  [ -n "${RF_UP:-}" ] && $RF_UP   # the caller's work that needs the framework and not the screen, while it comes back
  n=100; until [ "$(getprop service.bootanim.exit)" = 1 ] && [ "$(getprop init.svc.bootanim)" != running ]; do
    n=$((n-1)); [ $n = 0 ] && break; sleep 0.2; done
  log "framework back"
}

# ---------- Why a tweak can't run on this phone, and whether it's on (probe, apply log) ----------
mod_ver() { if [ $MODULE = 1 ]; then grep -m1 '^version=' $D/module.prop | cut -d= -f2; else echo "script (install.sh)"; fi; }
# Which code is which goes by this file's MD5, not by module.prop's version (#120): stock KernelSU's "module install"
# writes the new module to /data/adb/modules_update/<id> and updates only module.prop here, so until a full restart
# module.prop names the new version while this file, and every apply, is still the old one (seen on the S918W,
# KernelSU LKM). KernelSU Next swaps the whole folder at once. The MD5 also tells two builds of one version apart.
code_id() { md5 $D/tweaks.sh; }
# update_ver: the version KernelSU has installed that this boot can't run yet (empty if none). An apply can't load it.
update_ver() {
  [ $MODULE = 1 ] || return 0
  uv_d=/data/adb/modules_update/$(grep -m1 '^id=' $D/module.prop | cut -d= -f2)
  [ -f $uv_d/tweaks.sh ] && [ "$(md5 $uv_d/tweaks.sh)" != "$(code_id)" ] || return 0
  uv_v=$(grep -m1 '^version=' $uv_d/module.prop 2>/dev/null | cut -d= -f2); echo "${uv_v:-a new version}"
}
# applied_old: this boot's tweaks were applied by other code than this file. A soft reboot after an update runs no
# apply (service.sh runs at a full boot only), so the old apply stays in effect. An apply by a version from before
# this check wrote no applied.id: that counts as other code too.
applied_old() { [ $MODULE = 1 ] && [ -e /dev/s23tweaks_applied ] && [ "$(cat $V/applied.id 2>/dev/null)" != "$(code_id)" ]; }
phone_facts() {
  model=$(getprop ro.product.model); build=$(getprop ro.build.PDA); csc=$(getprop ro.csc.sales_code)
  PDA=$build; : "${KREL:=$(uname -r)}"
  gms=$(gms_code)
  lcv=$(lc_installed)
}
# real_ident: rmodel/rcsc = the phone's own model and sales code, for what the module page and status show. While
# india's identity is on, ro.product.model and ro.csc.sales_code read SM-S918B / INS (resetprop), so they come
# from what india_identity kept, or else from properties it never changes: the carrier config version
# (SAOMC_SM-S918W_OYV_XAC_17_0003) and the carrier folder in mdc.system.path. Callers run phone_facts first.
real_ident() {
  rmodel=$model; rcsc=$csc
  [ -e $V/india_identity ] && [ "$model" = $IN_MODEL ] || return 0
  ri_m=$(sed -n 's/^model=//p' $V/india_identity 2>/dev/null); ri_c=$(sed -n 's/^csc=//p' $V/india_identity 2>/dev/null)
  [ -n "$ri_m" ] && [ "$ri_m" != $IN_MODEL ] || ri_m=$(getprop mdc.omc.config_version | sed -n 's/^SAOMC_\(SM-[A-Z0-9]*\)_.*/\1/p')
  [ -n "$ri_c" ] && [ "$ri_c" != INS ] || ri_c=$(getprop mdc.system.path | sed -n 's|.*/carriers/\([A-Z0-9]*\)/.*|\1|p')
  [ -n "$ri_m" ] && rmodel=$ri_m; [ -n "$ri_c" ] && rcsc=$ri_c
  return 0
}
# gms_code: Play services' versionCode. From the package list snap_take read (probe, status); otherwise one
# "pm list" line, the name matched whole (the filter also lists com.google.android.gms.* packages). It used to
# be a full "dumpsys package" (thousands of lines) for this one number; that stays as the fallback when pm
# gives nothing, so the number, and the marks kept by it (gms_key, wr_key), are the same as before.
gms_code() {
  gc_v=""
  [ -n "$PKGS" ] && gc_v=$(pkg_code com.google.android.gms)
  [ -n "$gc_v" ] || gc_v=$(pm list packages --show-versioncode --user 0 com.google.android.gms 2>/dev/null |
    sed -n 's/^package:com\.google\.android\.gms versionCode:\([0-9][0-9]*\).*/\1/p' | head -n 1)
  [ -n "$gc_v" ] || gc_v=$(dumpsys package com.google.android.gms 2>/dev/null | grep -m1 -oE 'versionCode=[0-9]+' | cut -d= -f2)
  echo "$gc_v"
}
# why_not TWEAK: print why it can't run on this phone (nothing if it can). Needs phone_facts.
why_not() {
  case "$model" in SM-S918*|SC-52D) ;; *) echo "this is for the Galaxy S23 Ultra (SM-S918*), not $model"; return ;; esac
  custom_why_not "$1" && return
  case $1 in
    airdrop|wifi7)
      if ! kernel_supported; then
        # #133: on a listed firmware, only the kernel can be the reason (a custom kernel)
        case " $AIRDROP_FW " in
          *" $build "*) echo "this kernel ($KREL) isn't Samsung's stock kernel for $build; for a custom kernel, touch $V/allow-any-kernel (untested)" ;;
          *) echo "needs firmware $(echo $AIRDROP_FW | sed 's/ /, /g') (this phone runs $build)" ;;
        esac; return
      fi
      # #142: on S9180ZHS8GZK4 the S24 supplicant connects but traffic barely flows (DNS fails, pages stall) on 2.4 and 5 GHz
      if [ $1 = wifi7 ] && [ "$build" = S9180ZHS8GZK4 ]; then
        echo "the S24 Wi-Fi 7 supplicant leaves Wi-Fi without a working connection on $build (#142); AirDrop works without it"; return
      fi
      if ! kernel_stock && ! cfg80211_stock; then
        echo "this kernel ships its own Wi-Fi stack (cfg80211.ko built for $(cfg80211_vermagic | grep . || echo "an unknown kernel"), not $AIRDROP_KBASE*), which the S24 Wi-Fi driver can't register with; the 6 GHz hotspot still works"; return
      fi
      [ "${gms:-0}" -ge $GMS_MIN ] || echo "needs Google Play services 26.11 or newer" ;;
    callrec|india)
      [ -f "$CSCF" ] || { echo "can't find this phone's carrier config (mdc.system.path is '$CSYS')"; return; }
      if [ $1 = india ]; then
        [ "$SC" = INS ] && [ ! -e $V/india_identity ] && { echo "this phone's sales code is INS already"; return; }
        [ "$(getprop ro.build.version.oneui | cut -c1)" = 9 ] || echo "needs One UI 9 (the INS files come from One UI 9 firmware)"
      else
        [ -f $OMCDEC ] || echo "files/omcdec is missing"
      fi ;;
    battery)
      for f in $BATT_EFS; do [ -f /efs/FactoryApp/$f ] || { echo "this phone has no $f in /efs/FactoryApp"; return; }; done ;;
    colortone)
      [ -n "$(ead_row)" ] || echo "needs firmware $(ead_builds) (it patches that build's Settings app; this phone runs $build)" ;;
    hotspot6g) [ -x /data/adb/ksu/bin/resetprop ] || echo "needs KernelSU's resetprop" ;;
    applehotspot)
      [ -x /data/adb/ksu/bin/resetprop ] || { echo "needs KernelSU's resetprop"; return; }
      grep -q "$AH_PROP" $AH_HOSTAPD 2>/dev/null || echo "this firmware's hostapd doesn't take its vendor elements from $AH_PROP" ;;
    weather)
      pkg_has $WX_LIVE || { echo "this phone has no Samsung live wallpaper app ($WX_LIVE)"; return; }
      pkg_has com.samsung.android.app.dressroom || echo "this phone has no Wallpaper and style app (DressRoom)" ;;
    camerahdr) grep -q "<SEC_FLOATING_FEATURE_$CH_KEY>[^<]" $FF 2>/dev/null || echo "this firmware has no $CH_KEY camera setting to add the HDR steps to" ;;
    videosoftening|afcontrol|aelimit|photoopts) ff_ok || echo "this firmware's $FF can't be edited" ;;
    tenbit) [ -f $TB_LIB ] || echo "this phone has no $TB_LIB" ;;
    aptxhd) aptxhd_why ;;
    wearretry) [ -x $AIR/sqlite3 ] || echo "needs the AirDrop download (its sqlite3 sets the flag): pick AirDrop, apply, then pick this" ;;
    # an older version's patched SystemUI still mounted (an upgrade before a reboot) hides the stock md5; it was
    # built for this phone's stock SystemUI and rows are only ever added, so it counts; cw_apply swaps it
    chargewatts|wifi7icon) [ -n "$(cw_row)" ] || cw_ours $SYSUI || echo "this phone's SystemUI (md5 $(md5 $SYSUI)) isn't one a patch was made from, checked by MD5 (so far $(echo "$CW_ROWS" | awk '$1 == "systemui" {print $5}' | tr '\n' ',' | sed 's/,$//; s/,/, /g')'s); tools/chargewatts/build.sh can make one" ;;
    hideksu)
      set -- $(hks_row); m=$(md5 $KSUJAR)
      # Our own bind (an older version's patched jar, or a test build) hides the stock md5; hideksu_apply takes it
      # off and checks the stock jar under it before binding, as cw_ours does for SystemUI
      { [ -n "$1" ] && { [ "$m" = $1 ] || bound $KSUJAR; }; } || hks_ours ||
        { echo "this phone's /system/framework/services.jar (md5 $m) isn't one a patch was made from ($(echo "$HIDEKSU_JARS" | cut -d' ' -f3- | tr '\n' ',' | sed 's/,$//; s/,/, /g')); tools/hideksupatch.sh can make one"; return; }
      pkg_has me.weishu.kernelsu || echo "the KernelSU manager (me.weishu.kernelsu) isn't installed, so there's nothing to hide" ;;
    hdr2023) for f in $H23_LIBS; do [ -f /system/lib64/$f ] || { echo "this phone has no /system/lib64/$f to replace"; return; }; done ;;
    logvideo|camextras|wideflash|prowbtint|zoomrocker|slowmoaf|extstorage|anamorphic|uhd60lenses) cf_ok || echo "this firmware's $CF can't be edited" ;;
    camlab)
      cf_ok || { echo "this firmware's $CF can't be edited"; return; }
      [ -n "$(camlab_lines)" ] || echo "every camlab switch is listed in $CAMLAB_SKIP" ;;
    profps) cf_ok || echo "this firmware's $CF can't be edited" ;;
    galaxyai)
      for p in $GAI_APPS; do [ -f /system/$p/${p#*/}.apk ] || { echo "this phone has no /system/$p/${p#*/}.apk to replace"; return; }; done ;;
    highlights)
      # Before the first unlock after a boot Android lists only services that run while storage is locked, and
      # intellivoiceservice's isn't one, so the boot apply can't see it: go by whether the last apply turned it on
      if [ "$(getprop sys.user.0.ce_available)" != true ]; then
        [ -f $NH_UNDO ] || echo "storage is locked until the first unlock, so the on-device summarization service can't be checked yet; apply again after unlocking"
        return
      fi
      cmd package query-services -a android.intellivoiceservice.SummarizationService 2>/dev/null | grep -q SummarizationService ||
        echo "this phone has no on-device summarization service (com.samsung.android.intellivoiceservice)" ;;
    settingssearch) [ -f /system/$SSI/SecSettingsIntelligence.apk ] || echo "this phone has no /system/$SSI to replace" ;;
    rambler) pkg_has $GB_PKG || echo "Gboard (com.google.android.inputmethod.latin) isn't installed" ;;
    nronly)
      [ -f "$CCF" ] || { echo "can't find this phone's customer_carrier_feature.json (mdc.system.path is '$CSYS')"; return; }
      [ -f $OMCDEC ] || { echo "files/omcdec is missing"; return; }
      pkg_has com.samsung.android.app.telephonyui || echo "this phone has no Samsung TelephonyUI (Mobile networks settings)" ;;
    natroam)
      [ -d $CC_DIR ] || { echo "can't find the Phone app's carrier config folder"; return; }
      [ -n "$(natroam_files)" ] || echo "needs an Indian SIM (Airtel, Jio, Vi, BSNL)" ;;
    dual5g)
      [ -x $EFST ] || { echo "files/efstool is missing"; return; }
      [ -x /vendor/bin/diag_socket_log ] || { echo "this firmware has no /vendor/bin/diag_socket_log to reach the modem with"; return; }
      [ "$(getprop persist.radio.multisim.config)" = dsds ] || echo "needs a dual-SIM phone in dual standby (DSDS) mode" ;;
    nowbriefnews) pkg_has $NB_PKG || echo "this phone has no Now Brief ($NB_PKG)" ;;
    usbncm)
      [ -e $UN_FN/ifname ] || { echo "this phone's USB gadget has no NCM function ($UN_FN)"; return; }
      grep -qs 'sys.usb.config=ncm' /vendor/etc/init/hw/*.rc /vendor/etc/init/*.rc ||
        { echo "this firmware's USB init scripts don't set up an NCM gadget (sys.usb.config=ncm)"; return; }
      [ -n "$(un_tether)" ] || echo "this phone's Tethering module can't do USB tethering over NCM (no tether_force_usb_functions)" ;;
    nosecure)
      [ -x /data/adb/ksu/bin/resetprop ] || { echo "needs KernelSU's resetprop"; return; }
      nsec_known || echo "this firmware's window manager has no disable_secure_windows switch" ;;
    lmkfix) grep -qs ro.lmk.swap_compression_ratio /system/bin/lmkd || echo "this phone's lmkd has no swap_compression_ratio setting"
            [ -x /data/adb/ksu/bin/resetprop ] || echo "needs KernelSU's resetprop" ;;
    wifilog) wl_known || echo "this firmware has no $WL_SVC service (Qualcomm's Wi-Fi debug logger)" ;;
    uiprotect) up_known || echo "this kernel has no cgroup v2 memory controller"
               [ -d $UP_CG/apps ] && [ -d $UP_CG/system ] || echo "Android here doesn't keep apps in $UP_CG/apps and $UP_CG/system" ;;
    aa60)
      pkg_has $AA_PKG || { echo "Android Auto ($AA_PKG) isn't installed"; return; }
      aa_known || echo "this firmware's display service has no refresh-rate tokens (Samsung's RefreshRateMinLimitToken)" ;;
    aaextras) pkg_has $AA_PKG || echo "Android Auto ($AA_PKG) isn't installed" ;;
    aanewui)
      pkg_has $AA_PKG || { echo "Android Auto ($AA_PKG) isn't installed"; return; }
      [ -x $AIR/sqlite3 ] || echo "needs the AirDrop download (its sqlite3 sets the flags): pick AirDrop, apply, then pick this" ;;
    callscreen)
      [ "${lcv:-0}" -ge 400000000 ] 2>/dev/null || cs_room ||
        echo "needs about 7 GB free on the phone for its 3.1 GB download" ;;
  esac
}
# is_on TWEAK: is it in effect right now?
# ---------- quick apply ----------
# Every apply makes the phone match all the picks, and each step checks its part live. A few of those checks are
# slow: reading AirDrop's allowlist out of Play services' core config, Wi-Fi switched on just to see which supplicant
# runs, the modem file dual5g reads. They used to run again when only another tweak changed. A quick apply skips
# them for a tweak that is unchanged since the last apply of this boot that finished, and passed its checks then
# (that apply may itself have been a quick one: the skipped part then ran at an earlier apply). Everything else runs as in any apply: every mount, every undo, the shared files built again
# and compared, the framework restart decided the same way. Each skip still looks at what it can see cheaply,
# and makes the full check when that isn't right.
# The apply is full (quick_plan keeps nothing) at boot, when asked for ("start <tweaks> full": Apply again on the
# module page, the action button, install.sh), with the same picks as last time, after a module update, and when
# an apply ran in between that kept no record (an older version's: more "applying:" lines than the record counts).
# The record ($QK) is in /dev, so a reboot clears it; every apply deletes it first and writes it again only at its
# end, so an apply that stopped leaves none.
QK=/dev/s23tweaks_quick
QGATED="airdrop wifi7 dual5g"   # the tweaks whose slow checks a quick apply can skip
QDEPS="wifi7:airdrop"   # tweak:what it builds on (a change to the second checks the first again)
qk_key() { echo "$(mod_ver) $(md5 $D/tweaks.sh)"; }
qk_in() { case " $2 " in *" $1 "*) return 0 ;; esac; return 1; }   # qk_in WORD "LIST"
qk_get() { echo "$QK_PREV" | sed -n "s/^$1 //p"; }                 # a line of the last apply's record
quick() { qk_in "$1" "${QKEEP:-}"; }                               # quick TWEAK: its slow checks can be skipped
qk_ok() { QOK="${QOK:-} $1"; }                                     # qk_ok TWEAK: its slow checks passed now
quick_plan() {   # sets QKEEP; needs picks, TWEAKS (has), gms, QK_PREV, QK_HIST, PF_NEW
  QKEEP=""
  [ -z "${QFULL:-}" ] && [ "${S23T_BOOT:-0}" != 1 ] && [ -n "${QK_PREV:-}" ] &&
    [ "$(qk_get key)" = "$(qk_key)" ] && [ "$(qk_get hist)" = "${QK_HIST:-}" ] || return 0
  qp_last=$(qk_get picks); qp_chg=""
  qp_add() { qk_in $1 "$qp_chg" || qp_chg="$qp_chg $1"; }
  for qp_x in $picks $qp_last; do qk_in $qp_x "$picks" && qk_in $qp_x "$qp_last" || qp_add $qp_x; done
  [ -n "$qp_chg" ] || return 0   # the same picks: Apply again, which checks everything
  for qp_x in ${PF_NEW:-}; do qp_add $qp_x; done   # downloaded again in this apply
  [ "$(qk_get gms)" = "${gms:-0}" ] || qp_add airdrop   # Play services was updated
  for qp_x in $QDEPS; do qk_in ${qp_x#*:} "$qp_chg" && qp_add ${qp_x%%:*}; done
  qp_ok=$(qk_get ok)
  for qp_x in $QGATED; do has $qp_x && qk_in $qp_x "$qp_ok" && ! qk_in $qp_x "$qp_chg" && QKEEP="$QKEEP $qp_x"; done
  [ -z "$QKEEP" ] || log "quick apply (changed since the last apply in this boot:$qp_chg): slow checks that passed then are skipped where nothing needs them, for$QKEEP; Apply again makes them all"
  return 0
}
qk_save() {   # at the end of an apply that finished: what the next one compares with
  qs_ok=""; for qp_x in ${QOK:-}; do qk_in $qp_x "$on" && ! qk_in $qp_x "$qs_ok" && qs_ok="$qs_ok $qp_x"; done
  { echo "key $(qk_key)"; echo "hist $rk_n"; echo "gms ${gms:-0}"; echo "picks $picks"; echo "ok$qs_ok"; echo "allow ${QK_ALLOW:-}"; } > $QK.new 2>/dev/null &&
    mv -f $QK.new $QK
}
is_on() {
  custom_is_on "$1" && return 0
  case $1 in
    airdrop) [ -d /sys/module/wonder ] && bound /system_ext/bin ;;
    battery) mounted /sys/class/power_supply tmpfs ;;
    features) bound $FF && grep -q SETTINGS_SUPPORT_AUTO_POWER_ON_OFF $FF 2>/dev/null ;;
    india) bound $CSCF && grep -q '<SalesCode>INS<' $CSCF 2>/dev/null ;;
    callrec) bound $CSCF && grep -q 'ConfigRecording>RecordingAllowed<' $CSCF 2>/dev/null ;;
    hotspot6g) h6_offered ;;
    applehotspot) ah_on ;;
    wifi7) bound $WPAS && bound $INI ;;
    display) bound $FF && grep -q "<SEC_FLOATING_FEATURE_LCD_CONFIG_AOD_FULLSCREEN>1<" $FF 2>/dev/null ;;
    logvideo) bound $CF && grep -q 'name="SUPPORT_LOG_VIDEO" value="true"' $CF 2>/dev/null ;;
    camextras) bound $CF && grep -q 'name="SUPPORT_SUPER_STEADY_HORIZONTAL_LOCK" value="true"' $CF 2>/dev/null ;;
    wideflash) bound $CF && grep -q 'name="SUPPORT_FLASH_IN_WIDE_LENS" value="true"' $CF 2>/dev/null ;;
    prowbtint) bound $CF && grep -q 'name="SUPPORT_PRO_WHITE_BALANCE_TINT" value="true"' $CF 2>/dev/null ;;
    zoomrocker) bound $CF && grep -q 'name="SUPPORT_VIDEO_MODE_ZOOM_ROCKER" value="true"' $CF 2>/dev/null ;;
    camlab) bound $CF && [ -n "$(camlab_on)" ] ;;
    videosoftening) grep -q '<SEC_FLOATING_FEATURE_CAMERA_SUPPORT_VIDEO_SOFTENING>TRUE<' $FF 2>/dev/null ;;
    photoopts) grep -q '<SEC_FLOATING_FEATURE_CAMERA_SUPPORT_MOTIONPHOTO_AUTO_TRIM_MODE>TRUE<' $FF 2>/dev/null && { ! grep -q 'DOCUMENTSCAN_SOLUTIONS' $FF 2>/dev/null || grep -q 'COLOR_ENHANCE' $FF 2>/dev/null; } ;;
    afcontrol) grep -q '<SEC_FLOATING_FEATURE_CAMERA_SUPPORT_AFSPEED>TRUE<' $FF 2>/dev/null && grep -q '<SEC_FLOATING_FEATURE_CAMERA_SUPPORT_AFSENSITIVITY>TRUE<' $FF 2>/dev/null ;;
    aelimit) grep -q '<SEC_FLOATING_FEATURE_CAMERA_SUPPORT_AUTO_EXPOSURE_LIMIT>TRUE<' $FF 2>/dev/null ;;
    slowmoaf) bound $CF && grep -q 'name="SUPPORT_SLOW_MOTION_AF_DURING_RECORDING" value="true"' $CF 2>/dev/null && grep -q '<SEC_FLOATING_FEATURE_CAMERA_SUPPORT_AF_DURING_SLOWMOTION_RECORDING>TRUE<' $FF 2>/dev/null ;;
    extstorage) bound $CF && grep -q 'BACK_CAMCORDER_RESOLUTION_FEATURE_MAP_3840X2160_60FPS.*external-storage-support="true"' $CF 2>/dev/null ;;
    anamorphic) bound $CF && grep -q 'name="SUPPORT_CAMERA_ASSISTANT_ANAMORPHIC_LENS" value="true"' $CF 2>/dev/null ;;
    profps) bound $CF &&
      grep -q 'name="BACK_CAMCORDER_RESOLUTION_FEATURE_MAP_3840X2160_25FPS" value="true"' $CF 2>/dev/null &&
      grep -q 'name="BACK_CAMCORDER_RESOLUTION_FEATURE_MAP_3840X2160_120FPS".*slow_motion' $CF 2>/dev/null &&
      # when the Camera APK is one the patch knows and active, 24 fps needs the patched copy bound
      # too; an unknown APK (or a Galaxy Store update) leaves the XML rates on and only those two off
      { set -- $(cam24_row)
        if [ -n "$1" ] && pkg_at com.sec.android.app.camera $CAM_APK; then
          bound $CAM_APK && grep -q 'name="BACK_CAMCORDER_RESOLUTION_FEATURE_MAP_3840X2160_24FPS".*supported-mode="[^"]*video' $CF 2>/dev/null
        else true; fi; } ;;
    uhd60lenses) bound $CF && grep -q 'name="BACK_CAMCORDER_RESOLUTION_FEATURE_MAP_3840X2160_60FPS".*seamless-zoom-support="true"' $CF 2>/dev/null ;;
    autoframe) grep -q "<SEC_FLOATING_FEATURE_CAMERA_CONFIG_AUTOFRAMING>uhd<" $FF 2>/dev/null ;;
    bargein) grep -q "<SEC_FLOATING_FEATURE_BIXBY_CONFIG_BARGEIN_PARAM_MODE>2<" $FF 2>/dev/null ;;
    # before the first unlock their files can't be read: go by the mark the last apply left (see wr_set, rambler_apply)
    wearretry) if [ "$(getprop sys.user.0.ce_available)" != true ] && [ ! -f $WR_SNAP ]; then [ -f $WR_MARK ]; else wr_live; fi ;;
    weather) grep -q "<SEC_FLOATING_FEATURE_$WX_KEY>[^<]*GENWEATHER" $FF 2>/dev/null && pkg_has $WX_PKG && ! wx_live_off ;;
    settingssearch) bound /system/$SSI/SecSettingsIntelligence.apk ;;
    callscreen) [ "$(lc_installed)" -ge 400000000 ] 2>/dev/null ;;
    nowbriefnews) sn_ok && ! nb_gated ;;
    vulkan) [ "$(getprop debug.hwui.renderer)" = skiavk ] ;;
    camerahdr) grep -q 'mfhdr.arcsoft.v4' $FF 2>/dev/null && [ -f /system/lib64/liblow_light_hdr.arcsoft.so ] ;;
    audioeraser) [ -f /system/etc/fastScanner.tflite ] ;;
    hdr2023) bound /system/lib64/libae_bracket_hdr.arcsoft.so && bound /system/lib64/libhybrid_high_dynamic_range.arcsoft.so ;;
    # only a bind can put a patched Settings there, so without one there's nothing to hash
    colortone) bound $SETTINGS || return 1; sm=$(md5 $SETTINGS); set -- $(ead_row); [ "$sm" = "${3:-none}" ] || [ "$sm" = "$(nh_row | cut -d' ' -f5)" ] ;;
    tenbit) bound $TB_LIB && [ "$(md5 $TB_LIB)" = "$(md5 $V/tenbit.so)" ] ;;
    aptxhd) aptxhd_is_on ;;
    galaxyai) bound /system/priv-app/SamsungSmartSuggestions/SamsungSmartSuggestions.apk ;;
    highlights) nh_on && bound $FF && grep -q '<SEC_FLOATING_FEATURE_GENAI_CONFIG_LLM_VERSION>0\.[7-9][0-9]' $FF 2>/dev/null ;;
    hideksu) hideksu_on ;;
    chargewatts) cw_on ;;
    wifi7icon) w7icon_on ;;
    dual5g) [ -f $D5G/applied ] ;;
    nronly) nr_ours ;;
    natroam) natroam_on ;;
    rambler) if [ "$(getprop sys.user.0.ce_available)" != true ] && [ ! -d $GB_PREFS ]; then [ -e $RB_UNDO ] || [ -e $RB_UNDO.absent ]; else rambler_on; fi ;;
    usbncm) un_on ;;
    lmkfix) lmk_on ;;
    nosecure) nsec_on ;;
    netspeed) ns_on ;;
    wifilog) wl_on ;;
    uiprotect) up_on ;;
    aa60) aa_on ;;
    aaextras) ae_on || ae_old_running ;;
    aanewui) if [ "$(getprop sys.user.0.ce_available)" != true ]; then [ -f $AN_MARK ]; else an_on; fi ;;
    *) return 1 ;;
  esac
}
STAYS_TILL_REBOOT="$STAYS_TILL_REBOOT vulkangpu"
TWEAK_IDS="$TWEAK_IDS perfboost deepdoze debloat extrafeatures extracam vulkangpu"
find_resetprop() {
  for rp in /data/adb/ksu/bin/resetprop /data/adb/magisk/resetprop "$(command -v resetprop 2>/dev/null)"; do
    [ -n "$rp" ] && [ -x "$rp" ] && { printf '%s\n' "$rp"; return 0; }
  done
  return 1
}
custom_why_not() {
  case $1 in
    perfboost) [ -f $PBC ] || echo "this phone has no $PBC"; return 0 ;;
    vulkangpu) find_resetprop >/dev/null || echo "needs resetprop"; return 0 ;;
    *) return 1 ;;
  esac
}
custom_is_on() {
  case $1 in
    perfboost) bound $PBC ;;
    deepdoze) [ -e $V/battery_doze ] ;;
    debloat) [ -f $V/features_disabled_pkgs ] ;;
    extrafeatures) bound $FF && grep -q SYSTEM_SUPPORT_ENHANCED_PROCESSING $FF 2>/dev/null ;;
    extracam) bound $FF && grep -q CAMERA_SUPPORT_AFSMARTTRACKING $FF 2>/dev/null ;;
    vulkangpu) [ "$(getprop ro.zygote.disable_gl_preload)" = 1 ] ;;
    *) return 1 ;;
  esac
}

# dead_daemons: the helper daemons that should be running and aren't, as JSON strings ("loop","guard"); nothing
# when all is well. One ps listing serves all of them. hidemnt goes with hideksu, and loop, guard and moseyheal
# with airdrop: wanted while the tweak is among the saved picks and in effect. The recorder is wanted once one
# has started in this boot (its lock in /dev), unless it's turned off. While an apply runs nothing is
# reported: it stops and starts them itself.
dead_daemons() {
  lock_alive && return 0
  dd_ps=$(ps -A -o ARGS 2>/dev/null); [ -n "$dd_ps" ] || return 0
  dd_picks=" $(migrate_choices "$(cat $V/choices 2>/dev/null)") "; dd_o=""
  dd_miss() { case "$dd_ps" in *"$1"*) ;; *) dd_o="$dd_o${dd_o:+,}\"$2\"" ;; esac; }
  case "$dd_picks" in *" hideksu "*) hideksu_on && dd_miss "hidemnt daemon" hidemnt ;; esac
  case "$dd_picks" in *" airdrop "*) is_on airdrop && for dd_n in loop guard moseyheal; do dd_miss "tweaks.sh $dd_n" $dd_n; done ;; esac
  case "$dd_picks" in *" applehotspot "*) dd_miss "tweaks.sh hotspotie" hotspotie ;; esac
  case "$dd_picks" in *" uiprotect "*) up_ctl_on && dd_miss "tweaks.sh uiwatch" uiwatch ;; esac
  case "$dd_picks" in *" aa60 "*) pkg_has $AA_PKG && aa_known && dd_miss "tweaks.sh aawatch" aawatch ;; esac
  case "$dd_picks" in *" aaextras "*) pkg_has $AA_PKG && dd_miss "tweaks.sh aaxwatch" aaxwatch ;; esac
  [ -d $REC_LOCK ] && ! rec_off && dd_miss "tweaks.sh recorder" recorder
  printf '%s' "$dd_o"
}

# probe, status and report go by the mounts, and apply makes those in init's mount namespace. A root shell that
# came from an app (a terminal app, another WebUI host) can sit in that app's namespace, where hideksu's daemon
# has taken the module's mounts away: every tweak that is a mount would read as off. So these three run in
# init's namespace: entered once (S23T_NS marks it), and only when it isn't this shell's own and nsenter gets
# there. Otherwise they run where they are, as before.
case "$1" in probe|status|report)
  if [ -z "${S23T_NS:-}" ]; then
    ns_me=$(readlink /proc/$$/ns/mnt 2>/dev/null); ns_init=$(readlink /proc/1/ns/mnt 2>/dev/null)
    if [ -n "$ns_me" ] && [ -n "$ns_init" ] && [ "$ns_me" != "$ns_init" ] && ( nsenter -t 1 -m -- true ) >/dev/null 2>&1; then
      S23T_NS=1; export S23T_NS; exec nsenter -t 1 -m -- sh "$D/${0##*/}" "$@"
    fi
  fi ;;
esac

case "$1" in
apply)
  [ "$(id -u)" = 0 ] || { echo "needs root" >&2; exit 1; }
  to_root_cgroup
  if [ "${S23T_LOCKED:-0}" = 1 ] && [ -d $APPLY_LOCK ]; then echo $$ > $APPLY_LOCK/pid   # handed over by start
  else take_lock || { echo "another apply is already running (see $L)" >&2; exit 3; }; fi
  trap apply_exit EXIT
  # The framework restart's account (see RST_OWED), before this apply's first log line. An apply earlier in this
  # boot that kept none (an older version's) may have stopped between a mount and the restart: that counts as
  # owed, as does india's mobile network restart. $RST_KEPT holds how many "applying:" lines of this boot's
  # history are accounted for; every apply of every version writes one. More of them than that is an apply that
  # kept no account, whether it ran before this version's first apply of the boot or between two of them (an
  # older install.sh run from a computer). Without the count: its end mark, or any such line at all.
  restart=0; rst_was=0; QFULL=""; [ "${3:-}" = full ] && QFULL=1
  rk_n=$(grep -c '^[0-9.]* applying:' $HIST 2>/dev/null); rk_n=${rk_n:-0}; rk_k=$(cat $RST_KEPT 2>/dev/null)
  case "$rk_k" in
    ''|*[!0-9]*) [ -e /dev/s23tweaks_applied ] || [ "$rk_n" -gt 0 ] ;;
    *) [ "$rk_n" -gt "$rk_k" ] ;;
  esac && { owe "an apply earlier in this boot kept no account of the restart"; : > $RIL_OWED; }
  echo "$rk_n" > $RST_KEPT
  QK_PREV=$(cat $QK 2>/dev/null); QK_HIST=$rk_n; rm -f $QK   # the last apply's record (quick_plan); this one writes its own at the end
  [ -e $REMOVED ] && { : > $L; fail "$REMOVED_MSG"; }
  rec_start
  picks=$(migrate_choices "$2")
  TWEAKS=" $picks "; : > $L
  [ "$picks" = "$2" ] || log "choices: cam24fps and slowmo4k120 are part of profps now; applying profps"
  log "applying:$TWEAKS"
  rk_n=$(grep -c '^[0-9.]* applying:' $HIST 2>/dev/null) && echo "$rk_n" > $RST_KEPT   # this apply's own line is accounted for
  [ -n "$picks" ] || log "nothing picked: what an apply can undo is undone; what's mounted stays until a reboot"
  # A saved pick this version doesn't have (the module went back to an older version): the apply at boot leaves
  # it out and takes it off the saved picks. It used to stop there, at every boot, with none of the others
  # applied. An apply someone starts still stops at it.
  pk_ok=""
  for x in $picks; do case " $TWEAK_IDS " in
    *" $x "*) pk_ok="$pk_ok${pk_ok:+ }$x" ;;
    *) [ "${S23T_BOOT:-0}" = 1 ] || fail "unknown tweak: $x"
       log "$x: skipped: this version has no tweak of that name; taken off the saved picks" ;;
  esac; done
  picks=$pk_ok; TWEAKS=" $picks "
  echo "$picks" > $V/choices; sync
  has wifi7 && ! has airdrop && fail "wifi7 needs airdrop (the S24 Wi-Fi driver)"
  pkgs_take   # one package list for phone_facts, why_not and payload_fetch (see pkgs_take); dropped before the first step
  phone_facts; real_ident; keep=""
  # aa60 is on by default (the installer adds it to the saved picks). An apply someone started without it, on a phone
  # that can take it, turns it off for good: the installer leaves it out from then on, until an apply picks it again.
  if [ "${S23T_BOOT:-0}" != 1 ]; then
    if has aa60; then rm -f $AA_OPTOUT
    elif [ -z "$(why_not aa60)" ]; then : > $AA_OPTOUT; fi
  fi
  log "module $(mod_ver) on $rmodel $build ($rcsc), Android $(getprop ro.build.version.release), kernel $KREL"
  uv=$(update_ver); [ -n "$uv" ] && log "update: $uv is installed but runs only after a full restart (not a soft reboot); this apply runs the old code"
  # every pick's why_not in one subshell ("@<tweak>" then its reason, if any): a subshell each was ~1 s of forks
  # (the camera and flag files' checks once for all of them, not once per tweak: cf_ok and ff_ok go by CF_OK/FF_OK)
  if cf_ok; then CF_OK=1; else CF_OK=0; fi; if ff_ok; then FF_OK=1; else FF_OK=0; fi
  wn_all=$(for x in $picks; do echo "@$x"; why_not $x; done)
  CF_OK=""; FF_OK=""
  wn_x=""; wn_w=""
  while IFS= read -r wn_l; do
    case "$wn_l" in
      @*) [ -n "$wn_x" ] && { if [ -n "$wn_w" ]; then log "$wn_x: skipped: $wn_w"; else keep="$keep $wn_x"; fi; }
          wn_x=${wn_l#@}; wn_w="" ;;
      *) wn_w="$wn_w${wn_w:+ }$wn_l" ;;
    esac
  done <<WN_EOF
$wn_all
@
WN_EOF
  TWEAKS=" $keep "
  # dual5g's read of the modem file, the slowest step of a same-picks apply, starts here (see d5g_prefetch). A quick
  # apply that doesn't read it (modem_job) leaves the copy unused; the next prefetch drops it.
  has dual5g && d5g_prefetch
  if has wifi7 && ! has airdrop; then
    keep=$(echo "$keep" | sed 's/ wifi7//g; s/^wifi7 //; s/^wifi7$//')
    TWEAKS=" $keep "
    log "wifi7: skipped: needs airdrop (the S24 Wi-Fi driver)"
  fi
  # what an apply doesn't undo (binds, kernel modules, properties) stays until a reboot: say so
  for x in $STAYS_TILL_REBOOT; do
    has $x && continue
    { is_on $x || { [ $x = colortone ] && [ -f /system/priv-app/$EAD/$EAD.apk ]; }; } &&
      log "$x: not picked, but still on from an earlier apply in this boot; a reboot turns it off"
  done
  # an older version's patched SystemUI hides the stock md5 the download is keyed by (either tweak needs that download)
  { has chargewatts || has wifi7icon; } && cw_ours $SYSUI && [ -z "$(cw_row)" ] && umount -l $SYSUI
  [ -f $WIFI_SCAN_WAS ] && scan_back   # a driver swap the phone went down in left Wi-Fi scanning off
  payload_fetch   # before the AirDrop driver swap takes Wi-Fi down
  PKGS=""   # the steps from here on install and check packages as they go
  # Without its download (payload_fetch says why it didn't come) the driver swap would take Wi-Fi down, find no
  # module to load and stop the whole apply: leave airdrop out, and wifi7 with it, and go on with the rest.
  if has airdrop && ! { [ -s $AIR/kiwi_v2.ko ] && [ -s $AIR/mhifix.ko ] && [ -s $AIR/moseyrun ]; }; then
    # A copy still marked as current (a file deleted by hand, or left empty when the phone went down right after
    # the unpack) is never downloaded again, and this would be said at every apply: take the mark off.
    if [ -e $AIR/.sha256 ]; then
      rm -f $AIR/.sha256; log "airdrop: skipped: some of its files are missing or empty; apply again to download them again"
    else log "airdrop: skipped: its files aren't on the phone (the download line above says why); apply again once the phone is online"; fi
    has wifi7 && log "wifi7: skipped: needs airdrop (the S24 Wi-Fi driver)"
    unpick airdrop; unpick wifi7
  fi
  quick_plan   # which slow checks this apply can skip (after the downloads: one that came again is checked again)
  # before the driver swap turns Wi-Fi on: it goes back off after the swap (wifi7_check does it when it runs),
  # unless it was off for a hotspot that the swap stopped (wifi_down)
  has airdrop && { if wifi_off; then WIFI_WAS_OFF=1; elif connected; then WIFI_WAS_CONN=1; fi; }
  # What's mounted where the framework reads its files, before the steps below, to compare after them. Kept from
  # an apply that stopped before it could compare.
  [ -s $RST_SIG ] || fw_sig > $RST_SIG
  # The steps below owe the framework restart themselves, and only when they change something (owe). rst_was
  # marks an apply that would have restarted it before that, for the line that says it wasn't needed.
  has airdrop && airdrop_overlays
  if has india; then
    india_apply && rst_was=1
    # the mobile network restarts when india's files or the identity changed (RIL_OWED, marked before the first
    # change and taken off here), not at every apply. First among the steps, so it has restarted by the time the
    # framework does (ril_settle waits for it if not).
    [ -e $RIL_OWED ] && { RIL_OLD=$(pidof rild | cut -d' ' -f1); setprop ctl.restart ril-daemon; rm -f $RIL_OWED; log "india: mobile network restarting"; }
  elif has callrec; then callrec_apply && rst_was=1; fi
  has india || india_simprompt_on   # restore the carrier-switch prompt we suppressed for india
  # wifi7's supplicant, its library overlay on /vendor/lib64 and the driver's MLO settings: before the driver loads
  # (air_job), so it reads them, and before the camera driver's binds under /vendor/lib64 (cam_job), which have to
  # be on top of that overlay to show (wifi7_bind keeps any that are already there)
  has airdrop && has wifi7 && wifi7_bind
  # The steps that the framework doesn't read when it starts run as jobs next to the ones below that it does: the
  # driver swap and Play services, the camera driver, the modem, app installs (apply_jobs). They are all through
  # before the restart, which is the apply's last step.
  JOBS=""
  has airdrop && { job air air_job; job gms gms_job; }
  { has logvideo || has tenbit || has camextras || has wideflash || [ -f $WF_UNDO ] || bound $LV_LIB || bound $HL_LIB || bound $HA_LIB || bound $HL2_LIB || bound $HA2_LIB; } && job cam cam_job
  { has dual5g || [ -f $D5G/applied ]; } && job modem modem_job
  job apps apps_job
  job net net_job
  payload_apply && rst_was=1   # camerahdr hdr2023 audioeraser colortone galaxyai: before the flag file
  rm -f $R/cw.restart
  if has chargewatts || has wifi7icon || cw_ours $SYSUI; then job cw cw_job
  else rm -f $CW_STEPS $CW_FLAG $W7_FLAG; fi   # neither picked and no bind (a reboot took it off): their files in SystemUI's storage go too
  has battery && { ff_tags="$ff_tags BATTERY_SUPPORT_BSOH_SETTINGS SETTINGS_ENABLE_EU_BATTERY_REGULATORY"; battery_auth; }
  has features && ff_tags="$ff_tags SETTINGS_SUPPORT_AUTO_POWER_ON_OFF AUDIO_SUPPORT_VOIP_SOUND_LOUDER"
  if has perfboost; then perfboost_apply; else perfboost_unbind; fi
  if has extrafeatures; then
    ff_tags="$ff_tags BATTERY_SUPPORT_PASS_THROUGH BATTERY_SUPPORT_WIRELESS_NIGHT_MODE BATTERY_SUPPORT_LONGLIFE_FORCE_CUTOFF SYSTEM_SUPPORT_ENHANCED_PROCESSING COMMON_SUPPORT_HIGH_PERFORMANCE_MODE GRAPHICS_SUPPORT_TOUCH_FAST_RESPONSE LCD_SUPPORT_DOZE_AP_SLEEP SYSTEM_SUPPORT_LOW_HEAT_MODE MMFW_SUPPORT_PHOTOHDR MMFW_SUPPORT_SUPER_HDR_PLZ MMFW_SUPPORT_AI_UPSCALER"
    ff_set SYSTEM_CONFIG_HCM_AI_POWER_SAVING_LEVEL 225
    ff_set COMMON_CONFIG_CMH_SIOP_LEVEL 2
    ff_set CAMERA_DOCUMENTSCAN_SOLUTIONS "AI_DEWARPING,SHADOW_REMOVAL,DEBLUR,OBJECT_REMOVAL,COLOR_ENHANCE,TEXT_REFLECTION_REMOVAL,MOIRE_REMOVAL,DOGEAR_REMOVAL,DEFAULT_COLOR_FILTER,MAGNET"
    ff_set GALLERY_CONFIG_LIVEFOCUS_EFFECT_DUAL_BOKEH "BLUR,EFFECT,BIGBOKEH,PORTRAIT,RELIGHT,REFOCUS,LIGHT360,GENERIC_REFOCUS,GENERIC_REEDIT,LIGHT_MAP"
    ff_set AUDIO_CONFIG_SOUNDALIVE_VERSION "eq_custom,uhq_onoff,karaoke,adapt,spk_stereo,dvfs_20_percent,dolby_game_spk_off,dvfs_max_45_percent,voice_boost"
    ff_set AUDIO_CONFIG_EFFECTS_VIDEOCALL TRUE
    ff_set SAIV_CONFIG_MIDAS "UPSCALE,UPSCALE_PRO,UPSCALE_CAMERA_ZOOM,LOWLIGHT,HDR,DEBLUR,MOIRE,DENOISE_DEBLUR,MULTI_FRAME_DEBLUR,UPSCALE_DEBLUR,PHOTOPOLISH,SHADOW,REFLECTION,UWDC,FLARE,FACERESTORATION"
    ff_set LCD_CONFIG_AOD_REFRESH_RATE 0
    setprop wifi.supplicant_scan_interval 180 2>/dev/null
    setprop profiler.force_disable_err_rpt 1 2>/dev/null
    setprop profiler.force_disable_ulog 1 2>/dev/null
  fi
  if has display; then  # the lock screen wallpaper on Always On Display
    # Not LCD_CONFIG_VIVIDNESS / VIVIDPLUS (the S24's Vividness slider): the S23 panel has no vividness
    # control (the slider writes to a missing /sys/class/mdnie/mdnie/vividness), and VIVIDPLUS 1 makes
    # Vivid screen mode put SurfaceFlinger in sRGB instead of the panel's wide gamut: washed-out colours.
    ff_set LCD_CONFIG_AOD_FULLSCREEN 1; ff_set LCD_CONFIG_AOD_BRIGHTNESS_ANIMATION 1
    # Keep AOD_BRIGHTNESS_ANIMATION: without it the wallpaper on AOD can't be seen on the S23. With it
    # the wallpaper starts bright and dims sharply after a few seconds, to the S23's AOD brightness: the
    # AOD app's light-sensor curve is empty on the S23 (0 nits). aodb_apply adds the S24 Ultra's curve.
    aodb_apply
  elif [ -f $AODB ]; then log "display: not picked, but the AOD brightness curve stays until a reboot"
  fi
  if has logvideo; then
    ff_set CAMERA_CONFIG_LOG_VIDEO V1.0; ff_set GALLERY_SUPPORT_LOG_CORRECT_COLOR TRUE
    cf_add="$cf_add
$CF_LOG"
    loglut_bind
  fi
  has camextras && cf_add="$cf_add
$CF_HLOCK"
  has extracam && ff_tags="$ff_tags CAMERA_SUPPORT_AFSMARTTRACKING CAMERA_SUPPORT_MOTIONPHOTO_AUTO_TRIM_MODE CAMERA_SUPPORT_PORTRAIT_INTELLIGENT_OPTIMIZATION_AI_ISP CAMERA_SUPPORT_CINEMATIC_PORTRAITVIDEO CAMERA_SUPPORT_EDITABLE_PORTRAITVIDEO"
  has wideflash && cf_add="$cf_add
$CF_WIDEFLASH
$CF_WIDEFLASH_CA"
  has prowbtint && cf_add="$cf_add
$CF_PROWBTINT"
  has zoomrocker && cf_add="$cf_add
$CF_ZOOMROCKER"
  has camlab && cf_add="$cf_add
$(camlab_lines)"
  has slowmoaf && cf_add="$cf_add
$CF_SLOWMOAF"
  has anamorphic && cf_add="$cf_add
$CF_ANAMORPHIC
$CF_ANAMORPHIC_SCALER"
  has profps && cf_add="$cf_add
$CF_PROFPS"
  has profps && cf_slowmo_modes="BACK_CAMCORDER_RESOLUTION_FEATURE_MAP_3840X2160_120FPS BACK_CAMCORDER_RESOLUTION_FEATURE_MAP_1920X1080_120FPS"
  has uhd60lenses && cf_seamless_modes="BACK_CAMCORDER_RESOLUTION_FEATURE_MAP_3840X2160_60FPS"
  has profps && cf_video_modes="BACK_CAMCORDER_RESOLUTION_FEATURE_MAP_3840X2160_24FPS BACK_CAMCORDER_RESOLUTION_FEATURE_MAP_1920X1080_24FPS BACK_CAMCORDER_RESOLUTION_FEATURE_MAP_7680X4320_24FPS FRONT_CAMCORDER_RESOLUTION_FEATURE_MAP_3840X2160_24FPS FRONT_CAMCORDER_RESOLUTION_FEATURE_MAP_1920X1080_24FPS"
  camfeat_apply && rst_was=1
  has profps && cam24fps_bind   # XML-only when the Camera APK isn't one the patch knows; the log says what was skipped
  # 4K auto framing (untested): the S24's UHD setting for auto framing in video
  has autoframe && ff_set CAMERA_CONFIG_AUTOFRAMING uhd
  # Camera Assistant: video softening (Off / Medium / High) and the AF speed/sensitivity controls
  has videosoftening && ff_set CAMERA_SUPPORT_VIDEO_SOFTENING TRUE
  has afcontrol && { ff_set CAMERA_SUPPORT_AFSPEED TRUE; ff_set CAMERA_SUPPORT_AFSENSITIVITY TRUE; }
  has aelimit && ff_set CAMERA_SUPPORT_AUTO_EXPOSURE_LIMIT TRUE
  has slowmoaf && ff_set CAMERA_SUPPORT_AF_DURING_SLOWMOTION_RECORDING TRUE
  # Motion Photo extras, document-scan colour enhance and portrait distortion correction (the S24
  # floating-feature tags; tested on-device: the options appear, the shutter-sound defaults change)
  if has photoopts; then
    ff_set CAMERA_SUPPORT_MOTIONPHOTO_AUTO_TRIM_MODE TRUE
    ff_set CAMERA_SUPPORT_MOTIONPHOTO_SOUND_TIMING TRUE
    ff_set CAMERA_SUPPORT_MOTIONPHOTO_SOUND_TYPE TRUE
    # Not CAMERA_SUPPORT_VDIS_ON_MOTIONPHOTO (S24 stabilisation of the motion clip) nor the S24's
    # CAMERA_CONFIG_MOTIONPHOTO_CAPTURE_MODE: with both set, Motion Photo saved a plain still on
    # S918BXXSAGZK4, Camera 17.0.00.43; without them it works (#206)
    ff_set CAMERA_CONFIG_MOTIONPHOTO_DEFAULT_SOUND_TIMING picture_taken
    ff_set CAMERA_CONFIG_MOTIONPHOTO_DEFAULT_SOUND_TYPE camera_shutter
    ff_set CAMERA_CONFIG_SINGLE_PORTRAIT_DISTORTION_CORRECTION 'YUV,DPD'
    ds=$(grep -o '<SEC_FLOATING_FEATURE_CAMERA_DOCUMENTSCAN_SOLUTIONS>[^<]*' $FF 2>/dev/null | sed 's/.*>//')
    ds=${ds%,COLOR_ENHANCE}   # ours, from the bound copy of an earlier apply this boot; ff_apply rebuilds from stock
    case ",$ds," in *,COLOR_ENHANCE,*) ;; *) [ -n "$ds" ] && ff_set CAMERA_DOCUMENTSCAN_SOLUTIONS "$ds,COLOR_ENHANCE" ;; esac
  fi
  # (the camera driver's files, logvideo's, tenbit's and camextras', and its restart are cam_job's)
  # Bixby barge-in (untested): talk over Bixby while it answers, as on the S24
  has bargein && ff_set BIXBY_CONFIG_BARGEIN_PARAM_MODE 2
  if has highlights; then nh_apply
  elif [ -f $NH_UNDO ] || nh_on; then nh_off && log "highlights: not picked; the notification intelligence settings are back"; fi
  # Lock screen Weather effect: the editor's Weather button (weather_apply adds the AI Core stub)
  has weather && ff_set $WX_KEY "$(wx_style)"
  # Draw apps with Vulkan instead of OpenGL (Samsung's libhwui ignores ro.hwui.use_vulkan)
  if has vulkan; then
    rst_was=1
    # set by an apply of this boot (VK_SET) and still set: the restart it owed then has loaded it
    if [ -e $VK_SET ] && [ "$(getprop debug.hwui.renderer)" = skiavk ]; then log "vulkan: already on (apps render with Skia on Vulkan)"
    else owe "vulkan: renderer"; setprop debug.hwui.renderer skiavk; : > $VK_SET; log "vulkan: apps render with Skia on Vulkan"; fi
  fi
  if has vulkangpu; then
    rst_was=1
    if [ "$(getprop ro.zygote.disable_gl_preload)" = 1 ]; then log "vulkangpu: already on (ro.zygote.disable_gl_preload=1)"
    elif rp=$(find_resetprop); then owe "vulkangpu: GL preload"; "$rp" ro.zygote.disable_gl_preload 1 && log "vulkangpu: GL preload disabled (ro.zygote.disable_gl_preload=1)"
    else log "vulkangpu: resetprop not found; skipped"; fi
  fi
  has hideksu && hideksu_apply   # patched services.jar: needs a framework restart to load
  if has aptxhd; then aptxhd_apply; else aptxhd_off; fi
  ff_apply && rst_was=1
  if has hotspot6g; then hotspot6g_pre   # after india, which may set the country to IN
  elif [ "$(getprop $H6_PROP)" = 1 ]; then
    RP=/data/adb/ksu/bin/resetprop
    if [ -x $RP ]; then $RP $H6_PROP 0 && log "hotspot6g: not picked; 6 GHz override off"
    else log "hotspot6g: KernelSU resetprop not found; the 6 GHz override stays until a reboot"; fi
  fi
  apk_binds
  job_wait   # every job through (one that failed stops the apply here, before the restart)
  # a mount the framework reads that changed without its step owing the restart is owed all the same (chargewatts'
  # own binds aren't in fw_sig: only SystemUI has to restart for them)
  [ $restart = 1 ] || [ "$(fw_sig)" = "$(cat $RST_SIG 2>/dev/null)" ] ||
    owe "a mount in /system, /system_ext, /product or the carrier folders changed"
  cw_restart=$(cat $R/cw.restart 2>/dev/null); cw_restart=${cw_restart:-0}; rm -f $R/cw.restart; cw_check=0   # cw_job's
  cw_t0=$(cut -d. -f1 /proc/uptime)   # before the restarts below: sysui_stable wants a SystemUI started after this
  # The one place the framework restart is decided: owed by a step of this apply, or still owed from an apply
  # that never got this far (see RST_OWED). The mark comes off only once the framework is back.
  [ -e $RST_OWED ] && restart=1
  if [ $restart = 1 ]; then
    has hideksu && hidemnt_list   # for hidemnt_start, after the restart
    pkgs_take   # for apply_up's on: round: the package manager just after the restart is slow, and nothing installs from here
    cwd=$(cw_aod_data); [ -n "$cwd" ] && umount -l "$cwd"   # no bind over a /data/app apk while the package manager rescans
    RF_UP=apply_up
    restart_framework   # the apply's last step: it also starts Play services again with its files final (GMS_RESTART)
    RF_UP=""; rm -f $RST_OWED $RST_SIG
    [ -n "$cwd" ] && has chargewatts && cw_bind aod "$(aod_apk)" && sysui_restart
  else
    rm -f $RST_SIG
    [ $rst_was = 1 ] && log "no framework restart needed: nothing it reads when it starts has changed"
    [ "${GMS_RESTART:-0}" = 1 ] && am force-stop com.google.android.gms   # comes back with the files final
  fi
  # After the restart, only what needs the new framework, and quietly: what apply_up did while the screen came back,
  # then checks, the status bar's Wi-Fi icon, and the on: round. Only a failed aptX HD bind is rolled back here.
  # SystemUI restarts with the patched copy; it's marked live (and kept) only once it has stayed up (cw_settle)
  [ $cw_restart = 1 ] && { [ $restart = 1 ] || sysui_restart; { has chargewatts || has wifi7icon; } && cw_check=1; }
  if [ $restart = 0 ]; then
    if has hideksu; then hidemnt_start
    elif hidemnt_running; then hidemnt_stop; log "hideksu: app mount-hiding stopped (not picked)"; fi
  fi
  has hotspot6g && hotspot6g_post   # only after the override (hotspot6g_pre): it loads with the restart
  if has nosecure; then nosecure_apply   # after the framework restart, which clears it
  elif nsec_on; then nsec_set 0 && log "nosecure: not picked; apps can block screenshots again"; fi
  if has deepdoze; then battery_doze_on; else battery_doze_off; fi
  if has debloat; then features_pkgs_off; else features_pkgs_on; fi
  has camextras && directorsview_pref
  if has wideflash; then wideflash_pref
  elif [ -f $WF_UNDO ]; then wideflash_unpref && log "wideflash: not picked; the camera's wide-lens flash setting is back as it was"; fi
  helpers_wake
  has callscreen && callscreen_apply
  if has nowbriefnews; then nowbriefnews_apply
  elif [ -f $V/undo/samsungnews ]; then nowbriefnews_off; fi
  if has weather; then weather_apply
  elif wx_stub; then pm uninstall $WX_PKG >/dev/null 2>&1 && log "weather: not picked; AI Core stub uninstalled"; fi
  if has dual5g; then
    if quick dual5g && d5g_same; then qk_ok dual5g
      log "dual5g: on; the modem already allows 5G on both SIMs for $(echo $d5g_m | sed 's/[0-9][0-9]*/&-*/g') (its file read at an earlier apply in this boot)"
    else dual5g_apply && qk_ok dual5g; fi
  elif [ -f $D5G/applied ]; then log "dual5g: not picked; putting the original modem file back"; dual5g_restore; fi
  # airdrop_post is the one step left that can stop the apply (fail), so the patched SystemUI is checked before
  # it: stopped without the check it would stay bound unmarked, and every later apply would restart it again
  has airdrop && { cw_settle; airdrop_post; }
  if has wearretry; then
    # no quick path: wr_set's own check (wr_settled: the live config and a copy of the database) is cheap, and only the
    # database shows a new experiment state that our override isn't linked from yet
    if wr_set on; then
      log "wearretry: on; Play services no longer retries the watch while it's away (untested: if the watch stops reconnecting, unpick this)"
    fi
  elif wr_live; then wr_set off && log "wearretry: not picked; Play services' own watch retry setting is back"; fi
  [ $restart = 1 ] && statusbar_wifi_refresh   # the framework restart can drop the Wi-Fi status-bar icon
  has wifilog && wl_again   # net_job stopped it before the restart; silent unless it came back
  # A patched SystemUI that keeps crashing must not stay bound, or be bound again at every boot: it counts as
  # live once SystemUI has kept one pid for 10 s.
  cw_settle
  # Samsung's Wi-Fi service works out whether the country offers a 6 GHz hotspot again after the framework restart:
  # up to 10 s for it, only when it doesn't yet
  if has hotspot6g && case "${ON_E:-} " in *" hotspot6g "*) false ;; esac; then
    h6_n=20; until h6_offered; do h6_n=$((h6_n-1)); [ $h6_n = 0 ] && break; sleep 0.5; done
    [ $h6_n -gt 0 ] && ON_E="${ON_E:-} hotspot6g"   # on: the round below needn't ask again
  fi
  [ $restart = 1 ] && sb_hide   # the framework restart can drop the Wi-Fi status-bar icon; sb_show below
  # every step is through: the mounts and the packages once, for the round below (after a restart, the package list
  # from before it, and only the picks apply_up didn't find on)
  has aptxhd && aptxhd_check_u1
  if [ $restart = 1 ]; then MNT=$(cat /proc/mounts 2>/dev/null); else snap_take; fi
  on=""; off=""
  for x in $picks; do
    case "${ON_E:-} " in *" $x "*) on="$on $x"; continue ;; esac
    if is_on $x; then on="$on $x"; else off="$off $x"; fi
  done
  sb_show
  log "on:${on:- none}"
  [ -n "$off" ] && log "not on:$off (the reason is in the lines above)"
  qk_save
  touch /dev/s23tweaks_applied   # lets the boot apply know this boot already has them
  mod_ver > $V/applied.ver; code_id > $V/applied.id   # which version and code made them (applied_old)
  log "DONE"
  APPLY_END=done   # for apply_exit's notification
  ;;
start)
  # no tweaks, or "": an empty list is saved and applied (see apply)
  [ "$(id -u)" = 0 ] || { echo "needs root" >&2; exit 1; }
  to_root_cgroup
  # take the lock here and hand it to apply, so two quick starts can't both go ahead
  take_lock || { echo "another apply is already running (see $L)" >&2; exit 3; }
  : > $L
  S23T_LOCKED=1 nsenter -t 1 -m -- setsid sh $D/tweaks.sh apply "$2" "$3" </dev/null >/dev/null 2>&1 &
  n=30; while [ $n -gt 0 ] && [ "$(cat $APPLY_LOCK/pid 2>/dev/null)" = $$ ]; do n=$((n-1)); sleep 0.1; done
  echo "started; progress in $L"
  ;;
probe)
  # One line of JSON for the WebUI and install.sh. Values never contain quotes or backslashes.
  # It only looks, so the mount table and the package list are read once (snap_take) and every tweak answers
  # from those. One subshell a tweak (why_not's answer) where there were four; is_on runs in this shell, so the
  # loop's own names (pj_*) are ones no function uses.
  snap_take
  phone_facts; real_ident; kern=$KREL; android=$(getprop ro.build.version.release)
  ver=$( [ $MODULE = 1 ] && grep -m1 '^version=' $D/module.prop | cut -d= -f2 || echo script)
  sim=$(getprop gsm.sim.operator.numeric | cut -d, -f1)   # MCC+MNC of the first SIM; 404/405/406 = India
  printf '{"version":"%s","module":%s,"phone":{"model":"%s","firmware":"%s","csc":"%s","android":"%s","kernel":"%s","gms":%s,"sim":"%s"},' \
    "$ver" "$( [ $MODULE = 1 ] && echo true || echo false)" "$rmodel" "$build" "$rcsc" "$android" "$kern" "${gms:-0}" "$sim"
  # "dead": the helper daemons that should be running and aren't (dead_daemons), for "a helper isn't running";
  # "stale": what's in effect was applied by an older module version (applied_old), for "not applied yet";
  # "pending": the installed version that runs only after a full restart (update_ver), for "restart to finish"
  pv=$(update_ver)
  printf '"picked":"%s","autostart":%s,"applying":%s,"dead":[%s],"stale":%s,"pending":"%s","tweaks":[' "$(migrate_choices "$(cat $V/choices 2>/dev/null)")" \
    "$( [ -f $V/autostart ] && echo true || echo false)" "$( lock_alive && echo true || echo false)" "$(dead_daemons)" \
    "$( [ -z "$pv" ] && applied_old && ! lock_alive && echo true || echo false)" "$pv"
  pj_sep=""
  for pj_x in $TWEAK_IDS; do
    pj_w=$(why_not $pj_x); if [ -z "$pj_w" ]; then pj_av=true; else pj_av=false; fi
    if is_on $pj_x; then pj_on=true; else pj_on=false; fi
    printf '%s{"id":"%s","available":%s,"why":"%s","active":%s}' "$pj_sep" "$pj_x" $pj_av "$pj_w" $pj_on; pj_sep=","
  done
  printf ']}\n'
  ;;
loop)
  # init can't start mosey_server (its .rc isn't loaded on this boot). moseyrun starts it the way
  # mosey.rc does: uid system, groups system+inet, ambient NET_ADMIN/NET_RAW, u:r:mosey_server:s0
  # (as root it fails to open /dev/tun). It's a lazy service that exits when idle: restart it.
  # A try that ends with an error inside 2 s never got mosey_server going (its files are gone, as after the
  # module is removed; or it dies at once). After 30 of those in a row, say so once and try every 5 s, not
  # every second for the rest of the boot. The first 30 stay a second apart: airdrop_post waits 20 s for it.
  to_root_cgroup   # started by an apply from the module page, don't stay in (and get frozen with) the manager app's group
  L=$V/airdrop.log; q=0; said=0
  while true; do
    t0=$(cut -d. -f1 /proc/uptime); $AIR/moseyrun; rc=$?
    if [ $rc != 0 ] && [ $(( $(cut -d. -f1 /proc/uptime) - t0 )) -lt 2 ]; then [ $q -ge 30 ] || q=$((q + 1)); else q=0; fi
    if [ $q -ge 30 ]; then
      [ $said = 1 ] || { said=1; log "airdrop: mosey_server isn't starting (it ended with error $rc 30 times in a row); trying every 5 s now"; }
      sleep 5
    else sleep 1; fi
  done
  ;;
recorder)
  # One started by a report from the module page sat in the manager app's group, and was frozen or ended with it.
  to_root_cgroup
  # One recorder at a time. rec_start looks for one and then starts one, so two callers (the boot and an apply
  # from the page) could each start their own, both writing the same files. The lock is a folder in /dev (gone
  # at a reboot) with the recorder's pid; a pid that isn't a running recorder is a dead one's, and the lock is
  # taken over. Each one writes its pid, waits a second and goes on only if the pid is still its own, so of two
  # that start together one stays.
  if ! mkdir $REC_LOCK 2>/dev/null; then
    rp=$(cat $REC_LOCK/pid 2>/dev/null)
    [ -n "$rp" ] && [ "$rp" != $$ ] && case "$(tr '\0' ' ' 2>/dev/null < /proc/$rp/cmdline)" in *"tweaks.sh recorder ") exit 0 ;; esac
  fi
  echo $$ > $REC_LOCK/pid; sleep 1; [ "$(cat $REC_LOCK/pid 2>/dev/null)" = $$ ] || exit 0
  # logcat rotates its own files (-r KB, -n count). It's restarted if it ever ends; -T 1 then starts at
  # the newest line instead of copying the whole buffer in again.
  # Files from another filter or size are dropped, so the report never mixes them in.
  mkdir -p $REC; chmod 700 $REC; t=""
  [ "$(cat $REC/conf 2>/dev/null)" = "$REC_CONF" ] || rm -f $REC/log $REC/log.*
  echo "$REC_CONF" > $REC/conf; set -- $REC_CONF
  ( while true; do logcat -b main,system,events,crash -v threadtime $t -f $REC/log -r $1 -n $2 '*:W' $REC_KEEP $REC_QUIET 2>/dev/null; t="-T 1"; sleep 10; done ) &
  # kfollow waits for new kernel lines (no polling); only Wi-Fi/AirDrop ones are kept, trimmed to ~1 MB.
  # The time in front of a line is read once a second at most (rs: the uptime second it was read in; reading the
  # uptime starts no program), where every line used to start a date of its own.
  kf_pick
  while true; do
    kf_t=$(cut -d. -f1 /proc/uptime)
    # One awk picks the lines (it was two greps). Left out: the Wi-Fi chip's power-state chatter, which on the S918W was
    # most of what matched (PCIe DRV suspend, wake-up reasons, stay awake/relax), and says nothing about AirDrop.
    kfollow | awk 'tolower($0) ~ /wonder|awdl|llw|wlan|cnss|firmware|mosey/ &&
        !/Runtime (suspend|resume)|PCI link|MHI state|PCIe DRV suspend|WLAN triggered wakeup|PM (stay awake|relax)|Get IRQ number|irq_count/ {
        print; fflush() }' | {
        n=0; rs=""; while IFS= read -r l; do
          read -r ru rx < /proc/uptime; ru=${ru%.*}
          [ "$ru" = "$rs" ] || { rs=$ru; rd=$(date '+%m-%d %H:%M:%S'); }
          echo "$rd $l" >> $REC/kernel; n=$((n + 1))
          if [ $n -ge 500 ]; then n=0; [ "$(wc -c < $REC/kernel)" -gt 1048576 ] && tail -c 524288 $REC/kernel > $REC/kernel.t && mv $REC/kernel.t $REC/kernel; fi
        done; }
    kf_ended $kf_t; [ -n "$KF_SAY" ] && echo "$(date '+%m-%d %H:%M:%S') recorder: $KF_SAY" >> $REC/kernel
    sleep 10; [ "${KF_DEAF:-0}" = 1 ] && sleep 50   # nothing here can be followed: one more try a minute
  done
  ;;
uiwatch)
  # uiprotect's helper (see up_tick): Android makes an app's uid group again when the app starts after it died, with
  # memory.low 0. Every 15 s it puts the values back (file reads; a write only where one differs). The packages are
  # looked up again every 5 minutes (the home app, keyboard and wallpaper can change), or 30 s while the framework
  # doesn't answer (the apply's restart) or the phone hasn't been unlocked since the boot (no launcher yet). It runs
  # through framework restarts: not a child of zygote.
  to_root_cgroup
  UP_DONE=""; n=0
  while true; do
    if [ $n -le 0 ]; then up_targets; if [ "$UP_MISS" = 1 ]; then n=2; else n=20; fi; fi
    up_ctl_on && up_tick
    n=$((n-1)); sleep 15
  done
  ;;
aawatch)
  # aa60's helper (see aa_go): while Android Auto's car process runs, the Java helper runs and holds the 60 Hz
  # minimum while Android Auto projects. The car process is looked for every 3 s; while it runs, /proc/<pid> is
  # looked at every 2 s. When it ends the helper stays 30 s, so a car process that comes back with a new pid (a crash
  # or restart mid-drive) finds it running and the token is taken again within the helper's 2 s poll. A helper that
  # ends by itself is started again (see aa_ended). It runs through framework restarts: not a child of zygote. A
  # helper an earlier watcher left is stopped first (its token goes when it dies).
  to_root_cgroup
  L=$AA_LOG; cd /
  [ "$(wc -c 2>/dev/null < $AA_LOG || echo 0)" -gt 262144 ] && { tail -c 131072 $AA_LOG > $AA_LOG.t; mv -f $AA_LOG.t $AA_LOG; }
  for aa_p in $(pidof $AA_NAME); do kill -9 $aa_p 2>/dev/null; done
  AA_VIA=su; AA_PID=""; car=""; tries=0; idle=0
  while true; do
    if [ -z "$car" ] || [ ! -d /proc/$car ]; then
      set -- $(pidof $AA_CAR 2>/dev/null)
      if [ -n "${1:-}" ]; then
        if [ -n "$car" ]; then log "aa60: Android Auto's car process was replaced (pid $car, now $1)"
        else log "aa60: Android Auto connected ($AA_CAR, pid $1)"; fi
        car=$1; tries=0; idle=0
      elif [ -n "$car" ]; then
        log "aa60: Android Auto's car process ended (pid $car)$([ -n "$AA_PID" ] && echo "; the helper stays 30 s in case it comes back")"
        car=""; idle=0
      fi
    fi
    [ -n "$AA_PID" ] && ! aa_up && aa_ended
    if [ -n "$car" ]; then
      [ -z "$AA_PID" ] && [ $tries -lt 3 ] && { tries=$((tries + 1)); aa_go || tries=9; }
      sleep 2
    else
      if [ -n "$AA_PID" ]; then
        idle=$((idle + 1))
        [ $idle -ge 10 ] && { aa_stop; log "aa60: Android Auto disconnected; helper stopped"; }
      fi
      sleep 3
    fi
  done
  ;;
aaxwatch)
  # aaextras' helper (see ae_yt and ae_cap). Waits while the old aa_extras module runs (until the reboot that removes
  # it), moves that module's logs here once, checks YouTube's Android Auto entry once, starts the three captures,
  # then follows the events log for YouTube's process starts.
  to_root_cgroup
  L=$AE_LOG; cd /
  [ "$(wc -c 2>/dev/null < $AE_LOG || echo 0)" -gt 262144 ] && { tail -c 131072 $AE_LOG > $AE_LOG.t; mv -f $AE_LOG.t $AE_LOG; }
  if ae_old_running; then
    log "aaextras: the old aa_extras module still runs (it's removed at the next reboot); waiting for it to go"
    while ae_old_running; do sleep 60; done
  fi
  mkdir -p $AE_LOGS
  if [ -d $AE_OLD_LOGS ]; then
    for f in $AE_OLD_LOGS/*; do [ -f "$f" ] && [ ! -e "$AE_LOGS/${f##*/}" ] && mv -f "$f" $AE_LOGS/; done
    rmdir $AE_OLD_LOGS 2>/dev/null && log "aaextras: the old module's logs moved from $AE_OLD_LOGS to $AE_LOGS"
  fi
  for ae_t in $AE_TAGS; do setprop log.tag.$ae_t VERBOSE; done
  ae_yt once; ae_rc=$?
  case $ae_rc in
    0) ;;
    4) log "aaextras: this firmware's package manager lacks the call the helper uses (the line above says which); YouTube's entry isn't kept on, the logs still run" ;;
    5) log "aaextras: YouTube (or its Android Auto entry) isn't installed; checked again at each YouTube start" ;;
    *) log "aaextras: the check of YouTube's Android Auto entry failed (code $ae_rc); tried again at each YouTube start" ;;
  esac
  ae_cap voice.log -s GH.Assistant.Controller:V GH.Assistant.CarMsngr:V AssistantClientHelper:V edcq:V ecst:V CAR.SERVICE.LITE:I &
  ae_cap keys.log -s CAR.CAM:I -e KeyEvent &
  ae_cap video.log -s CAR.VIDEO:V CAR.WM.FrameRateLimit:V CAR.FR.InteractiveMode:V &
  log "aaextras: watching for YouTube's starts; logs in $AE_LOGS"
  while true; do
    logcat -b events -T 1 -s am_proc_start:I 2>/dev/null | while IFS= read -r ae_l; do
      case "$ae_l" in *",$AE_YT,"*)
        [ $ae_rc = 4 ] && continue
        for ae_p in $(pidof $AE_NAME); do kill $ae_p 2>/dev/null; done   # one burst at a time: the newest start's
        ae_yt burst & ;;
      esac
    done
    sleep 5
  done
  ;;
hotspotie)
  # applehotspot's helper (see ah_add): Samsung sets vendor.wifiap.vendorie at every hotspot start, and hostapd reads
  # it a moment later, after the interface is made. resetprop -w sleeps on the property (Android's property wait,
  # no polling) until it exists or differs from what it was, and the element goes back on within milliseconds.
  to_root_cgroup
  RP=/data/adb/ksu/bin/resetprop
  while true; do
    ah_add
    ah_v=$($RP $AH_PROP 2>/dev/null)
    if [ -n "$ah_v" ]; then $RP -w $AH_PROP "$ah_v"; else $RP -w $AH_PROP; fi >/dev/null 2>&1 || sleep 5   # 5 s, never a spin
  done
  ;;
moseyheal)
  # Mosey's Wi-Fi Aware network outlives its interface: after a share (or just opening the share sheet)
  # the network stays connected when mosey0 is deleted, and netd keeps the name mosey0 assigned to it.
  # The next AirDrop session's network then can't add mosey0 ("already assigned to netId N"), has no
  # route, and every connect fails ENETUNREACH: the iPhone still lists the phone, nothing transfers.
  # Releasing Mosey's request doesn't help (Android keeps local networks connected); only ending the
  # Mosey app does. ip monitor waits on netlink link events (no polling). On a mosey0 change, look 3 s
  # later: stuck means an Aware network while mosey0 is gone, or two of them (the old one still owning
  # mosey0 next to the new one that can't get it). Then ignore events for 30 s: stopping Mosey deletes
  # mosey0 again, which must not trigger another stop. After a normal share (2026-11-28) Mosey's network went
  # away within about 1 s of mosey0, so the 3 s check doesn't stop Mosey after every share.
  # A share brings a burst of link events, and each one used to get its own 3 s wait and its own dumpsys, one
  # after the other. Now the events that follow are taken off the queue until none has come for 3 s (when they
  # keep coming, for about 6 s, and then the 3 s wait as before), and the burst gets one look.
  # Its lines go to airdrop.log (and the history the report prints): tweaks.log is the last apply's and ends
  # with that apply's DONE.
  to_root_cgroup
  L=$V/airdrop.log
  [ -f $L ] && [ "$(wc -c < $L)" -gt 65536 ] && tail -n 200 $L > $L.t && mv $L.t $L
  while true; do
    last=0
    ip monitor link 2>/dev/null | while IFS= read -r l; do
      case "$l" in *" mosey0:"*) ;; *) continue ;; esac
      now=$(cut -d. -f1 /proc/uptime); [ $((now - last)) -lt 30 ] && continue
      quiet=0
      while [ $(( $(cut -d. -f1 /proc/uptime) - now )) -lt 3 ]; do
        [ -n "$(timeout 3 head -n 1)" ] || { quiet=1; break; }
      done
      # the look still comes 3 s after the last event read: wait them out when the queue never went quiet,
      # or went "quiet" at once (ip monitor ended, or no timeout command)
      [ $quiet = 1 ] && [ $(( $(cut -d. -f1 /proc/uptime) - now )) -ge 3 ] || sleep 3
      # count only Mosey's own Aware networks (other apps can hold one); the agent line has "Uid: <owner>"
      mu=$(stat -c %u /data/data/com.google.android.mosey 2>/dev/null) || continue
      n=$(dumpsys connectivity | grep 'NetworkAgentInfo{network{[0-9]*}.*WIFI_AWARE' | grep -c " Uid: $mu ")
      if ip link show mosey0 >/dev/null 2>&1; then [ "$n" -ge 2 ] || continue; else [ "$n" -ge 1 ] || continue; fi
      last=$(cut -d. -f1 /proc/uptime)
      log "airdrop: Mosey's AirDrop network outlived mosey0 ($n Aware networks): stopping Mosey"
      am force-stop com.google.android.mosey
    done
    sleep 10
  done
  ;;
guard)
  # If the Wi-Fi firmware ever crashes, the S24 driver's recovery leaks the AirDrop interface and
  # ~50 s later the phone hard-resets. Stop the daemon, keep the log, and reboot cleanly instead.
  # kfollow blocks until the kernel logs something new and prints only new lines, so this waits without
  # using CPU. (Reading the whole kernel log every second instead cost about a third of an idle phone's CPU.)
  # It used dmesg -W itself. A guard started by an apply from the module page can't run dmesg (see klog): its
  # dmesg -W ended at once, every 5 s, nothing said, and nothing watched for the crash. kfollow reads /dev/kmsg
  # there. What it has to say about that goes to airdrop.log, like loop's and moseyheal's lines (tweaks.log is
  # the last apply's).
  to_root_cgroup
  GL=$L; L=$V/airdrop.log; kf_pick
  until kf_t=$(cut -d. -f1 /proc/uptime); kfollow | grep -q -m1 "Received firmware hang event"; do   # retry only if it ends
    kf_ended $kf_t
    if [ -n "$KF_SAY" ]; then
      if [ "${KF_DEAF:-0}" = 1 ]; then log "airdrop: warning: the Wi-Fi crash guard isn't watching: $KF_SAY. A Wi-Fi firmware crash would reset the phone instead of rebooting it cleanly"
      else log "airdrop: Wi-Fi crash guard: $KF_SAY"; fi
    fi
    sleep 5; [ "${KF_DEAF:-0}" = 1 ] && sleep 55   # nothing here can be followed: one more try a minute
  done
  L=$GL
  log "Wi-Fi firmware crashed: saving the kernel log and rebooting"
  echo "the Wi-Fi firmware crashed before the last reboot (log saved in $V)" > $V/boot.skip
  ps -A -o PID,ARGS | grep "[t]weaks.sh loop" | while read pid rest; do kill $pid; done
  pkill mosey_server; sleep 3; klog > $V/fwcrash_$(cut -d. -f1 /proc/uptime).txt; sync
  reboot
  ;;
status)
  snap_take   # it only looks: one read of the mount table and the package list serves every line below
  [ -e $REMOVED ] && echo "note: $REMOVED_MSG"
  echo "saved choices: $(migrate_choices "$(cat $V/choices 2>/dev/null)"); $(sh $D/tweaks.sh autostart)"
  dd=$(dead_daemons | tr -d '"' | sed 's/,/, /g'); [ -n "$dd" ] && echo "daemons:  not running: $dd (apply again to start them)"
  uv=$(update_ver)
  if [ -n "$uv" ]; then echo "update:   $uv is installed but runs only after a full restart (not a soft reboot); until then the old code runs"
  elif applied_old; then echo "applied:  by $(cat $V/applied.ver 2>/dev/null || echo 'an older version'), not by the code installed now ($(mod_ver)) (apply again)"; fi
  echo "airdrop:  modules [$(grep -oE '^(wonder|bwfix) ' /proc/modules | tr -d '\n')]," \
       "Mosey $(bound /system_ext/bin && echo on || echo off), daemon $(running loop && echo running || echo stopped)," \
       "Mosey service $(service check com.google.android.moseyservice.IMoseyService/default | grep -q ': found' && echo registered || echo "not registered")"
  echo "features: $(bound $FF && grep -oE '<SEC_FLOATING_FEATURE_(SETTINGS_SUPPORT_AUTO_POWER_ON_OFF|AUDIO_SUPPORT_VOIP_SOUND_LOUDER)>' $FF | sed 's/<SEC_FLOATING_FEATURE_//; s/>//' | tr '\n' ' ' || echo off)"
  echo "battery:  auth IC $(mounted /sys/class/power_supply tmpfs && echo presented || { [ -e /sys/class/power_supply/sec_auth ] && echo "real (presence $(cat /sys/class/power_supply/sec_auth/presence 2>/dev/null), auth $(cat /sys/class/power_supply/sec_auth/batt_auth 2>/dev/null))" || echo off; }),"\
       "flags [$(grep -oE '<SEC_FLOATING_FEATURE_(BATTERY_SUPPORT_BSOH_SETTINGS|SETTINGS_ENABLE_EU_BATTERY_REGULATORY)>[A-Z]*' $FF | sed 's/<SEC_FLOATING_FEATURE_//; s/>/=/' | tr '\n' ' ')]"
  echo "display:  $(bound $FF && grep -q '<SEC_FLOATING_FEATURE_LCD_CONFIG_AOD_FULLSCREEN>1<' $FF && echo on || echo off), AOD brightness curve $(aodb_on && echo on || { [ -f $AODB ] && echo "added, waiting for a framework restart" || echo off; })"
  echo "logvideo: $(is_on logvideo && echo on || echo off), Gallery LUTs $(bound $LV && echo on || echo off), low-light Log fix $(bound $LV_LIB && echo on || echo off)"
  echo "camextras: horizon lock $(is_on camextras && echo on || echo off), levelling $(bound $HL_LIB && echo "on ($(hl_desc))" || echo off), Director's view $(grep -q '<string name="directors_view_mode">1</string>' $CAM_PREFS 2>/dev/null && echo shown || echo hidden)"
  echo "autoframe: $(grep -o '<SEC_FLOATING_FEATURE_CAMERA_CONFIG_AUTOFRAMING>[^<]*' $FF | cut -d'>' -f2 | grep . || echo stock)"
  echo "bargein:  $(grep -q '<SEC_FLOATING_FEATURE_BIXBY_CONFIG_BARGEIN_PARAM_MODE>2<' $FF && echo on || echo off)"
  echo "wearretry: $(wr_live && echo "on (OFF retry strategy honoured)" || echo off)"
  echo "weather:  flag $(grep -q "<SEC_FLOATING_FEATURE_$WX_KEY>[^<]*GENWEATHER" $FF && echo on || echo off), AI Core $(wx_stub && echo "stub $(wx_code)" || { wx_real && echo "Samsung $(dumpsys package $WX_PKG 2>/dev/null | grep -m1 -oE 'versionName=[^ ]+' | cut -d= -f2) at $(pm path $WX_PKG 2>/dev/null | head -1 | cut -d: -f2)" || echo none; }), live wallpaper app $(wx_live_off && echo disabled || echo enabled)"
  echo "settingssearch: $(bound /system/$SSI/SecSettingsIntelligence.apk && echo S24 || echo stock)"
  echo "nowbriefnews: Samsung News $(pkg_has $SN_PKG && { sn_ver; sn_ok || echo " (turned off)"; } | tr -d '\n' || echo "not installed"), Now Brief $(case "$(pkg_state $NB_PKG)" in 2|3) echo "turned off" ;; '') echo missing ;; *) echo on ;; esac) $(nb_ver)$(nb_gated && echo " (7.4 and later hide News on the S23)")"
  echo "callscreen: Language Core $(dumpsys package $LC_PKG 2>/dev/null | grep -m1 -oE 'versionName=[^ ]+' | cut -d= -f2)"
  h=$(TWEAKS=" $(migrate_choices "$(cat $V/choices 2>/dev/null)") "; helpers_off | awk '{gsub(/_/, " ", $2); printf "%s%s", (NR > 1 ? ", " : ""), $2}')
  [ -n "$h" ] && echo "helpers:  disabled: $h (Samsung's Deep sleeping apps; apply turns them back on, then take them off Settings > Battery > Background usage limits > Deep sleeping apps)"
  echo "camerahdr: libraries $([ -f /system/lib64/liblow_light_hdr.arcsoft.so ] && echo on || echo off), list entries $(grep -q 'mfhdr.arcsoft.v4' $FF && echo on || echo off)"
  echo "hdr2023:  $(same_size /system/lib64/libae_bracket_hdr.arcsoft.so $PL/hdr2023/libae_bracket_hdr.arcsoft.so && same_size /system/lib64/libhybrid_high_dynamic_range.arcsoft.so $PL/hdr2023/libhybrid_high_dynamic_range.arcsoft.so && echo "2023 engines" || echo stock)"
  echo "tenbit:   front-camera 10-bit $(is_on tenbit && echo on || echo off)"
  echo "wideflash: $(is_on wideflash && echo on || echo off)"
  echo "prowbtint: $(is_on prowbtint && echo on || echo off)"
  echo "zoomrocker: $(is_on zoomrocker && echo on || echo off)"
  echo "camlab: $(is_on camlab && echo "on ($(camlab_on | sed 's/ $//'))" || echo off)"
  echo "videosoftening: $(is_on videosoftening && echo on || echo off)"
  echo "afcontrol: $(is_on afcontrol && echo on || echo off)"
  echo "aelimit: $(is_on aelimit && echo on || echo off)"
  echo "slowmoaf: $(is_on slowmoaf && echo on || echo off)"
  echo "extstorage: $(is_on extstorage && echo on || echo off)"
  echo "anamorphic: $(is_on anamorphic && echo on || echo off)"
  echo "profps: $(is_on profps && echo on || echo off), Camera $(bound $CAM_APK && echo patched || echo stock), 10x $(cam24_profps_on && echo "unhidden at 25/48/50 fps" || echo hidden)"
  echo "uhd60lenses: $(is_on uhd60lenses && echo "on (0.6x/1x/3x/10x at UHD 60)" || echo off)"
  echo "audioeraser: $([ -f /system/etc/fastScanner.tflite ] && echo on || echo off), engine $(same_size /system/lib64/$VE $PL/audioeraser/$VE && echo S24 || echo stock)"
  echo "colortone: Settings $(bound $SETTINGS && echo patched || echo stock), service $([ -f /system/priv-app/$EAD/$EAD.apk ] && echo on || echo off)"
  echo "galaxyai: $(for p in $GAI_APPS; do n=${p#*/}; printf '%s=%s ' $n "$(same_size /system/$p/$n.apk $PL/galaxyai/$n.apk && echo S24 || echo stock)"; done)C2PA=$(same_size $C2PA $D/files/libC2paDps-shim.so && echo shim || echo stock)"
  echo "chargewatts: $(if cw_on; then echo "lock screen on, AOD $(cw_aod_on && echo on || { [ -n "$(cw_rowof aod "$(aod_apk)")" ] && echo "off (apply again)" || echo "off (this Always On Display version isn't one the patch was made for)"; })"; elif [ -n "$(cw_row)" ] || cw_ours $SYSUI; then echo off; else echo "not available for this SystemUI"; fi)"
  echo "wifi7icon: $(if w7icon_on; then echo "on (a Wi-Fi 7 connection shows the Wi-Fi 7 icon)"; elif [ -n "$(cw_row)" ] || cw_ours $SYSUI; then echo off; else echo "not available for this SystemUI"; fi)"
  echo "vulkan:   renderer $(getprop debug.hwui.renderer | grep . || echo default)"
  echo "hideksu:  $(hideksu_on && echo "on (KernelSU manager hidden from apps)" || { bound $KSUJAR && echo "bound, waiting for a framework restart" || echo off; }); mounts $(hidemnt_running && { n=$(hidemnt_count); [ "$n" -gt 0 ] 2>/dev/null && echo "hidden from user-installed apps ($n override(s))" || echo "hidden from user-installed apps"; } || { grep -qw hideksu $V/choices 2>/dev/null && echo "visible to apps (the hiding daemon isn't running; apply again to restart it)" || echo "visible to apps"; })"
  echo "wifi7:    wpa_supplicant $(bound $WPAS && echo S24 || echo stock), driver MLO settings $(bound $INI && echo on || echo off)"
  echo "6ghz ap:  $(h6_offered && echo offered || echo "not offered") (CSC country $(getprop ro.csc.countryiso_code), override $(getprop $H6_PROP | grep . || echo unset))"
  echo "csc:      $(model=$(getprop ro.product.model); csc=$SC; real_ident; echo $rcsc) $(bound $CSCF && { grep -q '<SalesCode>INS<' $CSCF && echo "with the INS config" || echo "with call recording"; } || echo stock) ($CSYS)"
  echo "reported: model $(getprop ro.product.model), csc $(getprop ro.csc.sales_code), country $(getprop ro.csc.countryiso_code)$([ -e $V/india_identity ] && [ "$(getprop ro.product.model)" = $IN_MODEL ] && echo " (india identity on)")"
  echo "nronly:   $(nr_ours && echo "on (Network mode offers LTE only and 5G only)" || echo off)"
  echo "natroam:  $([ -s $NROAM ] && echo "on ($(grep -c . $NROAM) SIM override(s))" || echo off)"
  echo "highlights: $(is_on highlights && echo "on (notification priority and summaries)" || echo off)"
  echo "rambler:  $(rambler_on && echo "on (Gboard flag overrides)" || echo off)"
  echo "apple ph: $(ah_on && echo on || echo off) (hotspot $(ah_live && echo sends || echo "doesn't send") the element; $AH_PROP $(/data/adb/ksu/bin/resetprop $AH_PROP 2>/dev/null | grep . || echo unset))"
  echo "usbncm:   $(un_on && echo on || echo off) ($UN_KEY $(settings get global $UN_KEY 2>/dev/null), Tethering $(un_tether | grep . || echo "?"), NCM interface $(cat $UN_FN/ifname 2>/dev/null | grep . || echo none), USB name \"$(cat /config/usb_gadget/g1/strings/0x409/product 2>/dev/null)\")"
  echo "nosecure: $(nsec_on && echo "on (apps can't block screenshots)" || echo off)"
  echo "lmkfix:   $(lmk_on && echo on || echo off) (lmkd swap_compression_ratio $(lmk_eff), swap low line $(getprop sys.lmk.slmk_16up_swap_used_threshold_kb | grep . || echo "?") kB used)"
  echo "netspeed: $(ns_on && echo on || echo off) ($NS_KEY $(settings get system $NS_KEY 2>/dev/null))"
  echo "wifilog:  $(wl_on && echo on || echo off) ($WL_SVC $(wl_state | grep . || echo "not defined"), $WL_DIR $(du -sk $WL_DIR 2>/dev/null | awk '{print int($1 / 1024) " MB"}' | grep . || echo "?"))"
  up_status
  aa_status
  ae_status
  echo "aanewui:  $(is_on aanewui && echo "on (Android Auto's new look: $(grep -c . $AN_SNAPS 2>/dev/null || echo 0) snapshot(s) and the database)" || echo off)"
  echo "dual5g:   $([ -f $D5G/applied ] && echo "on (modem msim_plmns:$(cat $D5G/applied))" || echo off)$([ -f $D5G/stock/global_defines.xml ] && echo "; original backed up in $D5G/stock")"
  ;;
cleanup)
  # Undo everything that outlives a reboot, then delete the state folder. module/uninstall.sh runs this
  # from a copy in /dev when the module is removed. It waits for Android and the first unlock, since
  # the Play services database and the Camera settings sit in app storage that's locked until then.
  n=0; until [ "$(getprop sys.boot_completed)" = 1 ] && [ "$(getprop sys.user.0.ce_available)" = true ] &&
    pm path android >/dev/null 2>&1; do n=$((n+1)); [ $n -gt 4320 ] && exit 1; sleep 5; done
  say() { /system/bin/log -t s23tweaks "cleanup: $*" 2>/dev/null; echo "$*"; }   # Android's log: log() here is ours
  [ -s $HIST ] && : > $REMOVED   # an apply ran in this boot: its binds outlive the files deleted below
  rm -f $QK   # nothing an apply checked stays as it was
  [ -x $AIR/sqlite3 ] && sh "$0" unflag >/dev/null 2>&1 && say "Play services flag overrides removed"
  s23off_all   # the snapshots moved aside in Play services' storage, also when unflag couldn't run
  rm -f $CW_STEPS $CW_FLAG $W7_FLAG   # chargewatts' and wifi7icon's files in SystemUI's storage
  if [ -f $V/undo/languagecore ] && pm path $LC_PKG >/dev/null 2>&1; then
    pm uninstall $LC_PKG >/dev/null 2>&1 && say "Language Core uninstalled"
    for k in call_screening call_screening_auto_screening_onoff call_screening_voice call_screening_voice_speech_rate; do
      settings delete system $k >/dev/null 2>&1; done
  fi
  wx_stub && pm uninstall $WX_PKG >/dev/null 2>&1 && say "AI Core stub uninstalled"
  [ -f $V/undo/samsungnews ] && pm uninstall $SN_PKG >/dev/null 2>&1 && say "Samsung News uninstalled"
  if [ -f $V/undo/directors_view ] && [ -f $CAM_PREFS ]; then
    v=$(cat $V/undo/directors_view); am force-stop com.sec.android.app.camera; mkdir -p $R
    if [ "$v" = absent ]; then grep -v 'name="directors_view_mode"' $CAM_PREFS > $R/camprefs.new
    else sed "s|<string name=\"directors_view_mode\">[^<]*</string>|<string name=\"directors_view_mode\">$v</string>|" $CAM_PREFS > $R/camprefs.new; fi
    grep -q '</map>' $R/camprefs.new && cat $R/camprefs.new > $CAM_PREFS && say "Camera setting restored"
  fi
  wideflash_unpref && say "Camera's wide-lens flash setting restored"
  # parsed manifests of the apps the tweaks swap, in case a restart cached one; Android re-parses them
  for n in SamsungSmartSuggestions SketchBook CallAssistant SecSettingsIntelligence SecSettings EnvironmentAdaptiveDisplay MoseyApp SamsungCamera; do
    rm -f /data/system/package_cache/*/$n-[0-9]*; done
  if [ -e $V/india_simprompt ]; then
    pm enable $CIDMGR >/dev/null 2>&1; appops set $CIDMGR SYSTEM_ALERT_WINDOW allow >/dev/null 2>&1
    say "carrier-switch prompt (CID Manager) restored"
  fi
  if [ -e $V/battery_doze ]; then
    settings delete global device_idle_constants >/dev/null 2>&1
    settings delete global cached_apps_freezer >/dev/null 2>&1
    cmd deviceidle sys-whitelist reset >/dev/null 2>&1
    say "Deep Doze and cached_apps_freezer restored"
  fi
  if [ -f $V/features_disabled_pkgs ]; then
    while read -r pkg; do [ -n "$pkg" ] && pm enable --user 0 "$pkg" >/dev/null 2>&1; done < $V/features_disabled_pkgs
    say "suppressed background packages restored"
  fi
  if [ -f $D5G/applied ] || [ -f $D5G/stock/global_defines.xml ]; then
    mkdir -p $R; : > $L
    if dual5g_restore; then say "dual5g: original modem file restored"
    else say "dual5g: COULD NOT restore the modem file; the original stays in $D5G_SD"; cp -r $D5G $D5G_SD/state 2>/dev/null; fi
  fi
  ax_runtime_off || say "aptxhd: could not restore runtime properties; a reboot clears them"
  if [ -f "$AX_UNDO" ]; then
    if ax_cap_off; then say "aptxhd: A2DP offload caps back as they were"
    else
      ax_backup=$AX_UNDO
      if [ ! -e "$V.aptxhd_cap" ] && mv "$AX_UNDO" "$V.aptxhd_cap"; then
        ax_backup=$V.aptxhd_cap
      fi
      say "aptxhd: could not restore A2DP offload caps; backup kept in $ax_backup"
      if ax_saved=$(cat "$ax_backup"); then
        ax_quoted=$(printf '%s\n' "$ax_saved" | sed "s/'/'\\\\''/g")
        say "aptxhd: to restore the saved list as root, run: setprop $AX_PROP '$ax_quoted'"
      else
        say "aptxhd: could not read the saved list from $ax_backup"
      fi
    fi
  fi
  nh_off && say "highlights: notification intelligence settings back to stock"
  rambler_off && say "rambler: Gboard's flag overrides restored"
  un_off && say "usbncm: USB tethering uses RNDIS again"
  lmk_off && say "lmkfix: lmkd's zram compression ratio is back as it was"
  ns_off && say "netspeed: the status bar's network speed is off again"
  wl_off && say "wifilog: Qualcomm's Wi-Fi debug logger runs again"
  up_off && say "uiprotect: the UI apps' memory.low is back to 0"
  aa_off && say "aa60: the Android Auto helper stopped"
  rm -f $AA_DEX $AA_API
  ae_off && say "aaextras: the Android Auto watcher stopped (YouTube's entry is left to YouTube)"
  natroam_off && say "natroam: carrier config overrides removed (national roaming shows again after the next reboot)"
  scan_left && say "Wi-Fi scanning setting restored"   # left off by a driver swap the phone went down in
  # The helpers that work from the folder deleted below: mosey_server's loop (it failed to start it once a second,
  # then every 5 s, until the reboot), the Mosey watcher and the recorder (logcat started again every 10 s). The
  # Wi-Fi crash guard and the mount hiding stay: the S24 driver and the mounts are there until the reboot.
  dk=0; for d in loop moseyheal recorder; do running $d && dk=1; done
  daemon_kill loop moseyheal recorder; pkill mosey_server
  [ $dk = 1 ] && say "helper daemons stopped (AirDrop's Mosey daemon and watcher, the log recorder)"
  ah_off && say "applehotspot: helper stopped; the hotspot drops Apple's Personal Hotspot element at its next start"
  rm -f /dev/s23tweaks_efstool
  rm -f /data/adb/service.d/s23tweaks.sh
  cd /
  [ -f "$AX_UNDO" ] || rm -rf "$V"
  say "done; the next reboot removes what's still mounted"
  case "$0" in /dev/*) rm -f "$0" ;; esac
  exit 0
  ;;
airdrop-test)
  # Record one AirDrop attempt: logcat from now on (the buffers alone cover only minutes on a busy phone)
  # and the kernel log, for $2 seconds while the user shares. Then say which stage it reached: Quick Share
  # used, Mosey started and logging, the Wi-Fi driver's AirDrop link active. The filtered log goes to
  # Download with personal data masked; the verdict also goes in the next report.
  [ "$(id -u)" = 0 ] || { echo "needs root" >&2; exit 1; }
  to_root_cgroup   # the user leaves the module page to share: don't get frozen with the manager app
  secs=${2:-90}; case $secs in ''|*[!0-9]*) secs=90 ;; esac; [ $secs -gt 600 ] && secs=600
  mkdir -p $R /sdcard/Download; sn=$(getprop ro.serialno)
  out=/sdcard/Download/s23-ultra-tweaks-airdrop-$(date +%Y%m%d-%H%M%S).txt; raw=$R/airdrop-test.log; kr=$R/airdrop-test.kmsg
  snap() {
    echo "  Mosey app $(pidof com.google.android.mosey >/dev/null && echo running || echo "not running"), mosey_server $(pidof mosey_server >/dev/null && echo running || echo "not running")," \
      "Mosey service $(service check com.google.android.moseyservice.IMoseyService/default | grep -q ': found' && echo registered || echo "not registered")"
    echo "  Wi-Fi: $(cmd wifi status 2>/dev/null | grep -m1 -oE 'Wifi is (enabled|disabled)'), $(cmd wifi status 2>/dev/null | grep -m1 -oE 'Supplicant state: [A-Z_]+')," \
      "hotspot $(cmd wifi status 2>/dev/null | grep -qiE 'SoftApManager|ROLE_SOFTAP' && echo on || echo off)," \
      "Bluetooth $([ "$(settings get global bluetooth_on)" = 1 ] && echo on || echo off)," \
      "AirDrop modules [$(grep -oE '^(wonder|bwfix) ' /proc/modules | tr -d '\n')]"
    echo "  Nearby flags: $(nearby_live)"
    echo "  Broadcast guard: $(bcast_live)"
    echo "  network interfaces: $(ip -o link 2>/dev/null | awk -F': ' '{ sub(/@.*/, "", $2); print $2 }' | grep -vE '^(lo|dummy|ifb|tunl|gre|erspan|ip_vti|ip6|sit|rmnet|epdg)' | tr '\n' ' ')"
  }
  # the kernel log's last record number now: lines after it are the test's (its clock stops in deep sleep,
  # so a time cut-off against /proc/uptime would drop them)
  k0=$(timeout 1 cat /dev/kmsg 2>/dev/null | tail -n 1 | cut -d, -f2); k0=${k0:-0}
  before=$(snap); ap0=$(pidof com.google.android.mosey)
  logcat -b main,system,events,crash -v threadtime -T "$(date '+%m-%d %H:%M:%S').000" > $raw 2>/dev/null & lp=$!
  echo "recording for $secs s: share a photo with Quick Share > Share with Apple devices now"
  sleep $secs; kill $lp 2>/dev/null; wait $lp 2>/dev/null
  after=$(snap)
  # the test's kernel lines (/dev/kmsg works where dmesg can't; each record is "level,number,microseconds,-;text")
  timeout 1 cat /dev/kmsg 2>/dev/null | awk -v k0=$k0 '{ split($0, a, ","); if (a[2] + 0 > k0 + 0) { t = a[3] / 1000000; sub(/^[^;]*;/, ""); printf "[%10.3f] %s\n", t, $0 } }' > $kr
  ad_verdict $raw $kr "$ap0" "start the test, then share within $secs s"
  { echo "$(date '+%Y-%m-%d %H:%M'), $secs s: $v"
    echo "  Quick Share screens opened $nui, Quick Share lines $nsl, Mosey app lines $napp, mosey_server lines $nsrv (its idle restarts not counted), Mosey app starts $nst, Play services loading Mosey $nreg, incoming AirDrop shares $nin, Nearby restarts $nrs, AirDrop link kernel lines $nk"
    echo "  before:"; echo "$before" | sed 's/^/  /'; echo "  after:"; echo "$after" | sed 's/^/  /'
    echo "  log: $out"; } | scrub > $AD_SUM
  { echo "s23-ultra-tweaks AirDrop test, $(date '+%Y-%m-%d %H:%M:%S %z'), module $(mod_ver), $(getprop ro.product.model) $(getprop ro.build.PDA)"
    echo; cat $AD_SUM
    echo; echo "===== Mosey, Quick Share and Nearby lines (all levels, names in quotes masked) ====="
    rel $raw | sed -E "s/\"[^\"]*\"/<name>/g; s/'[^']*'/<name>/g" | tail -n 4000 | cut -c1-400
    echo; echo "===== crashes during the test (with stack traces) ====="
    # the tag field keeps its colon when the tag fills 8 characters or more ("AndroidRuntime:"); only errors, so
    # libc's property warnings don't push the crash out
    awk '($6 ~ /^(AndroidRuntime|DEBUG|libc):?$/ && $5 ~ /^[EF]$/) || / am_crash/ || (/ am_proc_died/ && /gms|mosey|sharelive/)' $raw | tail -n 400 | cut -c1-300
    echo; echo "===== kernel log during the test ====="
    grep -vE 'Runtime (suspend|resume)|PCI link|MHI state' $kr | tail -n 1500 | cut -c1-300
  } 2>&1 | scrub > $out
  rm -f $raw $kr
  cat $AD_SUM
  echo "$out"
  ;;
report)
  # One text file for bug reports: phone and firmware, what each tweak found, the stock values and files
  # it depends on, the last logs and recent crash summaries. Leaves out the serial number, email
  # addresses, MAC addresses and long numbers (IMEI). Saved in Download; prints its path, and only its path.
  # When the file couldn't be written it prints nothing there and exits 1.
  to_root_cgroup   # the recorder started below must not stay in the manager app's group (frozen or ended with it)
  phone_facts; real_ident; mkdir -p /sdcard/Download
  out=/sdcard/Download/s23-ultra-tweaks-report-$(date +%Y%m%d-%H%M%S).txt
  ver() { dumpsys package $1 2>/dev/null | grep -m1 -oE 'versionName=[^ ]+' | cut -d= -f2; }
  sec() { printf '\n===== %s =====\n' "$1"; }
  sn=$(getprop ro.serialno)
  {
    echo "s23-ultra-tweaks report, $(date '+%Y-%m-%d %H:%M:%S %z')"
    echo "module $(mod_ver)"
    sec phone
    echo "model $rmodel, firmware $build, CSC $rcsc, Android $(getprop ro.build.version.release) (One UI $(o=$(getprop ro.build.version.oneui); echo $((o / 10000)).$((o / 100 % 100)))), patch $(getprop ro.build.version.security_patch)"
    echo "kernel $(uname -r)"
    echo "root: $(/data/adb/ksud -V 2>/dev/null || echo "no KernelSU ksud"), SELinux $(getenforce)"
    echo "apps: Play services $(ver com.google.android.gms) ($gms), Camera $(ver com.sec.android.app.camera), Settings $(ver com.android.settings), Quick Share $(ver com.samsung.android.app.sharelive)"
    echo "SIM operator $(getprop gsm.sim.operator.numeric | cut -d, -f1), free on /data $(df -h /data | awk 'NR == 2 {print $4}')"
    # Quick Share calls itself "S Share" (its China name, the *_chn strings) on some phones after an apply (#44):
    # what Android resolves its resources with, and the region values the app checks (sales code against its China list)
    echo "Quick Share: $(dumpsys package $QS_PKG 2>/dev/null | grep -m1 -oE 'codePath=[^ ]+'); overlays: $(cmd overlay list $QS_PKG 2>/dev/null | grep -E '^\[' | tr '\n' ' ')$(dumpsys package $QS_PKG 2>/dev/null | grep -m1 -E 'overlayPaths|resourceDirs' | sed 's/^ *//')"
    echo "region: sales code $(getprop persist.omc.sales_code)/$(getprop ro.csc.sales_code), country $(getprop ro.csc.countryiso_code), locale $(getprop persist.sys.locale), product_ship $(getprop ro.product_ship)"
    sec "tweaks (available, why not, active)"
    sh $D/tweaks.sh probe | tr '{' '\n' | grep '"id"'
    sec status
    sh $D/tweaks.sh status
    sec "what the tweaks depend on"
    echo "airdrop/wifi7 kernel match: $(kernel_stock && echo yes || { kernel_override && echo "no, allowed by allow-any-kernel" || echo "no (supported: $AIRDROP_FW)"; })"
    echo "camera-feature.xml ($(bound $CF && echo "module's copy" || echo stock)):"
    grep -E 'LOG_VIDEO|PREVIEW_LUT|HORIZONTAL_LOCK|AUTO_FRAMING|MULTI_RECORDING' $CF | sed 's/^ */  /'
    echo "floating_feature.xml ($(bound $FF && echo "module's copy" || echo stock)):"
    grep -oE '<SEC_FLOATING_FEATURE_(CAMERA_CONFIG_(LOG_VIDEO|AUTOFRAMING|VENDOR_LIB_INFO)|GALLERY_SUPPORT_LOG_CORRECT_COLOR|LCD_CONFIG_(VIVIDNESS|VIVIDPLUS|AOD_FULLSCREEN)|BIXBY_CONFIG_BARGEIN_PARAM_MODE|BATTERY_SUPPORT_BSOH_SETTINGS|SETTINGS_SUPPORT_AUTO_POWER_ON_OFF)>[^<]*' $FF |
      sed 's/<SEC_FLOATING_FEATURE_/  /; s/>/=/' | cut -c1-200
    echo "camera driver: $(md5 $TB_LIB) $(bound $TB_LIB && echo "(module's copy, made from $(cat $V/tenbit.src 2>/dev/null))")"
    echo "mounts from the module:"
    awk '$4 ~ /s23tweaks/ || $10 ~ /s23tweaks/ {print "  " $5 " <- " $4 " (" $9 ")"}' /proc/self/mountinfo | sort -u | head -80
    sec display
    echo "screen mode $(settings get system screen_mode_setting) (4 = Vivid, 1 = Natural), vividness $(settings get system vividness_intensity), Adaptive color tone $(settings get system ead_enabled)"
    echo "SurfaceFlinger: $(dumpsys SurfaceFlinger 2>/dev/null | grep -m1 'Current color mode' | sed 's/^ *//'), persist.sys.sf.native_mode $(getprop persist.sys.sf.native_mode)"
    echo "panel white point (sensorRGB) $(cat /sys/class/mdnie/mdnie/sensorRGB 2>/dev/null), night mode $(cat /sys/class/mdnie/mdnie/night_mode 2>/dev/null)"
    sec "AirDrop and Wi-Fi"
    echo "Wi-Fi: $(cmd wifi status 2>/dev/null | grep -m1 -oE 'Wifi is (enabled|disabled)'), $(cmd wifi status 2>/dev/null | grep -m1 -oE 'Wi-Fi standard: [^,]*'), driver $(cat /sys/module/wlan/version 2>/dev/null || grep -m1 -oE '^kiwi_v2 [0-9]+' /proc/modules)"
    echo "last app to switch Wi-Fi on or off (Android keeps only the last one, without a time): $(dumpsys wifi 2>/dev/null | grep -m1 'API name=WifiEnabled:' | sed -E 's/.*packageName=([^ ]*) toggleState=(true|false).*/\1 \2/; s/ true$/ (on)/; s/ false$/ (off)/')"
    echo "kernel log (Wi-Fi driver, AirDrop modules, PCIe), last 25:"
    klog | grep -iE 'wonder|bwfix|mhifix|s23tweaks|kiwi_v2.*(error|fail|assert|crash)|cnss.*(fail|error|crash|assert|ssr|recover)|wlan.*firmware' |
      grep -vE 'Runtime (suspend|resume)|PCI link|MHI state' | tail -n 25 | sed 's/^/  /' | cut -c1-200
    echo "Mosey app: $(pidof com.google.android.mosey >/dev/null && echo running || echo "not running (it starts when Quick Share hands it a share)"); the logs below cover the last $(log_span), so an older start or share isn't in them"
    echo "Nearby flags: $(nearby_live)"
    echo "Broadcast guard: $(bcast_live)"
    if [ -f $AD_SUM ]; then echo "last AirDrop test (tweaks.sh airdrop-test):"; sed 's/^/  /' $AD_SUM
    else echo "no AirDrop test recorded yet: Status > Record an AirDrop test, then try a share while it records"; fi
    echo "Mosey / Quick Share warnings and errors, last 30 (names in quotes masked):"
    logcat -d -v brief 2>/dev/null | grep -E '^[EW]/[^(]*(Mosey|mosey|AirDrop|Awdl|NearbySharing|ShareLive|Wonder)' | grep -v '	at ' |
      sed -E "s/\"[^\"]*\"/<name>/g; s/'[^']*'/<name>/g" | tail -n 30 | sed 's/^/  /' | cut -c1-220
    sec "Galaxy AI secure storage"
    # Samsung's Pass Storage (Now Brief's Personal Data Intelligence, aasaservice) is refused with "Root
    # detected" when system_server sees su at one of StorageManagerService.isRootedDevice's paths. Listed
    # by reading the folders, since KernelSU's su compatibility answers file checks from root itself.
    s=$(nsenter -t $(pidof system_server) -m -- sh -c 'for f in /sbin/su /system/su /system/bin/su /system/xbin/su \
      /system/bin/.ext/.su /data/local/xbin/su /data/local/bin/su /system/sd/xbin/su /system/bin/failsafe/su /data/local/su \
      /system/app/Superuser.apk /system/usr/we-need-root/su-backup /system/xbin/mu; do
      ls -a "${f%/*}" 2>/dev/null | grep -qxF "${f##*/}" && echo "$f"; done' 2>/dev/null | tr '\n' ' ')
    echo "su files the system sees: ${s:-none}"
    echo "Pass Storage log, last 15:"
    logcat -d 2>/dev/null | grep -E 'StorageManagerService: (isDetectedRoot|rooting:)|VoldNativeService: (create|get|unlock)PassStorage|SecureStorage(Adapter|Impl)' |
      tail -n 15 | sed 's/^/  /' | cut -c1-200
    sec "every apply since this boot (seconds since boot)"
    tail -n 150 $HIST 2>/dev/null | cut -c1-220
    sec "tweaks.log (last apply)"
    cat $L 2>/dev/null
    sec "boot.log (last 60 lines)"
    tail -n 60 $V/boot.log 2>/dev/null
    sec "native crashes in the last 2 days (count, newest, process, signal, abort message)"
    for t in $(find /data/tombstones -name 'tombstone_[0-9]*' ! -name '*.pb' -mtime -2 2>/dev/null); do
      printf '%s|%s | %s | %s\n' "$(grep -m1 '^Timestamp' $t | cut -c12-30)" "$(grep -m1 '^Cmdline' $t | cut -c10- | cut -d' ' -f1)" \
        "$(grep -m1 '^signal' $t | cut -d, -f1)" "$(grep -m1 '^Abort message' $t | cut -c16-200)"
    done | sort -r | awk -F'|' '{ k = substr($0, index($0, "|") + 1); n[k]++; if (!(k in t)) { t[k] = $1; o[++m] = k } }
      END { for (i = 1; i <= m; i++) printf "%dx  %s |%s\n", n[o[i]], t[o[i]], o[i] }'
    sec "app crashes (count, newest, app, error)"
    logcat -d -b crash 2>/dev/null | awk '
      / Process: / { p = $0; sub(/.* Process: /, "", p); sub(/,.*/, "", p); t = $1 " " $2; want = 1; next }
      want && /AndroidRuntime: [A-Za-z0-9_.$]+(Exception|Error)/ { e = $0; sub(/.*AndroidRuntime: /, "", e); k = p " | " substr(e, 1, 160)
        n[k]++; last[k] = t; if (!(k in seen)) { seen[k] = 1; o[++m] = k }; want = 0 }
      END { for (i = m; i >= 1; i--) printf "%dx  %s | %s\n", n[o[i]], last[o[i]], o[i] }' | head -n 20
    sec "the last 3 app crashes with their stack traces (first 40 lines each)"
    logcat -d -b crash -v threadtime 2>/dev/null | awk '
      / AndroidRuntime: FATAL EXCEPTION/ { b++; pid[b] = $3; n[b] = 0 }
      b && $3 == pid[b] && $6 ~ /^AndroidRuntime/ { if (n[b]++ < 40) t[b] = t[b] $0 "\n" }
      END { for (i = (b > 3 ? b - 2 : 1); i <= b; i++) printf "%s\n", t[i] }' | cut -c1-300
    sec "recorded log (the module's recorder keeps hours of warnings and AirDrop/Quick Share lines; names in quotes masked)"
    if [ -z "$(rec_files)" ]; then
      if rec_off; then echo "nothing recorded: the recorder is turned off ($V/no-recorder)"
      else echo "nothing recorded yet: the recorder starts at boot and at every apply (started now; the next report will have it)"; fi
    else
      mkdir -p $R; cat $(rec_files) > $R/rec.log; touch $REC/kernel
      echo "covers $(awk 'NF > 5 { print $1, substr($2, 1, 8); exit }' $R/rec.log) to $(tail -n 1 $R/rec.log | cut -c1-14), recorder $(running recorder && echo running || { rec_off && echo "turned off ($V/no-recorder)" || echo "not running (started now)"; })"
      ad_verdict $R/rec.log $REC/kernel "" "no share was tried in this time"
      echo "AirDrop in this time: $v"
      echo "  Quick Share screens opened $nui, Quick Share lines $nsl, Mosey app lines $napp, mosey_server lines $nsrv, Mosey app starts $nst, Play services loading Mosey $nreg, incoming AirDrop shares $nin, Nearby restarts $nrs, AirDrop link kernel lines $nk"
      echo; echo "--- AirDrop, Quick Share and Nearby lines; Wi-Fi and Wallet warnings and errors; crashes; this module (last 3000) ---"
      awk -v p="$apids" '($3 ~ /^[0-9]+$/ && index(p, " " $3 " ")) || /[Mm]osey|[Aa]irdrop|AirDrop|[Aa]wdl|AWDL|NearbySharing|ShareLive|QuickShare|MCFQS|Wonder|setWifiEnabled|same band/ ||
        ($5 ~ /^[EWF]$/ && /[Ww]ifi|wpa_supplicant|[Ww]allet|SPAY|[Ss]pay/) || / (AndroidRuntime|DEBUG) *:|am_crash|am_anr|s23tweaks/ ||
        (/ am_proc_died/ && /gms|mosey|sharelive/)' $R/rec.log |
        awk '!/	at / || $6 ~ /^AndroidRuntime/' | sed -E "s/\"[^\"]*\"/<name>/g; s/'[^']*'/<name>/g" | tail -n 3000 | cut -c1-300
      echo; echo "--- kernel: Wi-Fi and AirDrop lines (last 400) ---"
      tail -n 400 $REC/kernel | cut -c1-300
      rm -f $R/rec.log
    fi
  } 2>&1 | scrub > $out
  rec_start
  [ -s "$out" ] || { echo "couldn't write the report to $out" >&2; exit 1; }
  echo "$out"
  ;;
dual5g-restore)
  # put the modem's original /policyman/global_defines.xml back (also what un-picking dual5g does)
  [ "$(id -u)" = 0 ] || { echo "needs root" >&2; exit 1; }
  mkdir -p $R; L=$R/dual5g-restore.log; : > $L; rm -f $QK   # the next apply reads the modem file again
  dual5g_restore; rc=$?
  cat $L; cat $L >> $V/tweaks.log; exit $rc
  ;;
unflag)
  G=/data/data/com.google.android.gms; DB=$G/databases/phenotype.db; SQ=$AIR/sqlite3; W=$R/gms
  [ -x $SQ ] || { echo "the AirDrop download (with its sqlite3) isn't on the phone; pick AirDrop once to fetch it" >&2; exit 1; }
  [ -f $DB ] || { echo "Play services database not available; flags not changed" >&2; exit 1; }
  rm -rf $W; mkdir -p $W; am force-stop com.google.android.gms
  cp $DB $W/p.db; [ -f $DB-wal ] && cp $DB-wal $W/p.db-wal
  in_list=""
  for f in $NEARBY_FLAGS; do in_list="${in_list:+$in_list, }'$f'"; done
  $SQ $W/p.db "DELETE FROM experiment_states_to_overrides WHERE override_id IN (SELECT override_id FROM flag_overrides WHERE name IN ($in_list) AND account_id=0);
    DELETE FROM flag_overrides WHERE name IN ($in_list) AND account_id=0;
    DELETE FROM experiment_states_to_overrides WHERE override_id IN (SELECT override_id FROM flag_overrides WHERE name='$BCAST_FLAG' AND account_id=0);
    DELETE FROM flag_overrides WHERE name='$BCAST_FLAG' AND account_id=0;
    DELETE FROM experiment_states_to_overrides WHERE override_id IN (SELECT override_id FROM flag_overrides WHERE name='$WR_FLAG' AND account_id=0);
    DELETE FROM flag_overrides WHERE name='$WR_FLAG' AND account_id=0; PRAGMA wal_checkpoint(TRUNCATE);" >/dev/null
  am force-stop com.google.android.gms; cat $W/p.db > $DB && rm -f $DB-wal $DB-shm; sync; rm -rf $W
  rm -f $GMS_MARK $WR_MARK $QK   # the next apply checks the flags in full (quick_plan)
  s23off_all   # the overrides are gone, so Play services gets its own newer snapshots back
  wr_live && cp $WR_SNAP $R/wr.pb && pb_drop_flag $R/wr.pb $WR_FLAG && cat $R/wr.pb > $WR_SNAP; rm -f $R/wr.pb
  # aanewui's ten, if an apply set them (their own writer: database and Android Auto's snapshots)
  [ -f $AN_MARK ] && an_set off && echo "Android Auto's new-look overrides removed"
  echo "Play services flag overrides removed"
  ;;
autostart)
  S=/data/adb/service.d/s23tweaks.sh
  case "$2" in
  on)
    # the module's own service.sh does the boot call; install.sh needs a service.d script
    rm -f $V/boot.skip $V/boot.pending
    if [ $MODULE = 1 ]; then rm -f $S; touch $V/autostart; echo "autostart on: the saved tweaks ($(cat $V/choices 2>/dev/null)) re-apply at every boot"; exit 0; fi
    mkdir -p /data/adb/service.d
    cat > $S <<EOF
#!/system/bin/sh
# s23-ultra-tweaks: re-apply the saved tweaks at boot. KernelSU runs this once DFRoot has rooted the
# phone. Remove with: sh $D/tweaks.sh autostart off
unset ASH_STANDALONE
[ -f $V/autostart ] && /system/bin/nsenter -t 1 -m -- /system/bin/setsid /system/bin/sh $D/tweaks.sh boot </dev/null >/dev/null 2>&1 &
EOF
    chmod 700 $S; touch $V/autostart; echo "autostart on: the saved tweaks ($(cat $V/choices 2>/dev/null)) re-apply at every boot" ;;
  off) rm -f $S $V/autostart $V/boot.pending $V/boot.skip; echo "autostart off" ;;
  *) [ -f $V/autostart ] && { [ $MODULE = 1 ] || [ -f $S ]; } && echo "autostart on" || echo "autostart off" ;;
  esac
  ;;
boot)
  B=$V/boot.log
  blog() { echo "$(date '+%F %T') $*" >> $B; }
  note() { cmd notification post -S bigtext -t "S23 tweaks" s23tweaks "$1" >/dev/null 2>&1; }
  # An earlier computer install's code, left in the state folder with its boot script already gone (the module's
  # installer removes that): nothing runs from it any more. It goes here, before anything below can leave: it was
  # deleted only further down, which a module that never had "Apply at every boot" on doesn't reach, and while
  # it's there removing the module skips the cleanup (uninstall.sh takes that copy for one still in use).
  # Not while something does run from it (the computer installer used it in this boot, and this is a later call
  # of the boot script): the next boot takes it then.
  if [ $MODULE = 1 ] && [ "$D" != "$V" ] && [ -f $V/tweaks.sh ] && [ ! -e /data/adb/service.d/s23tweaks.sh ] &&
     [ -z "$(pgrep -f "$V/tweaks.sh" 2>/dev/null)" ]; then
    rm -rf $V/tweaks.sh $V/files $V/airdrop
  fi
  # No saved picks: nothing to apply and nothing to record (the recorder used to start at every boot of every
  # install). With picks it starts whether or not they apply at boot, so a report has what led up to it.
  t=$(migrate_choices "$(cat $V/choices 2>/dev/null)"); [ -n "$t" ] || exit 0
  # aa60's and aaextras' watchers start at every boot, "Apply at every boot" on or off (aa60 is on by default)
  (aa_boot "$t" </dev/null >/dev/null 2>&1 &)
  [ "$t" = aa60 ] || rec_start   # aa60 alone is the installer's default, not something picked: no recorder for it
  [ -f $V/autostart ] || exit 0
  # KernelSU can run boot scripts more than once per boot (seen with DFRoot's late load): only the
  # first call goes on
  mkdir /dev/s23tweaks_boot.lock 2>/dev/null || exit 0
  to_root_cgroup
  # The module replaces an earlier computer install: drop that copy's code (not its state). Safe
  # only now, at boot, when nothing can still be running from it.
  if [ $MODULE = 1 ] && [ "$D" != "$V" ] && [ -f $V/tweaks.sh ]; then
    rm -rf $V/tweaks.sh $V/files $V/airdrop; rm -f /data/adb/service.d/s23tweaks.sh
  fi
  n=600; until [ "$(getprop sys.boot_completed)" = 1 ]; do n=$((n-1)); [ $n = 0 ] && break; sleep 1; done
  # post-fs-data.sh's fail-safe for uiprotect: this boot got this far after it turned the memory controller on early
  [ "$(getprop sys.boot_completed)" = 1 ] && rm -f $UP_CHK
  sleep 30   # let Wi-Fi, Play services and the launcher settle before swapping the driver
  # Fail-safe against a boot loop: if the last boot's apply never finished (the phone rebooted in the
  # middle) or the Wi-Fi firmware crashed, skip this boot once and say so.
  why=""
  [ -f $V/boot.pending ] && why="the last automatic apply didn't finish"
  [ -f $V/boot.skip ] && why=$(cat $V/boot.skip)
  if [ -n "$why" ]; then
    rm -f $V/boot.pending $V/boot.skip; blog "skipped: $why"
    scan_left   # Wi-Fi scanning, left off by a driver swap the phone went down in: no apply puts it back at this boot
    note "Tweaks not applied at this boot: $why. Apply them from KernelSU > Modules > S23 Ultra Tweaks (or the installer), or reboot to try again."
    exit 0
  fi
  [ -f /dev/s23tweaks_applied ] && { blog "skipped: already applied in this boot"; exit 0; }
  touch $V/boot.pending; sync; blog "applying: $t"
  S23T_BOOT=1 sh $D/tweaks.sh apply "$t"; rc=$?
  rm -f $V/boot.pending
  [ $rc = 3 ] && { blog "skipped: an apply was already running"; exit 0; }
  # (the picks as the apply saved them: it takes one this version doesn't have off the list)
  # the last DONE or FAILED: a step after DONE (the part that finishes in the background) can still fail
  if [ "$(grep -E '^[0-9.]+ (DONE$|FAILED:)' $L | tail -n 1 | cut -d' ' -f2)" = DONE ]; then blog "done"; t=$(migrate_choices "$(cat $V/choices 2>/dev/null)"); note "Applied: ${t:-nothing (none of the saved picks is in this version)}"
  else f=$(grep FAILED $L | tail -1 | cut -d' ' -f2-); blog "failed: $f"; note "Applying the tweaks failed: $f. Details: $L"; fi
  ;;
appupdates)
  # One line per app AirDrop runs on: "<id> <installed versionName> <state> [<store versionName>]".
  # Quick Share: the Galaxy Store's update check (sends only model, sales code, carrier and Android
  # version). Play services: Google has no public check, so its state is "auto" when the Play Store
  # updates apps by itself (Play services then updates without the user) and "unknown" otherwise.
  ver() { dumpsys package $1 2>/dev/null | grep -m1 -oE "version$2=[^ ]+" | cut -d= -f2; }
  qv=$(ver $QS_PKG Name); qc=$(ver $QS_PKG Code)
  if [ -n "$qc" ]; then
    op=$(getprop gsm.sim.operator.numeric | tr ',' '\n' | grep -m1 -E '^[0-9]{5,6}$')
    u="https://vas.samsungapps.com/stub/stubUpdateCheck.as?appId=$QS_PKG&versionCode=$qc&deviceId=$(getprop ro.product.model)&mcc=$(echo $op | cut -c1-3)&mnc=$(echo $op | cut -c4-)&csc=$(getprop ro.csc.sales_code)&sdkVer=$(getprop ro.build.version.sdk)&pd=0"
    mkdir -p $R; x=$R/qs-update.xml; rm -f $x
    if dl "$u" $x 2>/dev/null; then
      sv=$(sed -n 's:.*<versionName>\(.*\)</versionName>.*:\1:p' $x)
      case "$(sed -n 's:.*<resultCode>\(.*\)</resultCode>.*:\1:p' $x)" in
        2) echo "qs $qv update $sv" ;; 1) echo "qs $qv current $sv" ;; *) echo "qs $qv unknown" ;; esac
    else echo "qs $qv unknown"; fi
    rm -f $x
  fi
  gv=$(ver com.google.android.gms Name)
  if [ -n "$gv" ]; then
    grep -q '<boolean name="auto_update_enabled" value="true"' /data/data/com.android.vending/shared_prefs/finsky.xml 2>/dev/null &&
      echo "gms $gv auto" || echo "gms $gv unknown"
  fi
  ;;
storepage)
  # Open the app's page in its store: Quick Share in the Galaxy Store, Play services in the Play Store
  case "$2" in
    qs) am start -a android.intent.action.VIEW -d "samsungapps://ProductDetail/$QS_PKG" -p com.sec.android.app.samsungapps ;;
    gms) am start -a android.intent.action.VIEW -d "market://details?id=com.google.android.gms" -p com.android.vending ;;
    *) echo "usage: tweaks.sh storepage qs|gms" >&2; exit 2 ;;
  esac
  ;;
wifi7page)
  # Samsung ships this page on the S23, but its entry in Wi-Fi Labs is hard-coded as unsupported
  # (WifiLabs7ModeSettingsController.getAvailabilityStatus() returns 3). The page itself has no
  # check. SubSettings isn't exported, so it can only be opened as root/system.
  am start -n com.android.settings/.SubSettings \
    --es :settings:show_fragment com.samsung.android.settings.wifi.develop.WifiLabs7ModeSettingsFragment
  ;;
*) echo "usage: tweaks.sh start|apply \"<tweaks>\" [full] | probe | status | unflag | dual5g-restore | autostart on|off | appupdates | storepage qs|gms | wifi7page"; exit 2 ;;
esac
