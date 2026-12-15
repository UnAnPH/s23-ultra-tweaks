# s23-ultra-tweaks: KernelSU install-time script. KernelSU's installer sources this (BusyBox ash)
# after it has unpacked the zip to $MODPATH. It changes nothing on the phone except the module
# folder, /data/adb/s23tweaks (created) and an old installer's boot script (removed, see below).

V=/data/adb/s23tweaks            # state: picks, logs, Play services backup (kept across updates)
OLD_BOOT=/data/adb/service.d/s23tweaks.sh

model=$(getprop ro.product.model)
build=$(getprop ro.build.PDA)
csc=$(getprop ro.csc.sales_code)
android=$(getprop ro.build.version.release)
kern=$(uname -r)

ui_print "- Phone: $model, firmware $build ($csc), Android $android"
case "$model" in
  SM-S918*|SC-52D) ;;   # SC-52D: the Docomo S23 Ultra (#127)
  *) abort "! This module is for the Galaxy S23 Ultra (SM-S918*), not $model" ;;
esac

# The firmware the AirDrop/Wi-Fi 7 modules are checked against (tweaks.sh is the single source)
kb=$(sed -n 's/^AIRDROP_KBASE=\([^ #]*\).*/\1/p' "$MODPATH/tweaks.sh" | head -n 1)
fws=$(sed -n 's/^AIRDROP_FW="\([^"]*\)".*/\1/p' "$MODPATH/tweaks.sh" | head -n 1); ok=0
for f in $fws; do [ "$kern" = "$kb$f" ] && ok=1; done
if [ $ok = 1 ]; then
  ui_print "- AirDrop / Wi-Fi 7: the kernel modules match this kernel"
else
  ui_print "! AirDrop / Wi-Fi 7 need firmware ${fws:-unknown};"
  ui_print "!   this phone runs $kern. Those two stay unavailable; the other tweaks still work."
fi

# Permissions: directories 755, files 644, the scripts 755. The zip holds only scripts; each tweak's
# files are downloaded from GitHub when it's first applied.
set_perm_recursive "$MODPATH" 0 0 0755 0644
for f in tweaks.sh post-fs-data.sh service.sh action.sh uninstall.sh; do set_perm "$MODPATH/$f" 0 0 0755; done

mkdir -p "$V"

# An earlier computer (install.sh) install keeps its own boot script in service.d. The module's
# service.sh replaces it; the saved picks, autostart setting and backups in $V stay.
if [ -f "$OLD_BOOT" ]; then
  rm -f "$OLD_BOOT"
  ui_print "- Removed the computer installer's boot script; the module now does the boot apply"
fi
# (an apply with nothing picked saves an empty list: nothing to say about it)
picks=$(cat "$V/choices" 2>/dev/null); picks=$(echo $picks)
if [ -n "$picks" ]; then
  ui_print "- Saved picks kept: $picks"
  [ -f "$V/autostart" ] && ui_print "- Turn features back on after a restart is on: they re-apply after the reboot"
fi

ui_print "- Next: reboot, then open KernelSU > Modules > S23 Ultra Tweaks"
ui_print "  and tap the page icon to choose tweaks. Tweaks that need files"
ui_print "  download them from GitHub when applied (Wi-Fi recommended)."
