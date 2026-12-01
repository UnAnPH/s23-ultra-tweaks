#!/usr/bin/env python3
"""Write partitions out of a raw (non-sparse) super.img, reading its LP metadata (Android dynamic partitions).
  python3 -I tools/lpunpack.py super.img <out dir> [partition ...]     (no names: all of them)
  python3 -I tools/lpunpack.py --list super.img
Format: system/core/fs_mgr/liblp/include/liblp/metadata_format.h. The primary geometry sits at 4096, the
primary metadata (slot 0) after the geometry and its backup. Each partition is a list of extents: linear ones
copy sectors of the super image, zero ones are holes. Standard library only, so it runs anywhere."""
import os
import struct
import sys

SECTOR = 512
GEOMETRY_MAGIC = 0x616C4467
HEADER_MAGIC = 0x414C5030
RESERVED = 4096           # LP_PARTITION_RESERVED_BYTES
GEOMETRY_SIZE = 4096      # LP_METADATA_GEOMETRY_SIZE


def read_metadata(f):
    f.seek(RESERVED)
    magic, struct_size = struct.unpack('<II', f.read(8))
    if magic != GEOMETRY_MAGIC:
        sys.exit('not a super image (no LP geometry at 4096)')
    f.seek(RESERVED)
    g = f.read(struct_size)
    metadata_max_size, slot_count = struct.unpack_from('<II', g, 40)
    f.seek(RESERVED + 2 * GEOMETRY_SIZE)            # primary metadata, slot 0
    h = f.read(256)
    magic, major, minor, header_size = struct.unpack_from('<IHHI', h, 0)
    if magic != HEADER_MAGIC:
        sys.exit('bad LP metadata header')
    tables_size = struct.unpack_from('<I', h, 44)[0]
    descs = [struct.unpack_from('<III', h, 80 + 12 * i) for i in range(4)]   # partitions, extents, groups, block devs
    f.seek(RESERVED + 2 * GEOMETRY_SIZE + header_size)
    tables = f.read(tables_size)

    def table(i):
        off, n, size = descs[i]
        return [tables[off + k * size: off + (k + 1) * size] for k in range(n)]

    extents = [struct.unpack_from('<QIQI', e) for e in table(1)]   # num_sectors, type, target_data, source
    parts = []
    for p in table(0):
        name = p[:36].split(b'\0', 1)[0].decode()
        attrs, first, count, group = struct.unpack_from('<IIII', p, 36)
        parts.append((name, extents[first:first + count]))
    return parts


def write_partition(f, extents, path):
    with open(path, 'wb') as o:
        for sectors, kind, data, _src in extents:
            left = sectors * SECTOR
            if kind == 1:                                    # LP_TARGET_TYPE_ZERO
                o.seek(left, os.SEEK_CUR)
                continue
            f.seek(data * SECTOR)
            while left:
                chunk = f.read(min(left, 1 << 24))
                if not chunk:
                    sys.exit(f'{path}: super image ends early')
                o.write(chunk)
                left -= len(chunk)
        o.truncate()


def main(argv):
    if argv[:1] == ['--list']:
        with open(argv[1], 'rb') as f:
            for name, ext in read_metadata(f):
                print(name, sum(e[0] for e in ext) * SECTOR)
        return
    if len(argv) < 2:
        sys.exit(__doc__)
    img, out, want = argv[0], argv[1], set(argv[2:])
    os.makedirs(out, exist_ok=True)
    with open(img, 'rb') as f:
        parts = read_metadata(f)
        names = {n for n, _ in parts}
        missing = want - names
        if missing:
            sys.exit(f'not in this image: {" ".join(sorted(missing))} (it has: {" ".join(sorted(names))})')
        for name, ext in parts:
            if (not want or name in want) and ext:
                write_partition(f, ext, os.path.join(out, name + '.img'))
                print(f'{name}.img')


if __name__ == '__main__':
    main(sys.argv[1:])
