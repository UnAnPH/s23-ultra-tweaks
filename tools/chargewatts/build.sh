#!/usr/bin/env bash
# chargewatts: build a patched SystemUI.apk or AOD (com.samsung.android.app.aodservice) APK, and the payload the
# phone needs to rebuild it.
#   tools/chargewatts/build.sh systemui SystemUI.apk <outdir>
#   tools/chargewatts/build.sh aod base.apk <outdir>
# Needs apktool (its bundled smali), a JDK, and the Android SDK (android.jar, d8). It takes the newest of each it
# finds; APKTOOL=<apktool jar>, ANDROID_HOME=<sdk>, ANDROID_JAR=<android.jar> and D8=<d8> pick others, and
# XMX=6g gives Java more memory than the default 3g.
#   systemui: one call in KeyguardSecIndicationController.addInitialIndication() (hook.py), the lock screen line,
#             one in ChargingNotification$show$1.run() (noticehook.py), the charging notification's text, and one
#             in WifiRepositoryImpl.toWifiNetworkModel() (wifihook.py), the Wi-Fi 7 status icon (wifi7icon tweak)
#   aod:      the AOD's time-to-full line (aodhook.py); AOD runs as a plugin inside SystemUI's process
# The three SystemUI hooks call S23Wifi7, which checks a flag the module writes for each tweak, so one patched
# SystemUI serves both the chargewatts and wifi7icon tweaks and either can be off. The AOD hook calls S23Watts
# directly and has no flag: without chargewatts the module takes the patched AOD copy off instead.
# The helpers (S23Wifi7 and S23Watts for systemui, S23Watts for aod) go in a new classes<N>.dex. The patched APK keeps every stock byte up to the APK Signing Block
# (mkapk.py), so the payload is just the tail: the phone rebuilds it as head -c <keep> stock + tail, checks the md5.
# Writes into <outdir>, under the names the phone reads: SystemUI.apk/.tail/.row for systemui, and
# AOD-<patched md5>.apk/.tail/.row for aod (several AOD builds live side by side), plus a .buildinfo naming the
# tools used. tools/chargewatts/pack.py then checks each tail against the .apk next to it, packs the tails into
# the payload and prints its PAYLOADS line.
set -euo pipefail
die() { printf 'Error: %s\n' "$*" >&2; exit 1; }
[ $# = 3 ] || { echo "usage: build.sh systemui|aod <apk> <outdir>" >&2; exit 2; }
case $1 in systemui|aod) ;; *) echo "usage: build.sh systemui|aod <apk> <outdir>" >&2; exit 2 ;; esac
[ -f "$2" ] || die "no such file: $2"
D=$(cd "$(dirname "$0")" && pwd); KIND=$1; APK=$(cd "$(dirname "$2")" && pwd)/$(basename "$2"); O=$(mkdir -p "$3" && cd "$3" && pwd)
newest() { ls -d "$@" 2>/dev/null | sort -V | tail -n 1 || true; }   # the newest of the paths that exist, or nothing
first() { awk -v p="$1" '$0 ~ p && !f { print; f = 1 }'; }             # first matching line; reads all its input
# classfile <--include=Name.smali> <pattern>: the decoded smali file declaring that class, or nothing. grep finding
# nothing mustn't end the script here (pipefail): the caller says which class is missing.
classfile() { { grep -rl "$1" "$2" "$W/at" || true; } | first .; }

