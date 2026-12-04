# PJA: the ZPAQL compiler, vendored

PJA (https://github.com/YadeWira/PJA), commit `114c395` (the latest that
touches `tools/zpaql`): `tools/zpaql/zpaqlc.py`, `zpaqlvm.py` and
`test_zpaqlc.py`, copied as they are into `zpaql/`. MIT, the same author.

PZA's zpaq-std codec compiles its ZPAQL decoder with them. They are pinned:
the decoder's bytecode must not change once a codec is published, so an
update means regenerating the decoder and comparing it. A compiler bug goes
to PJA, not into this copy (one zpaqlc for the family). CI runs
`test_zpaqlc.py`.
