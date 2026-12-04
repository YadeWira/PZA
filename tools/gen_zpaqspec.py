#!/usr/bin/env python3
"""Writes pas/pzazpaqspec.inc: pzazpaq's predictor written out for each of
PZA's models (pas/pzazpaqcfg.inc, zpaq-std's -m4 and -m5), what libzpaq's
JIT does at run time, here in Pascal at build time.

TModel.Predict and TModel.Update go through the components in a loop and
pick each one's code by its type, its arguments read from the record.
For a header known here, the same code is written out component by
component: no loop, no choice of type, every argument a constant. The
arithmetic is the generic code's, line for line (pzazpaq.pas), so the
blocks are the same bytes; tests compare them with libzpaq's.

    tools/gen_zpaqspec.py           writes pas/pzazpaqspec.inc
    tools/gen_zpaqspec.py --check   fails when it is not what this writes
"""
import os, re, sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
CFG = os.path.join(ROOT, 'pas', 'pzazpaqcfg.inc')
OUT = os.path.join(ROOT, 'pas', 'pzazpaqspec.inc')
COMPSIZE = [0, 2, 3, 2, 3, 4, 6, 6, 3, 5]
CONS, CM, ICM, MATCH, AVG, MIX2, MIX, ISSE, SSE = range(1, 10)


def headers():
    src = open(CFG).read()
    out = []
    for m in re.finditer(r'ZHDR_(\w+): array\[0\.\.(\d+)\] of Byte = \(([^)]*)\);', src):
        b = [int(v) for v in m.group(3).replace('\n', ' ').split(',')]
        assert len(b) == int(m.group(2)) + 1
        out.append((m.group(1), b))
    return out


def components(h):
    """the components, and where HCOMP starts (after COMP's 0)"""
    n = h[6]
    cp = 7
    out = []
    for i in range(n):
        t = h[cp]
        out.append((t, h[cp:cp + COMPSIZE[t]]))
        cp += COMPSIZE[t]
    assert h[cp] == 0
    return out, cp + 1


def predict(name, comps):
    L = ['function SpecPredict_%s(md: TModel): LongInt;' % name,
         'var w, pq, wt: LongInt; newb: Boolean;',
         'begin',
         '  with md do begin',
         '    newb := (c8 = 1) or ((c8 and $F0) = 16);']
    for i, (t, a) in enumerate(comps):
        r = 'cmp[%d]' % i
        if t == CONS:
            continue
        if t == CM:
            L += ['    { %d cm }' % i,
                  '    %s.cxt := h[%d] xor LongWord(hmap4);' % (r, i),
                  '    p[%d] := Stretch(%s.cm[%s.cxt and %d] shr 17);' % (i, r, r, (1 << a[1]) - 1)]
        elif t in (ICM, ISSE):
            L += ['    { %d %s }' % (i, 'icm' if t == ICM else 'isse'),
                  '    if newb then %s.c := Find(%s, %d, h[%d] + AsU32(16 * c8));' % (r, r, a[1] + 2, i),
                  '    %s.cxt := %s.ht[%s.c + LongWord(hmap4 and 15)];' % (r, r, r)]
            if t == ICM:
                L.append('    p[%d] := Stretch(%s.cm[%s.cxt] shr 8);' % (i, r, r))
            else:
                L.append('    p[%d] := Clamp2k(SarLongint(AsI32(%s.cm[%s.cxt * 2]) * p[%d] + AsI32(%s.cm[%s.cxt * 2 + 1]) * 64, 16));'
                         % (i, r, r, a[2], r, r))
        elif t == MATCH:
            L += ['    { %d match }' % i,
                  '    if %s.a = 0 then p[%d] := 0' % (r, i),
                  '    else begin',
                  '      %s.c := (%s.ht[(%s.limit - %s.b) and %d] shr (7 - %s.cxt)) and 1;' % (r, r, r, r, (1 << a[2]) - 1, r),
                  '      p[%d] := Stretch((Z_SDT2K[%s.a] * (LongInt(%s.c) * -2 + 1)) and 32767);' % (i, r, r),
                  '    end;']
        elif t == AVG:
            L += ['    { %d avg }' % i,
                  '    p[%d] := SarLongint(p[%d] * %d + p[%d] * %d, 8);' % (i, a[1], a[3], a[2], 256 - a[3])]
        elif t == MIX2:
            L += ['    { %d mix2 }' % i,
                  '    %s.cxt := (h[%d] + LongWord(c8 and %d)) and %d;' % (r, i, a[5], (1 << a[1]) - 1),
                  '    w := %s.a16[%s.cxt];' % (r, r),
                  '    p[%d] := SarLongint(w * p[%d] + (65536 - w) * p[%d], 16);' % (i, a[2], a[3])]
        elif t == MIX:
            L += ['    { %d mix }' % i,
                  '    %s.cxt := ((h[%d] + LongWord(c8 and %d)) and %d) * %d;' % (r, i, a[5], (1 << a[1]) - 1, a[3]),
                  '    p[%d] := Clamp2k(SarLongint(pza_mix_dot(PLongInt(@%s.cm[%s.cxt]), @p[%d], %d), 8));' % (i, r, r, a[2], a[3])]
        elif t == SSE:
            L += ['    { %d sse }' % i,
                  '    %s.cxt := (h[%d] + LongWord(c8)) * 32;' % (r, i),
                  '    pq := p[%d] + 992;' % a[2],
                  '    if pq < 0 then pq := 0;',
                  '    if pq > 1983 then pq := 1983;',
                  '    wt := pq and 63;',
                  '    pq := pq shr 6;',
                  '    %s.cxt := %s.cxt + LongWord(pq);' % (r, r),
                  '    p[%d] := Stretch(LongInt(((%s.cm[%s.cxt and %d] shr 10) * LongWord(64 - wt) +' % (i, r, r, (32 << a[1]) - 1),
                  '                       (%s.cm[(%s.cxt + 1) and %d] shr 10) * LongWord(wt)) shr 13));' % (r, r, (32 << a[1]) - 1),
                  '    %s.cxt := %s.cxt + LongWord(wt shr 5);' % (r, r)]
        else:
            raise SystemExit('unknown component %d' % t)
    L += ['    Result := Squash(p[%d]);' % (len(comps) - 1), '  end;', 'end;', '']
    return L


