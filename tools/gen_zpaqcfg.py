#!/usr/bin/env python3
"""Writes pas/pzazpaqcfg.inc: the compiled ZPAQL headers of the models PZA
uses, the ones zpaq-std (libzpaq's makeConfig) writes for -m4 and -m5,
binary and text, blocks 4 (16 MiB) and 6 (64 MiB). Each header is what
libzpaq's ZPAQL::write gives for the configuration (no PCOMP).

    tools/gen_zpaqcfg.py DIR     DIR has m{4,5}b{4,6}{binary,text}.hdr,
                                 made by libzpaq (zref h CONFIG OUT) from the
                                 configurations zpaq-std prints
"""
import os, sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = os.path.join(ROOT, 'pas', 'pzazpaqcfg.inc')
METHODS = {
    'm4b4binary': 'x4,0ci1,1,1,1,2am', 'm4b4text': 'x4,0ci1,1,1,1,2awm',
    'm4b6binary': 'x6,0ci1,1,1,1,2am', 'm4b6text': 'x6,0ci1,1,1,1,2awm',
    'm5b4binary': 'x4,0w1i1c256ci1,1,1,1,1,1,2ac0,2,0,255i1c0,3,0,0,255i1c0,4,0,0,0,255i1mm16ts19t0',
    'm5b4text': 'x4,0w2c0,1010,255i1c256ci1,1,1,1,1,1,2ac0,2,0,255i1c0,3,0,0,255i1c0,4,0,0,0,255i1mm16ts19t0',
    'm5b6binary': 'x6,0w1i1c256ci1,1,1,1,1,1,2ac0,2,0,255i1c0,3,0,0,255i1c0,4,0,0,0,255i1mm16ts19t0',
    'm5b6text': 'x6,0w2c0,1010,255i1c256ci1,1,1,1,1,1,2ac0,2,0,255i1c0,3,0,0,255i1c0,4,0,0,0,255i1mm16ts19t0',
}


def main():
    d = sys.argv[1]
    out = ['{ The compiled ZPAQL headers of PZA\'s models (written by',
           '  tools/gen_zpaqcfg.py from what libzpaq compiles): zpaq-std\'s -m4 and -m5,',
           '  binary and text, blocks 4 and 6. Index: ZCFG_M4/ZCFG_M5 + ZCFG_B6 (2) +',
           '  ZCFG_TEXT (1). }', 'const']
    names = []
    for lv in ('m4', 'm5'):
        for b in ('b4', 'b6'):
            for t in ('binary', 'text'):
                names.append(lv + b + t)
    for nm in names:
        h = open(os.path.join(d, nm + '.hdr'), 'rb').read()
        out.append('  { %s }' % METHODS[nm])
        out.append('  ZHDR_%s: array[0..%d] of Byte = (' % (nm.upper(), len(h) - 1))
        for i in range(0, len(h), 16):
            out.append('    ' + ', '.join(str(v) for v in h[i:i + 16]) + (',' if i + 16 < len(h) else ');'))
    open(OUT, 'w').write('\n'.join(out) + '\n')
    print('wrote', OUT)


if __name__ == '__main__':
    main()
