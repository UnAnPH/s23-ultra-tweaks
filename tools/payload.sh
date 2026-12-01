#!/usr/bin/env bash
# Builds one payload from its recipe and pinned inputs, as CI does (.github/workflows/payloads.yml).
#   tools/payload.sh payloads/<recipe>.sh <out dir>
# A recipe sets PAYLOAD (its file in the payloads release; with SPLIT=<bytes>, the base name of a tar cut
# into .partaa, .partab, ...), KEY (its PAYLOADS key, default the name up to the first -), INPUTS (names from payloads/inputs.txt) and defines build(), which writes the
# payload's files into $OUT from $IN/<input name> ($W is scratch space; the working folder is the repo).
# Inputs come from $INPUTS_CACHE (default ~/.cache/s23tweaks-inputs) or the inputs release, checked by SHA-256.
# Writes the payload file(s) and <out dir>/status, one of:
#   reproduced  device/tweaks.sh pins this payload, and the build is byte-identical to the pin
#   same-files  pinned, the published tarball differs from the build, but every file in it is identical
#   differs     pinned, and the files differ: the published payload isn't what its recipe builds (exit 1)
#   new         not in PAYLOADS yet; the lines to add are printed
set -euo pipefail
die() { printf 'Error: %s\n' "$*" >&2; exit 1; }
[ $# = 2 ] || { sed -n '2,13p' "$0" | sed 's/^# \{0,1\}//'; exit 1; }
ROOT=$(cd "$(dirname "$0")/.." && pwd); cd "$ROOT"
RECIPE=$1; mkdir -p "$2"; OUTDIR=$(cd "$2" && pwd)
INPUTS_URL=https://github.com/dtechterminal/s23-ultra-tweaks/releases/download/inputs
PAYLOAD_URL=$(sed -n 's/^PAYLOAD_URL=//p' device/tweaks.sh | head -n 1)
CACHE=${INPUTS_CACHE:-$HOME/.cache/s23tweaks-inputs}
if command -v sha256sum >/dev/null; then sha() { sha256sum "$1" | cut -d' ' -f1; }; else sha() { shasum -a 256 "$1" | cut -d' ' -f1; }; fi
dl() { curl -fsSL --retry 3 -o "$2" "$1"; }
pinned() {   # the SHA-256 PAYLOADS pins for a file name, or nothing
  python3 -I - "$1" <<'PY'
import re, sys
s = open('device/tweaks.sh').read()
for line in re.search(r'^PAYLOADS="(.*?)"$', s, re.M | re.S).group(1).splitlines():
    f = line.split()
    if len(f) >= 3 and f[1] == sys.argv[1]:
        print(f[2])
PY
}

W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
IN=$W/in; OUT=$W/out; mkdir -p "$IN" "$OUT" "$CACHE"
PAYLOAD=""; KEY=""; SPLIT=""; INPUTS=""
build() { die "$RECIPE defines no build()"; }
put() {   # recipe helper: put <input name> <path in the payload>, an unchanged copy of the input (mode 644)
  mkdir -p "$(dirname "$OUT/$2")"; cp "$IN/$1" "$OUT/$2"; chmod 644 "$OUT/$2"
}
. "$RECIPE"
[ -n "$PAYLOAD" ] || die "$RECIPE sets no PAYLOAD"

for n in $INPUTS; do
  set -- $(python3 -I tools/inputs.py where "$n"); s=$1; signer=${2:-}
  [ "$s" != - ] || die "input $n isn't pinned in payloads/inputs.txt yet"
  c=$CACHE/$s
  if [ "$(sha "$c" 2>/dev/null)" != "$s" ]; then
    echo "input $n: downloading"; dl "$INPUTS_URL/$s" "$c.part" || die "input $n ($s) isn't in the inputs release"
    [ "$(sha "$c.part")" = "$s" ] || { rm -f "$c.part"; die "input $n doesn't match its SHA-256"; }
    mv "$c.part" "$c"
  fi
  if [ -n "$signer" ]; then   # an uploaded APK: it must carry the pinned signing certificate
    as=$(ls "${ANDROID_HOME:-$HOME/Library/Android/sdk}"/build-tools/*/apksigner 2>/dev/null | sort -V | tail -n 1)
    [ -n "$as" ] || die "input $n: apksigner not found (set ANDROID_HOME) to check its signer"
    "$as" verify --print-certs "$c" 2>/dev/null | grep -q "Signer #1 certificate SHA-256 digest: $signer\|Signer: certificate SHA-256 digest: $signer" ||
      die "input $n isn't signed with certificate $signer"
  fi
  mkdir -p "$(dirname "$IN/$n")"; ln -sf "$c" "$IN/$n"
done
echo "building $PAYLOAD ($RECIPE)"
build
[ -n "$(ls -A "$OUT")" ] || die "$RECIPE built nothing"

rm -f "$OUTDIR/${PAYLOAD}"*
if [ -n "$SPLIT" ]; then python3 -I tools/pack.py split "$OUT" "$OUTDIR/$PAYLOAD" "$SPLIT"; files=$(cd "$OUTDIR" && ls "$PAYLOAD".part* | sort)
else python3 -I tools/pack.py tgz "$OUT" "$OUTDIR/$PAYLOAD"; files=$PAYLOAD; fi
key=${KEY:-${PAYLOAD%%-*}}; status=reproduced; lines=""
for f in $files; do
  s=$(sha "$OUTDIR/$f"); lines="$lines$key $f $s"$'\n'; p=$(pinned "$f")
  if [ -z "$p" ]; then status=new; elif [ "$p" != "$s" ] && [ $status = reproduced ]; then status=compare; fi
done
printf '%s' "$lines" > "$OUTDIR/payloads-lines.txt"
if [ $status = compare ]; then   # pinned, different bytes: compare the files with the published payload
  mkdir -p "$W/pub"
  for f in $files; do
    # pinned (by hand, before CI built payloads) but never published: nothing to compare with; CI's line replaces the pin
    dl "$PAYLOAD_URL/$f" "$W/pub/$f" || { status=unpublished; break; }
    [ "$(sha "$W/pub/$f")" = "$(pinned "$f")" ] || die "the published $f doesn't match its pin"
  done
fi
if [ $status = compare ]; then
  (cd "$W/pub" && python3 -I "$ROOT/tools/pack.py" manifest $files) > "$W/pub.txt"
  (cd "$OUTDIR" && python3 -I "$ROOT/tools/pack.py" manifest $files) > "$W/new.txt"
  if cmp -s "$W/pub.txt" "$W/new.txt"; then status=same-files
  else status=differs; echo "files that differ (- published, + built):"; diff "$W/pub.txt" "$W/new.txt" | grep '^[<>]' | sed 's/^</-/; s/^>/+/'; fi
fi
echo $status > "$OUTDIR/status"
case $status in
  reproduced) echo "$PAYLOAD: byte-identical to its PAYLOADS pin" ;;
  same-files) echo "$PAYLOAD: the same files as the published payload (only the tarball differs)" ;;
  new)        echo "$PAYLOAD: not in PAYLOADS yet. Lines for device/tweaks.sh:"; cat "$OUTDIR/payloads-lines.txt" ;;
  unpublished) echo "$PAYLOAD: pinned to other bytes, and not in the payloads release. Test this build, then replace the pin with:"; cat "$OUTDIR/payloads-lines.txt" ;;
  differs)    echo "::error::$PAYLOAD: the published payload isn't what $RECIPE builds"; exit 1 ;;
esac