def update(name, comps):
    L = ['procedure SpecUpdate_%s(md: TModel; y: LongInt);' % name,
         'var i, err, w: LongInt; pn, k: LongWord;',
         'begin',
         '  with md do begin']
    for i, (t, a) in enumerate(comps):
        r = 'cmp[%d]' % i
        if t in (CONS, AVG):
            continue
        if t in (CM, SSE):
            L += ['    { %d %s }' % (i, 'cm' if t == CM else 'sse'), '    Train(%s, y);' % r]
        elif t == ICM:
            L += ['    { %d icm }' % i,
                  '    k := %s.c + LongWord(hmap4 and 15);' % r,
                  '    %s.ht[k] := StNext(%s.ht[k], y);' % (r, r),
                  '    pn := %s.cm[%s.cxt];' % (r, r),
                  '    pn := pn + AsU32(SarLongint(y * 32767 - LongInt(pn shr 8), 2));',
                  '    %s.cm[%s.cxt] := pn;' % (r, r)]
        elif t == MATCH:
            hm, cm = (1 << a[2]) - 1, (1 << a[1]) - 1
            L += ['    { %d match }' % i,
                  '    with %s do begin' % r,
                  '      if LongInt(c) <> y then a := 0;',
                  '      ht[limit and %d] := Byte(ht[limit and %d] + ht[limit and %d] + y);' % (hm, hm, hm),
                  '      Inc(cxt);',
                  '      if cxt = 8 then begin',
                  '        cxt := 0;',
                  '        limit := (limit + 1) and %d;' % hm,
                  '        if a = 0 then begin',
                  '          b := limit - cm[h[%d] and %d];' % (i, cm),
                  '          if (b and %d) <> 0 then' % hm,
                  '            while (a < 255) and (ht[(limit - a - 1) and %d] = ht[(limit - a - b - 1) and %d]) do' % (hm, hm),
                  '              Inc(a);',
                  '        end else if a < 255 then Inc(a);',
                  '        cm[h[%d] and %d] := limit;' % (i, cm),
                  '      end;',
                  '    end;']
        elif t == MIX2:
            L += ['    { %d mix2 }' % i,
                  '    err := SarLongint((y * 32767 - Squash(p[%d])) * %d, 5);' % (i, a[4]),
                  '    w := %s.a16[%s.cxt];' % (r, r),
                  '    w := w + SarLongint(err * (p[%d] - p[%d]) + (1 shl 12), 13);' % (a[2], a[3]),
                  '    if w < 0 then w := 0;',
                  '    if w > 65535 then w := 65535;',
                  '    %s.a16[%s.cxt] := w;' % (r, r)]
        elif t == MIX:
            L += ['    { %d mix }' % i,
                  '    err := SarLongint((y * 32767 - Squash(p[%d])) * %d, 4);' % (i, a[4]),
                  '    pza_mix_train(PLongInt(@%s.cm[%s.cxt]), @p[%d], %d, err);' % (r, r, a[2], a[3])]
        elif t == ISSE:
            L += ['    { %d isse }' % i,
                  '    err := y * 32767 - Squash(p[%d]);' % i,
                  '    %s.cm[%s.cxt * 2] := AsU32(Clamp512k(AsI32(%s.cm[%s.cxt * 2]) + SarLongint(err * p[%d] + (1 shl 12), 13)));'
                  % (r, r, r, r, a[2]),
                  '    %s.cm[%s.cxt * 2 + 1] := AsU32(Clamp512k(AsI32(%s.cm[%s.cxt * 2 + 1]) + SarLongint(err + 16, 5)));'
                  % (r, r, r, r),
                  '    %s.ht[%s.c + LongWord(hmap4 and 15)] := StNext(%s.cxt, y);' % (r, r, r)]
    L += ['    EndBit(y);', '  end;', 'end;', '']
    return L


