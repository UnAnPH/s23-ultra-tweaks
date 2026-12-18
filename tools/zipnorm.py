#!/usr/bin/env python3
"""Make a zip/jar/apk the same bytes wherever it was built, in place.
  python3 -I tools/zipnorm.py <file> ...
- Entry order: the leading classes*.dex entries come first, highest number first (classes2.dex, then
  classes.dex); every other entry follows, sorted by name. Tools such as apktool add files in the order the
  file system lists them, which differs between macOS (APFS) and Linux (ext4), and apktool writes the dex
  files in the order its parallel smali jobs finish, which changes from run to run on small CI runners. The
  highest-first order is the one every published hideksu payload has (the smaller classes2.dex usually
  finished first), so their hashes stay the same. zipalign runs after this and fixes the dex alignment.
- Every entry's DOS time and date become 2026-01-01 00:00.
Each entry's compressed data, flags, extra fields and the archive comment are copied unchanged; nothing is
recompressed. An APK signed with v2+ must be normalized before signing."""
import re
import struct
import sys

DOS_TIME, DOS_DATE = 0, ((2026 - 1980) << 9) | (1 << 5) | 1
DEX = re.compile(r'classes(\d*)\.dex')


def norm(path):
    data = open(path, 'rb').read()
    eocd = data.rfind(b'PK\x05\x06', max(0, len(data) - 65557))
    if eocd < 0:
        sys.exit(f'{path}: not a zip')
    disk, cd_disk, n_here, count, cd_size, cd_off, clen = struct.unpack_from('<HHHHIIH', data, eocd + 4)
    if count == 0xFFFF or cd_off == 0xFFFFFFFF:
        sys.exit(f'{path}: zip64 is not supported')
    entries, p = [], cd_off
    for _ in range(count):
        if data[p:p + 4] != b'PK\x01\x02':
            sys.exit(f'{path}: bad central directory')
        flags, = struct.unpack_from('<H', data, p + 8)
        csize, = struct.unpack_from('<I', data, p + 20)
        nlen, xlen, mlen = struct.unpack_from('<HHH', data, p + 28)
        local, = struct.unpack_from('<I', data, p + 42)
        name = data[p + 46:p + 46 + nlen].decode('utf-8', 'replace')
        central = bytearray(data[p:p + 46 + nlen + xlen + mlen])
        if data[local:local + 4] != b'PK\x03\x04':
            sys.exit(f'{path}: bad local header for {name}')
        lnlen, lxlen = struct.unpack_from('<HH', data, local + 26)
        end = local + 30 + lnlen + lxlen + csize
        if flags & 8:   # a data descriptor follows the data: optional signature, crc, sizes
            end += 16 if data[end:end + 4] == b'PK\x07\x08' else 12
        entries.append((name, bytearray(data[local:end]), central))
        p += len(central)
    lead = 0
    while lead < len(entries) and DEX.fullmatch(entries[lead][0]):
        lead += 1
    dexes = sorted(entries[:lead], key=lambda e: -int(DEX.fullmatch(e[0]).group(1) or 1))
    order = dexes + sorted(entries[lead:], key=lambda e: e[0])
    out, cd = bytearray(), bytearray()
    for name, local, central in order:
        struct.pack_into('<HH', local, 10, DOS_TIME, DOS_DATE)
        struct.pack_into('<HH', central, 12, DOS_TIME, DOS_DATE)
        struct.pack_into('<I', central, 42, len(out))
        out += local
        cd += central
    new_off = len(out)
    out += cd
    out += struct.pack('<4sHHHHIIH', b'PK\x05\x06', disk, cd_disk, len(order), len(order), len(cd), new_off, clen)
    out += data[eocd + 22:eocd + 22 + clen]
    open(path, 'wb').write(out)


for a in sys.argv[1:] or sys.exit(__doc__):
    norm(a)
