#!/bin/sh
# Builds device/files/aahelper.dex, the helpers of the Android Auto tweaks (aa60's s23tweaks.Aa60, aaextras'
# s23tweaks.AaYouTube; run on the phone with app_process). Needs the Android SDK (build-tools 37.0.0, platform
# android-37.0) and a JDK (27, as CI uses; JAVA_HOME or javac on the PATH). The same source gives the same file:
# javac writes no time, and d8 --release no debug info (CI checks the committed copy).
set -e
cd "$(dirname "$0")"
SDK=${ANDROID_HOME:-$HOME/Library/Android/sdk}
BT=$SDK/build-tools/37.0.0; JAR=$SDK/platforms/android-37.0/android.jar
JAVAC=javac; [ -n "${JAVA_HOME:-}" ] && JAVAC=$JAVA_HOME/bin/javac
O=$(mktemp -d); trap 'rm -rf $O' EXIT
"$JAVAC" --release 17 -classpath $JAR -d $O/c s23tweaks/*.java
$BT/d8 --release --min-api 34 --lib $JAR --output $O $(find $O/c -name '*.class' | LC_ALL=C sort)
cp $O/classes.dex ../../device/files/aahelper.dex
ls -l ../../device/files/aahelper.dex
