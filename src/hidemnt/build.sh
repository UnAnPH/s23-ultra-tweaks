#!/usr/bin/env bash
# Builds device/files/hidemnt (static arm64 for the phone) with the Android NDK.
#   NDK=~/Library/Android/sdk/ndk/<ver> src/hidemnt/build.sh
set -euo pipefail
D=$(cd "$(dirname "$0")" && pwd)
NDK=${NDK:-$( (ls -d "$HOME"/Library/Android/sdk/ndk/* "$HOME"/Android/Sdk/ndk/* 2>/dev/null || true) | sort -V | tail -n 1)}
CC=$(ls "$NDK"/toolchains/llvm/prebuilt/*/bin/aarch64-linux-android34-clang | head -n 1)
"$CC" -O2 -static -s -Wall -Wextra -o "$D/../../device/files/hidemnt" "$D/hidemnt.c"
# .comment names the compiler build, which differs between the NDK's Linux and macOS hosts; dropping it
# makes the binary the same on both (tools/ci-native.sh compares the committed copy with a CI build)
"$(dirname "$CC")/llvm-objcopy" --remove-section=.comment "$D/../../device/files/hidemnt"
echo "Built device/files/hidemnt"
