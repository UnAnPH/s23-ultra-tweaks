#!/usr/bin/env bash
# Prepare and verify a module release (macOS or Linux). It never pushes, tags or publishes anything: it ends
# by printing the steps left to do by hand.
#   tools/release.sh vX.Y.Z
# First write the "## vX.Y.Z" section at the top of CHANGELOG.md and the "- **vX.Y.Z**: ..." bullet at the top
# of README.md's "What's new", upload any new payload files to the payloads release, and commit. Then this:
#   1. refuses uncommitted or untracked files, ignored files in the folders the zip is made from, an existing
#      vX.Y.Z tag, a versionCode not above every released one, and a missing CHANGELOG section or README bullet
#   2. writes the version into module/module.prop (version; versionCode = X*1000 + Y*100 + Z),
#      module/update.json (version, versionCode, zipUrl) and install.sh (VERSION=); a tree that already
#      carries it there (the version was set early) is left as it is
#   3. runs tools/check.py --release: every check, plus each PAYLOADS file against the payloads release
#      (name and SHA-256, one read-only `gh api` call)
#   4. builds out/s23-ultra-tweaks-vX.Y.Z.zip with module/build.sh and saves the release notes next to it
# If a check or the build fails, the version files go back as they were, so it can simply be run again.
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd); cd "$ROOT"
die() { printf 'Error: %s\n' "$*" >&2; exit 1; }
[ $# = 1 ] || { sed -n '2,15p' "$0" | sed 's/^# \{0,1\}//'; exit 1; }
V=$1
[[ "$V" =~ ^v([0-9]+)\.([0-9]+)\.([0-9]+)$ ]] || die "the version must look like v1.8.18, not $V"
CODE=$((10#${BASH_REMATCH[1]} * 1000 + 10#${BASH_REMATCH[2]} * 100 + 10#${BASH_REMATCH[3]}))
for t in git python3 zip; do command -v $t >/dev/null || die "$t not found"; done
git rev-parse --is-inside-work-tree >/dev/null 2>&1 || die "$ROOT is not a git checkout"

# ---- 1. the tree, the tag, the version ----
dirty=$(git status --porcelain)
[ -z "$dirty" ] || die "the tree has uncommitted or untracked files (they could end up in the zip). Commit or remove them first:
$dirty"
# git status doesn't list ignored files (a test driver's *.ko, say), but module/build.sh copies these two folders
# whole, leaving out only the macOS metadata named here
stray=$(git ls-files --others --ignored --exclude-standard -- module/webroot device/files |
  { grep -vE '(^|/)(\._[^/]*|\.DS_Store|__MACOSX)(/|$)' || true; })
[ -z "$stray" ] || die "module/webroot or device/files holds files git ignores (they would be in the zip). Remove them first:
$stray"
if git rev-parse -q --verify "refs/tags/$V" >/dev/null; then die "tag $V already exists"; fi
# the same tag on GitHub, when it can be reached (a clone that hasn't fetched it yet)
if GIT_TERMINAL_PROMPT=0 git ls-remote --exit-code --tags origin "refs/tags/$V" >/dev/null 2>&1; then die "tag $V already exists on origin"; fi
last=""; lastcode=0   # the released version with the highest versionCode: phones only take a higher one
for t in $(git tag --list 'v*' | { grep -E '^v[0-9]+\.[0-9]+\.[0-9]+$' || true; }); do
  c=$(git show "$t:module/module.prop" 2>/dev/null | awk -F= '$1 == "versionCode" && !f { print $2; f = 1 }' || true)
  case "$c" in ''|*[!0-9]*) continue ;; esac
  if [ "$c" -gt "$lastcode" ]; then last=$t; lastcode=$c; fi
done
[ "$CODE" -gt "$lastcode" ] || die "$V gives versionCode $CODE, which is not above $last's $lastcode: phones would not see it as an update"
grep -qxF -- "## $V" CHANGELOG.md || die "CHANGELOG.md has no \"## $V\" section; write it (at the top) and commit"
grep -qF -- "- **$V**" README.md || die "README.md has no \"- **$V**: ...\" bullet under \"What's new\"; write it (at the top) and commit"

# ---- 2. the version fields ----
FILES="module/module.prop module/update.json"
if [ -f install.sh ] && grep -qE '^[[:space:]]*VERSION=v' install.sh; then FILES="$FILES install.sh"; fi
ok=0; bumped=1   # bumped: this run changed the version files
# on any failure from here on, put the version files back: the tree was clean, so this loses nothing
trap '[ $ok = 1 ] || [ $bumped = 0 ] || { git checkout -q -- $FILES; echo "Put the version files back as they were (nothing was released)." >&2; }' EXIT
python3 -I - "$V" "$CODE" $FILES <<'EOF'
import re, sys
v, code, paths = sys.argv[1], sys.argv[2], sys.argv[3:]
EDITS = {
    'module/module.prop': [(r'^version=.*$', 'version=' + v), (r'^versionCode=.*$', 'versionCode=' + code)],
    'module/update.json': [(r'("version":\s*)"[^"]*"', r'\g<1>"%s"' % v), (r'("versionCode":\s*)\d+', r'\g<1>' + code),
                           (r'(/releases/download/)v[^/"]+(/s23-ultra-tweaks-)v[^/"]+(\.zip")', r'\g<1>%s\g<2>%s\g<3>' % (v, v))],
    'install.sh': [(r'^(\s*VERSION=)v\S+', r'\g<1>' + v)],
}
for path in paths:
    with open(path, encoding='utf-8', newline='') as f: s = was = f.read()
    for pat, new in EDITS[path]:
        s, n = re.subn(pat, new, s, count=1, flags=re.M)
        if n != 1: sys.exit('Error: %s has no line matching %s' % (path, pat))
    if s == was: continue
    with open(path, 'w', encoding='utf-8', newline='') as f: f.write(s)
EOF
# a tree whose version was set early already carries $V: then there is no version bump to commit below
if git diff --quiet -- $FILES; then
  bumped=0; echo "Version fields were already $V (versionCode $CODE) in: $FILES"
else
  echo "Version fields set to $V (versionCode $CODE) in: $FILES"
fi

# ---- 3. the checks, 4. the zip ----
python3 -I tools/check.py --release || die "tools/check.py --release failed (see above). Fix it, upload any payload file it names, commit, and run this again."
bash module/build.sh --no-check   # the checks just ran
Z=out/s23-ultra-tweaks-$V.zip
[ -f "$Z" ] || die "module/build.sh didn't write $Z"
N=out/s23-ultra-tweaks-$V.notes.md   # the CHANGELOG section, for the release text
awk -v h="## $V" '$0 == h { on = 1; next } on && /^## / { exit } on' CHANGELOG.md | sed '/./,$!d' > "$N"
zipurl=$(awk -F'"' '$2 == "zipUrl" { print $4 }' module/update.json)
payloads=$(sed -n 's|^PAYLOAD_URL=.*/releases/download/||p' device/tweaks.sh)
ok=1

echo
if [ $bumped = 1 ]; then
  n=1; what=it
  cat <<EOF
Ready: $Z, with the version fields changed in the working tree.
Nothing was pushed, tagged or published. What is left, in this order:

  1. Commit the version bump:
       git commit -m "$V" -- $FILES
EOF
else
  n=0; what="this commit"   # nothing to commit, so the steps start at the push
  cat <<EOF
Ready: $Z. The version fields were already $V, so nothing changed in the working tree.
Nothing was pushed, tagged or published. What is left, in this order:

EOF
fi
cat <<EOF
  $((n + 1)). Push $what to a branch that is NOT main. Phones poll main's module/update.json, and it must not name a
     zip before that zip exists:
       git push origin HEAD:refs/heads/release-$V
  $((n + 2)). Create the release from that branch, as a normal release marked Latest (never a pre-release: the README
     links to the latest release), with the zip attached:
       gh release create $V $Z --target release-$V --latest --title $V --notes-file $N
  $((n + 3)). Check that the zip URL in module/update.json answers 200:
       curl -sIL -o /dev/null -w '%{http_code}\n' $zipurl
  $((n + 4)). Only then fast-forward main, and drop the release branch:
       git push origin HEAD:main && git push origin --delete release-$V

Payload files stay on the $payloads pre-release; don't attach them to $V.
EOF
