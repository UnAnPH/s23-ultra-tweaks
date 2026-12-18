#!/usr/bin/env bash
# Builds every file the module ships that is made from in-tree source, as CI does (Linux or macOS):
#   tools/ci-build.sh [<base commit>]   build them all and compare with the committed copies
#   tools/ci-build.sh --list            print the files it builds
# Native binaries need NDK (an Android NDK, 28.2.13676358). APKs need ANDROID_HOME (build-tools 37.0.0,
# platform android-37.0), a JDK (27) and the signing key at ~/.android/debug.keystore; without the key
# (pull requests from forks get no secrets) they're skipped. A dex (unsigned) needs the same SDK and JDK, no key. These versions give byte-identical output on
# Linux and macOS. A committed copy that differs from its build is an error when it changed since
# <base commit> (a binary that doesn't match its source), and a warning otherwise (the copy is stale; release
# zips are built from the CI build anyway).
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd); cd "$ROOT"
# kind:src/<dir>:the file its build.sh writes
TARGETS="ndk:hidemnt:device/files/hidemnt ndk:omcdec:device/files/omcdec ndk:efstool:device/files/efstool
ndk:c2pashim:device/files/libC2paDps-shim.so apk:aicorestub:device/files/aicore-stub.apk apk:aodbright:device/files/aodbright.apk
dex:aahelper:device/files/aahelper.dex"
if [ "${1:-}" = --list ]; then for t in $TARGETS; do echo "${t#*:*:}"; done; exit 0; fi
BASE=${1:-}
fail=0
for t in $TARGETS; do
  kind=${t%%:*}; rest=${t#*:}; src=${rest%%:*}; out=${rest#*:}
  case $kind in
    ndk) [ -n "${NDK:-}" ] && [ -d "$NDK" ] || { echo "::error::NDK must name an Android NDK directory"; exit 1; } ;;
    apk) [ -n "${ANDROID_HOME:-}" ] || { echo "::error::ANDROID_HOME must name the Android SDK"; exit 1; }
         [ -f "$HOME/.android/debug.keystore" ] || { echo "::notice::$out: no signing key here (fork pull request?); not built"; continue; } ;;
    dex) [ -n "${ANDROID_HOME:-}" ] || { echo "::error::ANDROID_HOME must name the Android SDK"; exit 1; } ;;
  esac
  case $src in
    aodbright) sh "src/$src/build.sh" "$ROOT/device/files" ;;   # it writes into the folder it's given
    *) bash "src/$src/build.sh" ;;
  esac
  if git diff --quiet -- "$out"; then echo "$out: matches the committed copy"; continue; fi
  if [ -n "$BASE" ] && ! git diff --quiet "$BASE...HEAD" -- "$out"; then
    echo "::error file=$out::$out is changed here but doesn't match what src/$src/build.sh builds"; fail=1
  else
    echo "::warning file=$out::$out is stale against src/$src (release zips use the CI build)"
  fi
done
exit $fail