def zpaql_ops(hmask, mmask):
    """Each ZPAQL opcode as a Pascal statement on the registers ra rb rc rd
    rf (pzazpaq's TModel.Run, op by op); IMM: its operand byte."""
    R = ['ra', 'rb', 'rc', 'rd']
    MB, MC, HD = 'mm[rb and %d]' % mmask, 'mm[rc and %d]' % mmask, 'hm[rd and %d]' % hmask
    src = R + [MB, MC, HD, 'IMM']
    ops = {}
    for k, r in enumerate(R):
        o = 8 * k
        ops[o + 1] = 'Inc(%s)' % r
        ops[o + 2] = 'Dec(%s)' % r
        ops[o + 3] = '%s := not %s' % (r, r)
        ops[o + 4] = '%s := 0' % r
        ops[o + 7] = '%s := r[IMM]' % r
        if k > 0:
            ops[o] = 't := ra; ra := %s; %s := t' % (r, r)
    for o, m in ((32, MB), (40, MC)):
        ops[o] = 't := %s; %s := Byte(ra); ra := (ra and not LongWord(255)) or t' % (m, m)
        ops[o + 1] = 'Inc(%s)' % m
        ops[o + 2] = 'Dec(%s)' % m
        ops[o + 3] = '%s := not %s' % (m, m)
        ops[o + 4] = '%s := 0' % m
    ops[48] = 't := %s; %s := ra; ra := t' % (HD, HD)
    ops[49] = 'Inc(%s)' % HD
    ops[50] = 'Dec(%s)' % HD
    ops[51] = '%s := not %s' % (HD, HD)
    ops[52] = '%s := 0' % HD
    ops[55] = 'r[IMM] := ra'
    ops[57] = ''
    ops[59] = 'ra := (ra + %s + 512) * 773' % MB
    ops[60] = '%s := (%s + ra + 512) * 773' % (HD, HD)
    # moves: 64 + 8 * dst + src, dst a b c d *b *c *d
    dsts = R + [MB, MC, HD]
    for di, dst in enumerate(dsts):
        for si, sv in enumerate(src):
            o = 64 + 8 * di + si
            if di == si and di < 7:
                ops[o] = ''
            elif di < 4:
                ops[o] = '%s := %s' % (dst, sv)
            elif di < 6:
                ops[o] = '%s := Byte(%s)' % (dst, sv)
            else:
                ops[o] = '%s := %s' % (dst, sv)
    # arithmetic: 128 + 8 * op + src, on ra
    for si, sv in enumerate(src):
        x = sv if si < 4 or si == 7 else 'LongWord(%s)' % sv
        ops[128 + si] = 'ra := ra + %s' % x
        ops[136 + si] = 'ra := ra - %s' % x
        ops[144 + si] = 'ra := ra * %s' % x
        ops[152 + si] = 'if %s <> 0 then ra := ra div %s else ra := 0' % (x, x)
        ops[160 + si] = 'if %s <> 0 then ra := ra mod %s else ra := 0' % (x, x)
        ops[168 + si] = 'ra := ra and %s' % x
        ops[176 + si] = 'ra := ra and not %s' % x
        ops[184 + si] = 'ra := ra or %s' % x
        ops[192 + si] = 'ra := ra xor %s' % x
        ops[200 + si] = 'ra := ra shl (%s and 31)' % x
        ops[208 + si] = 'ra := ra shr (%s and 31)' % x
        ops[216 + si] = 'rf := ra = %s' % x
        ops[224 + si] = 'rf := ra < %s' % x
        ops[232 + si] = 'rf := ra > %s' % x
    # the interpreter's own cases where the source is the register itself
    ops[136] = 'ra := 0'
    ops[168] = ''
    ops[176] = 'ra := 0'
    ops[184] = ''
    ops[192] = 'ra := 0'
    ops[216] = 'rf := True'
    ops[224] = 'rf := False'
    ops[232] = 'rf := False'
    return ops


