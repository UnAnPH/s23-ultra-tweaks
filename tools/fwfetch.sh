#!/usr/bin/env bash
# Download a Samsung firmware from Samsung's servers and copy files out of its images (Linux; run by
# .github/workflows/inputs.yml, which turns payloads/inputs.txt into the `inputs` release).
#   tools/fwfetch.sh <model> <region> <version> <work dir> <out dir> <image>:<path> ...
# <version> is the PDA/CSC/MODEM/... string `samloader check-update -a` prints. <image> is a dynamic
# partition in super.img (system, vendor, system_ext, product, odm, vendor_dlkm, system_dlkm) or another image
# in the firmware's tars (boot, prism, optics, ...); <path> is a file in it, or empty for the image itself.
# Each lands at <out dir>/<image>/<path> (<out dir>/<image>.img for a whole image).
# Needs samloader (samloader-rs) on PATH, unzip, GNU tar, lz4, simg2img, fsck.erofs (erofs-utils) and debugfs.
set -euo pipefail
die() { printf 'Error: %s\n' "$*" >&2; exit 1; }
[ $# -ge 6 ] || { sed -n '2,10p' "$0" | sed 's/^# \{0,1\}//'; exit 1; }
ROOT=$(cd "$(dirname "$0")/.." && pwd)
MODEL=$1 REGION=$2 VERSION=$3 W=$4 OUT=$5; shift 5
SUPER="system vendor system_ext product odm vendor_dlkm system_dlkm"
mkdir -p "$W" "$OUT"; W=$(cd "$W" && pwd); OUT=$(cd "$OUT" && pwd)

# 1. the firmware zip (samloader decrypts it while downloading)
if ! ls "$W"/dl/*.zip >/dev/null 2>&1; then
  mkdir -p "$W/dl"; samloader download -m "$MODEL" -r "$REGION" -v "$VERSION" -d "$W/dl"
fi
Z=$(ls "$W"/dl/*.zip | head -n 1)
unzip -Z1 "$Z" | grep -q "^AP_${VERSION%%/*}_" || die "$Z has no AP_${VERSION%%/*}_* tar: not that firmware"

# 2. the images the requested files are in
imgs=""; for a; do i=${a%%:*}; case " $imgs " in *" $i "*) ;; *) imgs="$imgs $i" ;; esac; done
need_super=0; members=""
for i in $imgs; do
  case " $SUPER " in *" $i "*) need_super=1 ;; *) members="$members $i.img.lz4 $i.img" ;; esac
done
[ $need_super = 1 ] && members="$members super.img.lz4"
mkdir -p "$W/img"
for tarf in $(unzip -Z1 "$Z" | grep -E '\.tar(\.md5)?$'); do
  # GNU tar exits 2 for members that aren't in this tar; each image is checked for below
  unzip -p "$Z" "$tarf" | tar -xf - -C "$W/img" $members 2>/dev/null || true
done
rm -f "$Z"   # extracted; the zip is as big as the images
for f in "$W"/img/*.lz4; do [ -e "$f" ] || continue; lz4 -dqf --rm "$f" "${f%.lz4}"; done
desparse() {   # an Android sparse image (magic 0xed26ff3a) to a raw one, in place
  if [ "$(head -c 4 "$1" | od -An -tx4 | tr -d ' ')" = ed26ff3a ]; then simg2img "$1" "$1.raw" && mv "$1.raw" "$1"; fi
}
if [ $need_super = 1 ]; then
  [ -f "$W/img/super.img" ] || die "no super.img in $Z"
  desparse "$W/img/super.img"
  want=""; for i in $imgs; do case " $SUPER " in *" $i "*) want="$want $i" ;; esac; done
  python3 -I "$ROOT/tools/lpunpack.py" "$W/img/super.img" "$W/img" $want
  rm -f "$W/img/super.img"
fi

# 3. the files
fstype() {   # erofs: 0xe0f5e1e2 at 1024; ext4: 0xef53 at 1080
  if [ "$(dd if="$1" bs=1 skip=1024 count=4 2>/dev/null | od -An -tx4 | tr -d ' ')" = e0f5e1e2 ]; then echo erofs
  elif [ "$(dd if="$1" bs=1 skip=1080 count=2 2>/dev/null | od -An -tx2 | tr -d ' ')" = ef53 ]; then echo ext4
  else echo unknown; fi
}
for a; do
  i=${a%%:*}; p=${a#*:}; img=$W/img/$i.img
  [ -f "$img" ] || die "no $i image in $Z"
  if [ -z "$p" ]; then ln -f "$img" "$OUT/$i.img" 2>/dev/null || cp "$img" "$OUT/$i.img"; echo "$i.img"; continue; fi
  desparse "$img"
  case $(fstype "$img") in
    erofs) [ -d "$W/x/$i" ] || { mkdir -p "$W/x/$i"; fsck.erofs --extract="$W/x/$i" "$img" >/dev/null; }
           [ -f "$W/x/$i/$p" ] || die "$i has no $p"
           mkdir -p "$(dirname "$OUT/$i/$p")"; cp "$W/x/$i/$p" "$OUT/$i/$p" ;;
    ext4)  mkdir -p "$(dirname "$OUT/$i/$p")"
           debugfs -R "dump -p /$p $OUT/$i/$p" "$img" 2>/dev/null; [ -s "$OUT/$i/$p" ] || die "$i has no $p" ;;
    *)     die "$i.img: unknown filesystem" ;;
  esac
  echo "$i/$p"
done
