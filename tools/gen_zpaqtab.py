#!/usr/bin/env python3
"""Writes pas/pzazpaqtab.inc: libzpaq's constant tables (libzpaq 7.12, from
zpaq 7.15, by Matt Mahoney, public domain), copied from libzpaq.cpp as they
are: sns (the bit history state table), sdt2k, sdt, ssquasht (the middle of
squash) and stdt (the run lengths stretch is built from).

    tools/gen_zpaqtab.py LIBZPAQ.CPP
"""
import os, re, sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = os.path.join(ROOT, 'pas', 'pzazpaqtab.inc')
TABLES = [('sns', 'U8', 'Byte', 1024), ('sdt2k', 'int', 'LongInt', 256), ('sdt', 'int', 'LongInt', 1024),
          ('ssquasht', 'U16', 'Word', 1344), ('stdt', 'U8', 'Byte', 712)]


def main():
    src = open(sys.argv[1]).read()
    out = ['{ libzpaq\'s constant tables (libzpaq 7.12 of zpaq 7.15, Matt Mahoney,',
           '  public domain), written by tools/gen_zpaqtab.py from libzpaq.cpp. }', 'const']
    for name, ctype, ptype, n in TABLES:
        m = re.search(r'static const %s %s\[%d\]\s*=\s*\{(.*?)\};' % (ctype, name, n), src, re.S)
        if not m:
            sys.exit('%s not found' % name)
        vals = [int(v) for v in re.findall(r'-?\d+', m.group(1))]
        if len(vals) != n:
            sys.exit('%s: %d values, want %d' % (name, len(vals), n))
        out.append('  Z_%s: array[0..%d] of %s = (' % (name.upper(), n - 1, ptype))
        for i in range(0, n, 12):
            line = ', '.join(str(v) for v in vals[i:i + 12])
            out.append('    ' + line + (',' if i + 12 < n else ');'))
    open(OUT, 'w').write('\n'.join(out) + '\n')
    print('wrote', OUT)


if __name__ == '__main__':
    main()