def run(name, h, comp_end):
    """HCOMP as Pascal: each instruction a labelled statement, jumps gotos"""
    code = h[comp_end:]
    ops = zpaql_ops((1 << h[2]) - 1, (1 << h[3]) - 1)
    # the instructions and where each jump goes
    ins, targets, pc = [], set(), 0
    while pc < len(code):
        op = code[pc]
        at = pc
        pc += 1
        if op == 0 and pc == len(code):
            break
        if op in (39, 47, 63):
            x = code[pc]
            tgt = pc + ((x + 128) & 255) - 127
            pc += 1
            ins.append((at, op, tgt))
            targets.add(tgt)
        elif op == 255:
            tgt = code[pc] + 256 * code[pc + 1]
            pc += 2
            ins.append((at, op, tgt))
            targets.add(tgt)
        elif op == 56:
            ins.append((at, op, None))
        elif op in ops:
            imm = None
            if (op & 7) == 7 and (op >= 64 or op in (7, 15, 23, 31, 55)):
                imm = code[pc]
                pc += 1
            ins.append((at, op, imm))
        else:
            raise SystemExit('%s: ZPAQL op %d at %d not known here' % (name, op, at))
    starts = set(i[0] for i in ins)
    for t in targets:
        if t not in starts:
            raise SystemExit('%s: a jump to %d, not an instruction' % (name, t))
    L = ['procedure SpecRun_%s(md: TModel; input: LongWord);' % name]
    if targets:
        L.append('label ' + ', '.join('L%d' % t for t in sorted(targets)) + ';')
    L += ['var ra, rb, rc, rd, t: LongWord; rf: Boolean;',
          'begin',
          '  with md do begin',
          '    ra := input; rb := b; rc := c; rd := d; rf := f;']
    for at, op, x in ins:
        lab = 'L%d: ' % at if at in targets else ''
        if op == 39:
            st = 'if rf then goto L%d' % x
        elif op == 47:
            st = 'if not rf then goto L%d' % x
        elif op in (63, 255):
            st = 'goto L%d' % x
        elif op == 56:
            st = 'begin a := ra; b := rb; c := rc; d := rd; f := rf; Exit; end'
        else:
            st = ops[op].replace('r[IMM]', 'r[%d]' % (x or 0)).replace('IMM', 'LongWord(%d)' % (x or 0)) if x is not None else ops[op]
            if 'IMM' in st:
                raise SystemExit('%s: op %d without its operand' % (name, op))
        if ';' in st and not st.startswith('begin') and not st.startswith('if'):
            st = 'begin ' + st + '; end'
        L.append('    %s%s; { %d: op %d }' % (lab, st, at, op))
    L += ['    ZFail(\'ZPAQL execution error\');', '  end;', 'end;', '']
    return L


def main():
    hs = headers()
    L = ['{ Written by tools/gen_zpaqspec.py from pzazpaqcfg.inc: do not edit.',
         '  TModel.Predict and Update written out for each of PZA\'s models, every',
         '  component\'s arguments a constant (the generic code\'s arithmetic, line',
         '  for line), and TModel.Run: the HCOMP program as Pascal, an instruction',
         '  a statement. }', '{$goto on}', '']
    for name, h in hs:
        comps, hstart = components(h)
        L += run(name, h, hstart) + predict(name, comps) + update(name, comps)
    L += ['{ the written-out predictor for a header known here, else nil }',
          'procedure SpecFor(const hdr: TBytes; out pr: TSpecPredict; out up: TSpecUpdate; out ru: TSpecRun);',
          'begin',
          '  pr := nil; up := nil; ru := nil;']
    for name, h in hs:
        L += ['  if (Length(hdr) = %d) and CompareMem(@hdr[0], @ZHDR_%s[0], %d) then begin' % (len(h), name, len(h)),
              '    pr := @SpecPredict_%s; up := @SpecUpdate_%s; ru := @SpecRun_%s; Exit;' % (name, name, name),
              '  end;']
    L += ['end;', '']
    text = '\n'.join(L)
    if '--check' in sys.argv[1:]:
        if open(OUT).read() != text:
            raise SystemExit('FAIL: %s is not what tools/gen_zpaqspec.py writes' % os.path.relpath(OUT, ROOT))
        print('written-out predictor up to date: %d models' % len(hs))
        return
    open(OUT, 'w').write(text)
    print('wrote', OUT, len(hs), 'models')


if __name__ == '__main__':
    main()
