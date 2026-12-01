#!/usr/bin/env python3
"""Make device/files/SecSettings-nh-<build>.patch for a firmware's SecSettings.apk (highlights).
SecNotificationIntelligenceController.getAvailabilityStatus() is compiled to return 3 when
com.android.settings:bool/config_na_enable is false, which hides the Notification highlights page on the
S23. The method starts with 'if (!getBoolean(config_na_enable)) { const/4 p0, 3; return p0; }', so changing
that literal to 0 makes the page available. Fixes the dex SHA-1 and adler32 and the zip CRCs too.
Usage: nhpatch.py SecSettings.apk <build> [out.patch] [--ead SecSettings-ead-<build>.patch]
Prints the stock and patched MD5. With --ead (the build's colortone patch, from tools/eadpatch.py) it also writes
SecSettings-nh-ead-<build>.patch next to the first one, the same change made on top of the colortone-patched APK
(the phone uses it when both tweaks are picked), and prints the build's SETTINGS_NH row for device/tweaks.sh."""
import hashlib, os, re, struct, sys, zlib

def uleb(d, p):
    r = s = 0
    while True:
        b = d[p]; p += 1; r |= (b & 0x7f) << s; s += 7
        if b < 0x80: return r, p

def find_insns(d):
    """Offset inside the dex of the 'const/4 p0, 3' in getAvailabilityStatus(), or None if not in it."""
    u32 = lambda o: struct.unpack_from('<I', d, o)[0]
    nstr, strs, ntyp, typs = u32(56), u32(60), u32(64), u32(68)
    meths, ncls, clss = u32(92), u32(96), u32(100)
    def string(i):
        n, p = uleb(d, u32(strs + 4 * i)); return d[p:d.index(b'\0', p)].decode('utf-8', 'replace')
    for c in range(ncls):
        o = clss + 32 * c
        if not string(u32(typs + 4 * u32(o))).endswith('/SecNotificationIntelligenceController;'): continue
        p = u32(o + 24); assert p, 'class has no data'
        ns, p = uleb(d, p); ni, p = uleb(d, p); nd, p = uleb(d, p); nv, p = uleb(d, p)
        for _ in range(2 * (ns + ni)): _, p = uleb(d, p)
        for n in (nd, nv):
            m = 0
            for _ in range(n):
                diff, p = uleb(d, p); _, p = uleb(d, p); code, p = uleb(d, p); m += diff
                if string(u32(meths + 8 * m + 4)) == 'getAvailabilityStatus':
                    assert code, 'method has no code'; n = 2 * u32(code + 12)   # instruction bytes
                    for i in range(code + 16, code + 16 + n - 4):
                        if (d[i] == 0x12 and d[i + 1] >> 4 == 3 and d[i + 2] == 0x0f
                                and d[i + 3] == d[i + 1] & 0x0f):   # const/4 vA, #3; return vA
                            return i
                    raise SystemExit('getAvailabilityStatus has no "const/4 p0, 3; return p0"')
        raise SystemExit('SecNotificationIntelligenceController has no getAvailabilityStatus()')
    return None

def patched(stock):
    """A copy of the APK with the literal changed and the dex and zip checksums fixed."""
    apk = bytearray(stock)
    eocd = apk.rindex(b'PK\x05\x06'); ncd, _, cd = struct.unpack_from('<HII', apk, eocd + 10)
    done = False
    for _ in range(ncd):
        assert apk[cd:cd + 4] == b'PK\x01\x02'
        method, = struct.unpack_from('<H', apk, cd + 10)
        size, = struct.unpack_from('<I', apk, cd + 24)
        nl, el, cl = struct.unpack_from('<HHH', apk, cd + 28); lh, = struct.unpack_from('<I', apk, cd + 42)
        name = apk[cd + 46:cd + 46 + nl].decode()
        if name.endswith('.dex') and '/' not in name:
            assert method == 0, name + ' is compressed; this patch format needs stored dex files'
            lnl, lel = struct.unpack_from('<HH', apk, lh + 26); start = lh + 30 + lnl + lel
            dex = apk[start:start + size]; at = find_insns(dex)
            if at is not None:
                dex[at + 1] &= 0x0f                                     # const/4 p0, 3 -> const/4 p0, 0
                dex[12:32] = hashlib.sha1(dex[32:]).digest()
                dex[8:12] = struct.pack('<I', zlib.adler32(bytes(dex[12:])))
                apk[start:start + size] = dex
                crc = struct.pack('<I', zlib.crc32(bytes(dex)))
                apk[lh + 14:lh + 18] = crc; apk[cd + 16:cd + 20] = crc
                print('%s: const/4 p0, 3 at file offset %d' % (name, start + at)); done = True
        cd += 46 + nl + el + cl
    assert done, 'SecNotificationIntelligenceController not found in any dex'
    return apk

