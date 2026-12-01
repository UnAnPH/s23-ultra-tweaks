#!/usr/bin/env python3
"""Payload tarballs, the same bytes for the same files (CI builds them; tools/payload.sh calls this).
  pack.py tgz <dir> <out.tar.gz>                 ustar, sorted, root:root, fixed time, gzip -9 without a name/time
  pack.py split <dir> <out.tar> <bytes per part>  uncompressed ustar cut into <out.tar>.partaa, .partab, ...
  pack.py manifest <payload file> ...             "<mode> <size> <sha256> <path>" for every file in a payload
                                                  (parts of one split payload are given in order, joined)
Files keep their executable bit (mode 755 or 644); folders are 755."""
import gzip, hashlib, io, os, sys, tarfile

MTIME = 1767225600   # 2026-01-01 00:00 UTC


def tar_bytes(root):
    buf = io.BytesIO()
    with tarfile.open(fileobj=buf, mode='w', format=tarfile.USTAR_FORMAT) as t:
        paths = []
        for d, dirs, files in os.walk(root):
            for n in dirs + files:
                paths.append(os.path.relpath(os.path.join(d, n), root))
        for rel in sorted(paths):
            full = os.path.join(root, rel)
            ti = tarfile.TarInfo(rel)
            ti.uid = ti.gid = 0; ti.uname = ti.gname = 'root'; ti.mtime = MTIME
            if os.path.islink(full):
                sys.exit(f'{rel}: payloads hold no symlinks')
            if os.path.isdir(full):
                ti.type = tarfile.DIRTYPE; ti.mode = 0o755; t.addfile(ti)
            else:
                ti.size = os.path.getsize(full); ti.mode = 0o755 if os.access(full, os.X_OK) else 0o644
                with open(full, 'rb') as f:
                    t.addfile(ti, f)
    return buf.getvalue()


def manifest(files):
    if len(files) == 1 and files[0].endswith(('.tar.gz', '.tgz')):
        fileobj = gzip.open(files[0], 'rb')
    else:
        fileobj = io.BytesIO(b''.join(open(f, 'rb').read() for f in files))
    out = []
    with tarfile.open(fileobj=fileobj, mode='r|') as t:
        for m in t:
            if m.isfile():
                h = hashlib.sha256(t.extractfile(m).read()).hexdigest()
                out.append(f'{m.mode & 0o777:o} {m.size} {h} {m.name.removeprefix("./")}')
    return sorted(out, key=lambda l: l.split(' ', 3)[3])


a = sys.argv[1:]
if a[:1] == ['tgz'] and len(a) == 3:
    with open(a[2], 'wb') as o, gzip.GzipFile(filename='', mode='wb', fileobj=o, compresslevel=9, mtime=0) as g:
        g.write(tar_bytes(a[1]))
elif a[:1] == ['split'] and len(a) == 4:
    data, n = tar_bytes(a[1]), int(a[3])
    for i in range(0, len(data), n):
        k = i // n
        with open(f'{a[2]}.part{chr(97 + k // 26)}{chr(97 + k % 26)}', 'wb') as o:
            o.write(data[i:i + n])
elif a[:1] == ['manifest'] and len(a) > 1:
    print('\n'.join(manifest(a[1:])))
else:
    sys.exit(__doc__)
