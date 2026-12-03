#!/usr/bin/env python3
"""Writes tests/samples: small files made from nothing (no third-party
content), each holding deflate streams of a kind PZA takes or must refuse.
Python's gzip, zipfile and zlib modules call the system's zlib, so the
streams are zlib's own.

    scripts/mksamples.py          write them (the same bytes every run)
"""
import gzip, io, os, struct, zipfile, zlib

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = os.path.join(ROOT, 'tests', 'samples')

WORDS = ('alpha beta gamma delta epsilon zeta eta theta iota kappa lambda mu '
         'nu xi omicron pi rho sigma tau upsilon phi chi psi omega').split()


def text(n, seed):
    """n bytes of words, the same for the same seed (a small LCG)."""
    x, out = seed, []
    size = 0
    while size < n:
        x = (x * 1103515245 + 12345) & 0x7FFFFFFF
        w = WORDS[x % len(WORDS)]
        if x & 0x300 == 0:
            w += '.\n'
        out.append(w)
        size += len(w) + 1
    return (' '.join(out)).encode()[:n]


def gz(data, level, name=None, mtime=0):
    """A gzip member as gzip.compress writes it, with a fixed mtime."""
    b = io.BytesIO()
    with gzip.GzipFile(filename=name or '', mode='wb', compresslevel=level, fileobj=b, mtime=mtime) as f:
        f.write(data)
    return b.getvalue()


def zipf(entries):
    """A zip of (name, data, method, level) with fixed dates."""
    b = io.BytesIO()
    with zipfile.ZipFile(b, 'w') as z:
        for name, data, method, level in entries:
            zi = zipfile.ZipInfo(name, date_time=(2026, 12, 3, 12, 0, 0))
            zi.compress_type = method
            zi.external_attr = 0o644 << 16
            z.writestr(zi, data, compress_type=method, compresslevel=level)
    return b.getvalue()


def main():
    os.makedirs(OUT, exist_ok=True)
    t1, t2, t3 = text(20000, 1), text(5000, 2), text(60000, 3)
    files = {
        # gzip: the default level, the strongest, the fastest, a name in the header
        'text6.gz': gz(t1, 6),
        'text9.gz': gz(t3, 9, name='text9.txt'),
        'text1.gz': gz(t2, 1),
        # two members one after the other (as `cat a.gz b.gz` makes)
        'two.gz': gz(t2, 6) + gz(t1, 9),
        # a zip: deflate at three levels, a stored entry, an empty one
        'mixed.zip': zipf([('a.txt', t1, zipfile.ZIP_DEFLATED, 6),
                           ('dir/b.txt', t3, zipfile.ZIP_DEFLATED, 9),
                           ('c.txt', t2, zipfile.ZIP_DEFLATED, 1),
                           ('d.bin', bytes(range(256)) * 8, zipfile.ZIP_STORED, None),
                           ('empty.txt', b'', zipfile.ZIP_DEFLATED, 6)]),
        # a bare zlib stream (as PDF FlateDecode or a git object holds)
        'text.zlib': zlib.compress(t1, 6),
        # not deflate at all: must go through as bytes
        'plain.txt': t2,
    }
    for name, data in files.items():
        with open(os.path.join(OUT, name), 'wb') as f:
            f.write(data)
    print('wrote %d samples in %s' % (len(files), OUT))


if __name__ == '__main__':
    main()