def write(path, build, orig, apk):
    """Write the patch that turns orig into apk; returns how many bytes it changes."""
    out = ['# Notification highlights: SecSettings.apk (%s, md5 %s) -> md5 %s' % (build, hashlib.md5(orig).hexdigest(), hashlib.md5(apk).hexdigest()),
           "# SecNotificationIntelligenceController.getAvailabilityStatus() returns 3 while",
           '# com.android.settings:bool/config_na_enable is false; changing that literal to 0 makes it available.',
           "# The other bytes are that dex's SHA-1 and adler32 and the zip CRCs. Made by tools/nhpatch.py.",
           '# Format: <zero-based file offset> <new byte in octal>']
    out += ['%d %o' % (i, b) for i, (a, b) in enumerate(zip(orig, apk)) if a != b]
    with open(path, 'w', newline='\n') as f: f.write('\n'.join(out) + '\n')   # LF on any system: the phone reads it byte for byte
    return len(out) - 5

def with_patch(stock, path):
    """The APK with a patch file's "<offset> <octal byte>" lines applied, as the phone applies them."""
    apk = bytearray(stock); lines = open(path).read().splitlines()
    m = re.search(r'md5 ([0-9a-f]{32})\) -> md5 ([0-9a-f]{32})', lines[0]) if lines else None
    assert not m or m.group(1) == hashlib.md5(stock).hexdigest(), '%s was made for another APK (md5 %s)' % (path, m.group(1))
    for l in lines:
        if l.strip() and not l.startswith('#'):
            off, octal = l.split(); apk[int(off)] = int(octal, 8)
    assert not m or m.group(2) == hashlib.md5(apk).hexdigest(), "%s doesn't give the MD5 its first line names" % path
    return apk

args = sys.argv[1:]; ead = None
if '--ead' in args:
    i = args.index('--ead'); assert i + 1 < len(args), '--ead needs the colortone patch file'
    ead = args[i + 1]; del args[i:i + 2]
if len(args) not in (2, 3): sys.exit(__doc__)
stock = open(args[0], 'rb').read(); build = args[1]
out = args[2] if len(args) > 2 else 'SecSettings-nh-%s.patch' % build
ct = with_patch(stock, ead) if ead else None   # first, so a wrong --ead file stops this before anything is written
nh = patched(stock); n = write(out, build, stock, nh)
md5 = lambda b: hashlib.md5(b).hexdigest()
print('stock md5  ', md5(stock)); print('patched md5', md5(nh)); print(n, 'bytes changed')
if ead:
    both = patched(ct)
    out2 = os.path.join(os.path.dirname(out), 'SecSettings-nh-ead-%s.patch' % build)
    n = write(out2, build, ct, both)
    print('on top of colortone (md5 %s): %s, md5 %s, %d bytes changed' % (md5(ct), out2, md5(both), n))
    print('SETTINGS_NH row: %s %s %s %s %s' % (build, md5(stock), md5(nh), md5(ct), md5(both)))
else:
    print('(--ead <the build\'s colortone patch> also writes the patch for both tweaks and prints the SETTINGS_NH row)')
