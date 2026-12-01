#!/usr/bin/env bash
# Pull-request policy, run by CI:  tools/ci-policy.sh <base commit> <true|false: the PR comes from a fork>
# Contributors send source and patches. The binaries the module ships are built by CI from in-tree source
# (tools/ci-build.sh), and tweak payloads are hosted on this repository's releases, never on a fork's.
set -euo pipefail
BASE=$1; FORK=${2:-true}
ROOT=$(cd "$(dirname "$0")/.." && pwd); cd "$ROOT"
OFFICIAL=https://github.com/dtechterminal/s23-ultra-tweaks/releases/download/
fail=0; err() { echo "::error::$*"; fail=1; }
built=$(tools/ci-build.sh --list)

# 1. Binary files added or modified. The CI-built ones are allowed: tools/ci-build.sh checks them against source.
while IFS=$'\t' read -r add _ path; do
  [ "$add" = - ] || continue
  echo "$built" | grep -qxF "$path" && continue
  if [ "$FORK" = true ]; then
    err "$path is a binary file. Contributor pull requests carry source only; binaries are built by CI from in-tree source."
  else
    echo "::notice::$path: binary file changed on a maintainer branch"
  fi
done < <(git diff --numstat --no-renames --diff-filter=AM "$BASE...HEAD")

# 2. PAYLOADS rows ("tweak file sha256 [url]") whose download URL isn't this repository's releases.
while read -r url; do
  case $url in "$OFFICIAL"*) ;; *) err "a PAYLOADS row downloads from $url. Payloads are hosted on this repository's releases." ;; esac
done < <(git diff -U0 "$BASE...HEAD" -- device/tweaks.sh | sed -n 's/^+\([^+]\)/\1/p' |
         awk 'NF >= 4 && $2 ~ /\.tar\.gz$/ && length($3) == 64 && $3 ~ /^[0-9a-f]+$/ {print $4}')

[ $fail = 0 ] && echo "policy: ok"
exit $fail
