#!/usr/bin/env python3
"""chargewatts: pack a firmware's payload from the tails build.sh wrote, and print its PAYLOADS line.

The phone rebuilds each patched APK as "stock bytes + tail" and looks the tails up by fixed names:
SystemUI.tail, and AOD-<patched md5>.tail for each Always On Display build. So the payload holds
SystemUI.tail for the firmware's `systemui` row in CW_ROWS (device/tweaks.sh) and the tail of EVERY `aod`
row: a Galaxy Store update of the AOD is the same file on every model, and leaving one out is how the
S918B's AOD lost its watts (#56). A tail that isn't in CW_ROWS, or one under another name, is refused.
A <name>.row file next to a tail (build.sh writes it) must equal its CW_ROWS row. It doesn't vouch for the
tail's bytes, though: an earlier build's tail of the same stock APK starts at the same byte, and one taken out
of an earlier payload can sit next to a newer .row. A tail's bytes are checked against <name>.apk next to it,
the patched APK build.sh wrote (its MD5 must be the row's, and it must end with the tail), or with --stock.
SystemUI.tail has the same name on every firmware and in every earlier payload, so an unchecked one (taken out
of a payload, say) is refused: it could be another firmware's, or an older build's. An unchecked AOD tail, which
carries its patched md5 in its name, is packed with a "not verified" line. Every tail must also start at the
byte its row keeps (the zip end record it ends with says where).

usage: pack.py <firmware> <dir with the tails> <out.tar.gz> [--stock <stock apk>]... [--skip-aod <patched md5>]...
  --stock      rebuild the patched APK from this stock APK and its tail, as the phone does, and check its MD5
  --skip-aod   leave out an aod row this model can never have (another model's built-in AOD)
The archive is ustar, root:root, mode 644, time 0 (tools/mktar.py), so the same tails give the same file.
Name it chargewatts-<firmware>-<N>.tar.gz with a new N whenever its content changes: released module versions
keep downloading the name they pin."""
import hashlib, os, re, struct, subprocess, sys

HERE = os.path.dirname(os.path.abspath(__file__)); ROOT = os.path.dirname(os.path.dirname(HERE))

def die(msg): sys.exit('Error: ' + msg)

def table(name):
    """The lines of a NAME="..." table in device/tweaks.sh, each split into fields."""
    src = open(os.path.join(ROOT, 'device', 'tweaks.sh'), encoding='utf-8').read()
    m = re.search(r'^%s="(.*?)"' % name, src, re.M | re.S)
    if not m: die('no %s table in device/tweaks.sh' % name)
    return [l.split() for l in m.group(1).split('\n') if l.strip()]

def md5(path, head=None, tail=None):
    """MD5 of a file, or of its first `head` bytes followed by the file `tail`."""
    h = hashlib.md5()
    with open(path, 'rb') as f:
        left = head
        while left is None or left > 0:
            b = f.read(1 << 20 if left is None else min(left, 1 << 20))
            if not b: break
            h.update(b)
            if left is not None: left -= len(b)
        if left: die('%s is shorter than the %d stock bytes its row keeps' % (path, head))
    if tail:
        with open(tail, 'rb') as f:
            for b in iter(lambda: f.read(1 << 20), b''): h.update(b)
    return h.hexdigest()

def tail_of(apk, keep, tail):
    """(the MD5 of a patched APK, whether its bytes from `keep` on are the file `tail`)."""
    a = open(apk, 'rb').read()
    return hashlib.md5(a).hexdigest(), memoryview(a)[keep:] == open(tail, 'rb').read()

def starts_at(tail):
    """The byte a tail starts at in its patched APK, or None if it isn't one mkapk.py wrote. A tail ends with
    the central directory and a 22-byte zip end record, which holds the directory's size and its offset in
    the APK."""
    size = os.path.getsize(tail)
    if size < 22: return None
    with open(tail, 'rb') as f:
        f.seek(size - 22); end = f.read()
    if end[:4] != b'PK\x05\x06': return None
    cd_size, cd_off = struct.unpack_from('<II', end, 12)
    return cd_off - (size - 22 - cd_size)

