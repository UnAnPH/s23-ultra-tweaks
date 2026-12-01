#!/usr/bin/env python3
"""Pack files into a payload .tar.gz that comes out as the same bytes every time (on one zlib): ustar,
root:root (0:0), mode 644, time 0, in the order given, and a gzip header with no name or time.
Usage: mktar.py out.tar.gz file [file ...]     (each file is stored under its base name; prints the SHA-256)"""
import gzip, hashlib, os, sys, tarfile

def pack(out, files):
    names = [os.path.basename(f) for f in files]
    assert len(set(names)) == len(names), 'two files have the same name'
    with open(out, 'wb') as raw:
        with gzip.GzipFile(filename='', mode='wb', compresslevel=9, fileobj=raw, mtime=0) as gz:
            with tarfile.open(fileobj=gz, mode='w', format=tarfile.USTAR_FORMAT) as tar:
                for f, name in zip(files, names):
                    ti = tarfile.TarInfo(name); ti.size = os.path.getsize(f)
                    ti.mode = 0o644; ti.mtime = 0; ti.uid = ti.gid = 0; ti.uname = ti.gname = 'root'
                    with open(f, 'rb') as src: tar.addfile(ti, src)
    h = hashlib.sha256()
    with open(out, 'rb') as f:
        for b in iter(lambda: f.read(1 << 20), b''): h.update(b)
    return h.hexdigest()

if __name__ == '__main__':
    if len(sys.argv) < 3: sys.exit(__doc__)
    print(pack(sys.argv[1], sys.argv[2:]))
