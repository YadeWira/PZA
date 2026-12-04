#!/usr/bin/env python3
"""pza1's PCOMP (pas/plugin/pza1zpaql.inc's config, as tools/gen_pzadec.py
makes it) run in PJA's zpaqlvm on segments, each against its file:

    pza1_vm.py SEG FILE H M K [SEG FILE H M K ...]

SEG is what test_pza1 -seg writes (the file's size, u32, then the pza1
stream), H M K the $3 $4 $5 it prints. All the segments go through one
machine, one after another, as zpaq runs a block's segments: the decoder
must start afresh after each. The interpreter is slow: small files."""
import os, sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(os.path.dirname(HERE), 'vendor', 'pja', 'zpaql'))
sys.path.insert(0, HERE)
import zpaqlvm, gen_pzadec

a = sys.argv[1:]
if not a or len(a) % 5:
    sys.exit(__doc__)
cfg = gen_pzadec.config()[0]
segs, files, h, m, k = [], [], 0, 0, 0
for i in range(0, len(a), 5):
    segs.append(open(a[i], 'rb').read())
    files.append(open(a[i + 1], 'rb').read())
    h, m, k = max(h, int(a[i + 2])), max(m, int(a[i + 3])), max(k, int(a[i + 4]))
outs, steps, size = zpaqlvm.run_segments(cfg, segs, [0, 0, h, m, k])
bad = 0
for i, (o, f) in enumerate(zip(outs, files)):
    if o != f:
        print('FAIL: %s does not come back from the ZPAQL' % a[5 * i + 1])
        bad += 1
if bad:
    sys.exit(1)
print('pza1 ZPAQL: %d segments back, %d instructions' % (len(segs), steps))