def main(argv):
    pos, stocks, skips = [], [], []
    it = iter(argv)
    for a in it:
        if a in ('--stock', '--skip-aod'):
            v = next(it, None)
            if v is None: die(a + ' needs a value')
            (stocks if a == '--stock' else skips).append(v)
        elif a.startswith('-'): sys.exit(__doc__)
        else: pos.append(a)
    if len(pos) != 3: sys.exit(__doc__)
    fw, d, out = pos
    rows = table('CW_ROWS')
    for r in rows:
        if len(r) != 5 or r[0] not in ('systemui', 'aod'): die('unexpected CW_ROWS row: ' + ' '.join(r))
    sysui = [r for r in rows if r[0] == 'systemui' and r[4] == fw]
    if len(sysui) != 1:
        die('CW_ROWS has no systemui row for %s (it has: %s)' % (fw, ', '.join(r[4] for r in rows if r[0] == 'systemui')))
    aods = [r for r in rows if r[0] == 'aod']
    for s in skips:
        if s not in [r[2] for r in aods]: die('--skip-aod %s: no aod row has that patched md5' % s)
    want = {'SystemUI': sysui[0]}
    want.update({'AOD-' + r[2]: r for r in aods if r[2] not in skips})

    have = sorted(f[:-5] for f in os.listdir(d) if f.endswith('.tail'))
    for n in have:
        if n not in want and not (n.startswith('AOD-') and n[4:] in skips):
            die('%s.tail is not a name the phone reads for %s: it wants SystemUI.tail and AOD-<patched md5>.tail '
                'for the aod rows of CW_ROWS (%s)' % (n, fw, ', '.join(sorted(k for k in want if k != 'SystemUI'))))
    # verified: the tails whose bytes are checked, by the patched APK here or by --stock below; why: what the others lack
    verified, why = set(), {}
    for n, r in want.items():
        tf = os.path.join(d, n + '.tail')
        if not os.path.isfile(tf):
            die('%s.tail is missing (the "%s" row, %s): build it with tools/chargewatts/build.sh, or take it from '
                'the payload it shipped in%s' % (n, ' '.join(r[:4]), r[4],
                ' and pass --stock <the stock SystemUI.apk>' if n == 'SystemUI' else
                '. If %s can never have that AOD build, leave it out with --skip-aod %s' % (fw, r[2])))
        at = starts_at(tf)
        if at != int(r[3]):
            die('%s.tail %s, but the "%s" row (%s) keeps %s stock bytes: it is not that row\'s tail%s'
                % (n, 'does not end in a zip end record' if at is None else 'starts at byte %d of its APK' % at,
                   ' '.join(r[:4]), r[4], r[3], ' (another firmware\'s SystemUI.tail?)' if n == 'SystemUI' else ''))
        rf = os.path.join(d, n + '.row')
        if os.path.isfile(rf) and open(rf).read().split() != r[:4]:
            die('%s.row says "%s" but CW_ROWS has "%s": that tail was built for another row'
                % (n, open(rf).read().strip(), ' '.join(r[:4])))
        af = os.path.join(d, n + '.apk')   # the patched APK build.sh wrote with the tail
        if not os.path.isfile(af): why[n] = 'no %s.apk next to it' % n; continue
        m, same = tail_of(af, int(r[3]), tf)
        if m != r[2]: why[n] = '%s.apk next to it has md5 %s, not the row\'s %s' % (n, m, r[2])
        elif same: verified.add(n); print('checked: %s.tail is the end of %s.apk (md5 %s)' % (n, n, m))
        else:
            die('%s.tail is not the end of %s.apk, the patched APK its row pins (md5 %s): it is another build\'s tail '
                '(one taken out of an earlier payload?), and the phone would rebuild another file from it. Build it '
                'again with tools/chargewatts/build.sh, or cut it from that APK: tail -c +%d %s.apk > %s.tail'
                % (n, n, r[2], int(r[3]) + 1, n, n))

    for s in stocks:
        m = md5(s); r = [(n, r) for n, r in want.items() if r[1] == m]
        if not r: die('%s (md5 %s) is not the stock APK of any row being packed' % (s, m))
        n, r = r[0]
        got = md5(s, int(r[3]), os.path.join(d, n + '.tail'))
        if got != r[2]: die('%s + %s.tail rebuilds to md5 %s, but its row pins %s' % (s, n, got, r[2]))
        print('checked: %s + %s.tail rebuilds to md5 %s' % (os.path.basename(s), n, got))
        verified.add(n)
    if 'SystemUI' not in verified:
        die('SystemUI.tail is not verified (%s, no --stock). Every firmware\'s and every earlier build\'s is named '
            'SystemUI.tail, so this one may not be the one the row pins, and no phone on %s could use the payload. '
            'Pass --stock <%s\'s stock SystemUI.apk> (md5 %s), or build the tail with tools/chargewatts/build.sh, '
            'which writes SystemUI.apk next to it' % (why['SystemUI'], fw, fw, sysui[0][1]))

    base = os.path.basename(out)
    if not re.fullmatch(r'chargewatts-%s(-\d+)?\.tar\.gz' % re.escape(fw), base):
        die('name the payload chargewatts-%s-<N>.tar.gz, not %s' % (fw, base))
    names = ['SystemUI'] + sorted(n for n in want if n != 'SystemUI')
    r = subprocess.run([sys.executable, '-I', os.path.join(ROOT, 'tools', 'mktar.py'), out]
                       + [os.path.join(d, n + '.tail') for n in names], capture_output=True, text=True)
    if r.returncode: die('mktar.py failed: ' + r.stderr.strip())
    sha = r.stdout.strip()
    print('Built %s (%d bytes): %s' % (out, os.path.getsize(out), ', '.join(n + '.tail' for n in names)))
    for s in skips: print('left out on request: AOD-%s.tail' % s)
    for n in names:
        if n not in verified: print('not verified: %s.tail (%s, no --stock)' % (n, why[n]))
    line = 'chargewatts:%s %s %s' % (sysui[0][1], base, sha)
    print('PAYLOADS line: ' + line)
    for p in table('PAYLOADS'):
        if len(p) == 3 and p[1] == base and p[2] != sha:
            print('Note: PAYLOADS pins %s with another SHA-256 (%s). If that file is already on the payloads '
                  'release, give this one a new number instead of replacing it.' % (base, p[2]))

if __name__ == '__main__':
    main(sys.argv[1:])
