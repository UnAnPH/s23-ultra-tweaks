#!/usr/bin/env bash
# Make the hideksu payload for a firmware's /system/framework/services.jar (macOS or Linux).
#   tools/hideksupatch.sh <stock services.jar> <out dir>
# Writes <out dir>/hideksu-<first 8 of the stock md5>.tar.gz (holding services.jar) and prints the line
# for HIDEKSU_JARS and the one for PAYLOADS in device/tweaks.sh. Needs apktool (3.x), Java and python3.
#
# The patch adds src/hideksu/H.smali and calls it from two places, so the KernelSU manager is hidden from
# apps both when they query packages and when they launch an activity by explicit component:
#   - H.f (caller is an app, appId >= 10000, other than df.root, the manager, the Samsung launcher or the package installer, and
#     the queried package is the manager) at the top of AppsFilterBase.shouldFilterApplicationInternal,
#     returning "filtered" when it says so. Covers package queries (getPackageInfo, resolve, query...).
#   - H.g (same caller/exempt rule, keyed on the resolved activity's package) in
#     ComputerEngine.queryIntentActivitiesInternal (the 8-arg resolveForStart path), where an explicit
#     component skips the normal visibility filter (register holding "is explicit" != 0). Without this, an
#     app's startActivity(ComponentName) to the manager succeeds and the manager is detected as installed;
#     with it the start resolves to nothing, like an uninstalled app. The injection site and the registers
#     it uses (this, the resolved ActivityInfo, the caller uid, the "filtered" flag) are discovered from the
#     method's own instructions, and the script aborts if the expected pattern isn't found, so a wrong jar
#     is never produced for a firmware whose build differs.
# apktool's minSdkVersion is lowered to 29 so smali writes plain classes*.dex, not a dex 041 container.
set -euo pipefail
die() { printf 'Error: %s\n' "$*" >&2; exit 1; }
[ $# = 2 ] || { sed -n '2,4p' "$0" | sed 's/^# \{0,1\}//'; exit 1; }
ROOT=$(cd "$(dirname "$0")/.." && pwd); IN=$1; OUT=$2
command -v apktool >/dev/null || die "apktool not found"
command -v python3 >/dev/null || die "python3 not found"
if command -v md5sum >/dev/null; then md5() { md5sum "$1" | cut -d' ' -f1; }; else md5() { command md5 -q "$1"; }; fi   # macOS: without command this calls itself
if command -v sha256sum >/dev/null; then sha() { sha256sum "$1" | cut -d' ' -f1; }; else sha() { shasum -a 256 "$1" | cut -d' ' -f1; }; fi
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT

apktool d -q -f -o "$W/d" "$IN" || die "apktool couldn't decode $IN"
sed 's/^\(  minSdkVersion: \).*/\129/' "$W/d/apktool.yml" > "$W/yml" && mv "$W/yml" "$W/d/apktool.yml"
f=$(cd "$W/d" && ls smali*/com/android/server/pm/AppsFilterBase.smali 2>/dev/null | head -n 1)
[ -n "$f" ] || die "no com/android/server/pm/AppsFilterBase in $IN"
mkdir -p "$W/d/${f%%/*}/s23tweaks"; cp "$ROOT/src/hideksu/H.smali" "$W/d/${f%%/*}/s23tweaks/H.smali"
SIG='.method public final shouldFilterApplicationInternal(Lcom/android/server/pm/Computer;ILjava/lang/Object;Lcom/android/server/pm/pkg/PackageStateInternal;I)Z'
# after the method's .locals line: v0 is a local the original code always writes before reading
awk -v sig="$SIG" '
  $0 == sig { m = 1 }
  { print }
  m && /^    \.locals [1-9]/ {
    print ""
    print "    invoke-static {p1, p2, p4}, Ls23tweaks/H;->f(Lcom/android/server/pm/Computer;ILcom/android/server/pm/pkg/PackageStateInternal;)Z"
    print ""; print "    move-result v0"; print ""; print "    if-eqz v0, :s23t_hideksu"; print ""
    print "    const/4 v0, 0x1"; print ""; print "    return v0"; print ""; print "    :s23t_hideksu"
    m = 0; n++ }
  END { if (n != 1) exit 1 }' "$W/d/$f" > "$W/afb" || die "shouldFilterApplicationInternal (with .locals >= 1) not found in $f"
mv "$W/afb" "$W/d/$f"

# Second hook (H.g) in ComputerEngine.queryIntentActivitiesInternal's explicit-component branch. The site
# and its registers are discovered from the method's own instructions; the script aborts if the pattern
# differs (e.g. a firmware build this hasn't been checked against), rather than emit a wrong jar.
ce=$(cd "$W/d" && ls smali*/com/android/server/pm/ComputerEngine.smali 2>/dev/null | head -n 1)
[ -n "$ce" ] || die "no com/android/server/pm/ComputerEngine in $IN"
python3 - "$W/d/$ce" <<'PY' || die "ComputerEngine H.g injection failed (see message above)"
import sys, re
path = sys.argv[1]
L = open(path).read().split('\n')
def bail(m): sys.stderr.write("hideksupatch H.g: " + m + "\n"); sys.exit(1)

MSIG = ('.method public final queryIntentActivitiesInternal('
        'Landroid/content/Intent;Ljava/lang/String;JIIIZZ)Ljava/util/List;')
ms = next((i for i, l in enumerate(L) if l.strip() == MSIG), None)
if ms is None: bail("queryIntentActivitiesInternal(8-arg) not found")
me = next(i for i in range(ms + 1, len(L)) if L[i].strip() == '.end method')

# bump the method's .locals N -> N+1; the new register vN is a free scratch
loc = next(i for i in range(ms + 1, me) if L[i].lstrip().startswith('.locals'))
m = re.match(r'(\s*)\.locals\s+(\d+)\s*$', L[loc])
if not m: bail(".locals not found")
nloc = int(m.group(2)); scratch = 'v%d' % nloc
L[loc] = '%s.locals %d' % (m.group(1), nloc + 1)

# anchor: the explicit-branch's `new-instance <reg>, ResolveInfo` (the one followed, within ~22 lines, by
# the distinctive sys.knox.app_name_change string), its activityInfo iput, and the two if-nez add-guards
ni = vR0 = None
for i in range(ms, me):
    mi = re.match(r'new-instance (v\d+), Landroid/content/pm/ResolveInfo;$', L[i].strip())
    if mi and any('sys.knox.app_name_change' in L[j] for j in range(i, min(i + 22, me))):
        ni, vR0 = i, mi.group(1); break
if ni is None: bail("explicit-branch ResolveInfo anchor not found")
vRA = None
for i in range(ni, min(ni + 8, me)):
    mi = re.match(r'iput-object (v\d+), %s, Landroid/content/pm/ResolveInfo;->activityInfo:'
                  r'Landroid/content/pm/ActivityInfo;$' % re.escape(vR0), L[i].strip())
    if mi: vRA = mi.group(1); break
if vRA is None: bail("ResolveInfo.activityInfo iput not found")
def prevnb(i):
    i -= 1
    while i > ms and L[i].strip() == '': i -= 1
    return i
i1 = prevnb(ni); m1 = re.match(r'if-nez (v\d+), :(\w+)$', L[i1].strip())
i2 = prevnb(i1); m2 = re.match(r'if-nez (v\d+), :(\w+)$', L[i2].strip())
if not (m1 and m2 and m2.group(1) == vR0 and m1.group(2) == m2.group(2)):
    bail("`if-nez %s / if-nez <flag> / new-instance %s` add-guard not found" % (vR0, vR0))
vRF = m1.group(1)                       # the "filtered" flag the branch tests next
# this + caller uid: nearest preceding shouldFilterApplication(PackageStateInternal;II)Z -> {this,pkg,uid,user}
vThis = vUid = None
for i in range(ni, ms, -1):
    mi = re.match(r'invoke-virtual \{(v\d+), (v\d+), (v\d+), (v\d+)\}, '
                  r'Lcom/android/server/pm/ComputerEngine;->shouldFilterApplication\('
                  r'Lcom/android/server/pm/pkg/PackageStateInternal;II\)Z$', L[i].strip())
    if mi: vThis, vUid = mi.group(1), mi.group(3); break
if vThis is None: bail("shouldFilterApplication(...;II)Z not found to derive this/uid")
for r in (vThis, vRA, vUid):            # non-range invoke-static encodes each arg in 4 bits
    if int(r[1:]) >= 16: bail("register %s >= v16 needs invoke-static/range; extend the tool" % r)
flag_set = ('const/4 %s, 0x1' if int(vRF[1:]) < 16 else 'const/16 %s, 0x1') % vRF
blk = ['',
    '    invoke-static {%s, %s, %s}, Ls23tweaks/H;->g(Lcom/android/server/pm/Computer;'
    'Landroid/content/pm/ActivityInfo;I)Z' % (vThis, vRA, vUid),
    '', '    move-result %s' % scratch,
    '', '    if-eqz %s, :s23t_hksu_g' % scratch,
    '', '    %s' % flag_set,
    '', '    :s23t_hksu_g']
L[i2:i2] = blk
open(path, 'w').write('\n'.join(L))
sys.stderr.write("hideksupatch H.g: injected (this=%s activityInfo=%s uid=%s flag=%s scratch=%s)\n"
                 % (vThis, vRA, vUid, vRF, scratch))
PY

apktool b -q -o "$W/services.jar" "$W/d" || die "apktool couldn't rebuild the jar"
# apktool stamps every entry with the build time; fixed times make the same stock jar give the same patched one
python3 -I "$ROOT/tools/zipnorm.py" "$W/services.jar"
# The dex entries are stored; ART maps them from the jar only when each starts on a 4-byte boundary, as in the
# stock jar. apktool doesn't align them, and an unaligned dex is copied into system_server's memory (about 28 MB)
# and can't be used with an odex.
ZA=$(command -v zipalign || ls "${ANDROID_HOME:-/nonexistent}"/build-tools/*/zipalign 2>/dev/null | tail -n 1) || true
[ -n "$ZA" ] || die "zipalign not found (Android SDK build-tools; set ANDROID_HOME)"
"$ZA" -f 4 "$W/services.jar" "$W/aligned.jar" && "$ZA" -c 4 "$W/aligned.jar" || die "zipalign failed"
mv "$W/aligned.jar" "$W/services.jar"

stock=$(md5 "$IN"); mkdir -p "$OUT"
T=$OUT/hideksu-${stock:0:8}.tar.gz
mkdir "$W/p" && mv "$W/services.jar" "$W/p/" && python3 -I "$ROOT/tools/pack.py" tgz "$W/p" "$T"; patched=$(md5 "$W/p/services.jar")
echo "Built $T"
echo "HIDEKSU_JARS line: $stock $patched <firmware it came from>"
echo "PAYLOADS line:     hideksu:$stock ${T##*/} $(sha "$T")"