APKTOOL=${APKTOOL:-$(newest /opt/homebrew/Cellar/apktool/*/libexec/apktool_*.jar /usr/local/Cellar/apktool/*/libexec/apktool_*.jar /home/linuxbrew/.linuxbrew/Cellar/apktool/*/libexec/apktool_*.jar)}
if [ -z "$APKTOOL" ] && command -v apktool >/dev/null; then
  a=$(dirname "$(command -v apktool)")/apktool.jar; if [ -f "$a" ]; then APKTOOL=$a; fi
fi
[ -n "$APKTOOL" ] || die "apktool's jar not found (looked in Homebrew's Cellar and next to apktool on PATH); set APKTOOL=/path/to/apktool_<version>.jar"
[ -f "$APKTOOL" ] || die "APKTOOL=$APKTOOL is not a file"
SDK=${ANDROID_HOME:-${ANDROID_SDK_ROOT:-}}
if [ -z "$SDK" ]; then for d in "$HOME/Library/Android/sdk" "$HOME/Android/Sdk"; do if [ -d "$d" ]; then SDK=$d; break; fi; done; fi
AJ=${ANDROID_JAR:-$(newest "$SDK"/platforms/android-*/android.jar)}
[ -f "$AJ" ] || die "no platforms/android-*/android.jar under ${SDK:-an Android SDK (none found)}; install an SDK platform, or set ANDROID_HOME or ANDROID_JAR"
D8=${D8:-$(newest "$SDK"/build-tools/*/d8)}
[ -x "$D8" ] || die "no build-tools/*/d8 under ${SDK:-an Android SDK (none found)}; install the SDK build-tools, or set ANDROID_HOME or D8"
for t in java javac unzip; do command -v $t >/dev/null || die "$t not found"; done
PY=${PY:-python3}; XMX=${XMX:-3g}; W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
md5() { if command -v md5sum >/dev/null; then md5sum "$1" | cut -d' ' -f1; else command md5 -q "$1"; fi; }   # macOS: without command this calls itself

java -Xmx"$XMX" -jar "$APKTOOL" d -r --no-assets -f -o "$W/at" "$APK" >/dev/null
# The hooks go on a stock APK only. One pulled from a phone while the tweak is on is our patched copy: it
# already carries the helper class, and hooking it again would call the helper twice.
n=$(find "$W/at" \( -name 'S23Watts*.smali' -o -name 'S23Wifi7*.smali' \) | wc -l | tr -d ' ')
[ "$n" = 0 ] || die "$2 is already patched (it holds the S23Watts/S23Wifi7 helper): give the stock APK (pull it after a reboot with chargewatts and wifi7icon unpicked, or take it from the firmware)"
mkdir -p "$W/src"
case $KIND in
  systemui)
    K=$(classfile --include=KeyguardSecIndicationController.smali '^\.class .*Lcom/android/systemui/statusbar/KeyguardSecIndicationController;')
    [ -n "$K" ] || { echo "KeyguardSecIndicationController not found" >&2; exit 1; }
    "$PY" -I "$D/hook.py" "$K"; PKG=com/android/systemui/statusbar
    C=$(classfile --include='ChargingNotification$show$1.smali' '^\.class .*Lcom/android/systemui/power/feature/charginginfo/ChargingNotification\$show\$1;')
    [ -n "$C" ] || { echo 'ChargingNotification$show$1 not found' >&2; exit 1; }
    "$PY" -I "$D/noticehook.py" "$C"; K="$K
$C"
    R7=$(classfile --include=WifiRepositoryImpl.smali '^\.class .*Lcom/android/systemui/statusbar/pipeline/wifi/data/repository/prod/WifiRepositoryImpl;')
    [ -n "$R7" ] || { echo "WifiRepositoryImpl not found" >&2; exit 1; }
    "$PY" -I "$D/wifihook.py" "$R7"; K="$K
$R7"
    cp "$D/S23Watts.java" "$D/S23Wifi7.java" "$W/src/" ;;
  aod)
    K=$("$PY" -I "$D/aodhook.py" "$W/at" | tee /dev/stderr | sed -n 's/^hooked .* returns in //p'); PKG=s23tweaks
    sed 's/^package com\.android\.systemui\.statusbar;/package s23tweaks;/' "$D/S23Watts.java" > "$W/src/S23Watts.java" ;;
esac
javac -cp "$APKTOOL" -d "$W/asm" "$D/Asm.java"
DEX=""; PIDS=""   # reassemble each smali_classesN that holds a hooked class -> classesN.dex, side by side
for SD in $(echo "$K" | while IFS= read -r f; do echo "$W/at/$(echo "${f#"$W"/at/}" | cut -d/ -f1)"; done | sort -u); do
  N=${SD##*/smali_classes}; [ "$N" != "$SD" ] || N=""
  java -Xmx"$XMX" -cp "$APKTOOL:$W/asm" Asm "$SD" "$W/classes$N.dex" 29 & PIDS="$PIDS $!"
  DEX="$DEX classes$N.dex=$W/classes$N.dex"
done
for p in $PIDS; do wait "$p" || die "couldn't reassemble the hooked smali (the error is above; XMX=6g gives Java more memory)"; done
javac -encoding UTF-8 --release 11 -cp "$AJ" -d "$W/cls" "$W/src"/*.java
mkdir -p "$W/helper"; "$D8" --release --min-api 30 --lib "$AJ" --output "$W/helper" "$W/cls/$PKG"/*.class
last=$(unzip -Z1 "$APK" 'classes*.dex' | sed 's/classes\([0-9]*\)\.dex/\1/' | sed 's/^$/1/' | sort -n | tail -n 1)
H=classes$((last + 1)).dex
keep=$("$PY" -I "$D/mkapk.py" "$APK" "$W/out.apk" "$W/tail" $DEX "$H=$W/helper/classes.dex" | sed -n 's/^stock kept up to \([0-9]*\) .*/\1/p')
[ -n "$keep" ] || die "mkapk.py didn't say how many stock bytes it kept"
sm=$(md5 "$APK"); pm=$(md5 "$W/out.apk")
# the phone looks an AOD tail up by its patched md5 (AOD-<md5>.tail), SystemUI's as SystemUI.tail
if [ $KIND = aod ]; then NAME=AOD-$pm; else NAME=SystemUI; fi
mv "$W/out.apk" "$O/$NAME.apk"; cp "$W/tail" "$O/$NAME.tail"; echo "$KIND $sm $pm $keep" > "$O/$NAME.row"
# what made it: another apktool, JDK, android.jar or d8 can give other bytes, so a rebuild needs these to match
{ echo "row: $KIND $sm $pm $keep"
  echo "input: $(basename "$APK")"
  echo "apktool: $(basename "$APKTOOL")"
  echo "java: $(java -version 2>&1 | first version)"
  echo "javac: $(javac -version 2>&1 | first javac)"
  echo "android.jar: $(basename "$(dirname "$AJ")")"
  echo "d8: build-tools $(basename "$(dirname "$D8")")"
  echo "python: $("$PY" --version 2>&1 | first Python)"
  echo "tools: $(git -C "$D" describe --always --dirty 2>/dev/null || echo "not a git checkout")"
} > "$O/$NAME.buildinfo"
echo "row: $KIND $sm $pm $keep"
echo "wrote $O/$NAME.apk, .tail, .row and .buildinfo"
