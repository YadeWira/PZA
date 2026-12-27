# PJA: the JPEG codec and the ZPAQL compiler, vendored

## The codec: `pas/`

PJA (https://github.com/YadeWira/PJA), tag `v0.9.25`, commit `227c84a`:
pjacodec, PJA's codec stream, for the JPEG and JPEG-LS images inside a file
(`pas/pzaimage.pas`), and what it uses (pjajpeg, pjajls, pjaj2k, pjamodel,
pjaarith, pjastage, pjathread, pjareserve, pjablake3, pjav7; `pja.inc`, `pjacoef.inc`;
`pjav7c.c pjav7c_loop.h pjasysc.c b3chunks.c`, built by
`pas/build_imgc.sh`; PJA's `build_c.sh`, for its flags). MIT (`LICENSE`);
`NOTICE` has the third-party notes. Not taken: the JPEG 2000 models
(pjaj2km, pjaj2kpx). PJA's streams are fixed since its 0.9.0;
PZA writes and reads its versions 5 and 7 (no parts). Copied as
they are; to update, copy the same files from a newer tag.

## The ZPAQL compiler: `zpaql/`

PJA (https://github.com/YadeWira/PJA), commit `114c395` (the latest that
touches `tools/zpaql`): `tools/zpaql/zpaqlc.py`, `zpaqlvm.py` and
`test_zpaqlc.py`, copied as they are into `zpaql/`. MIT, the same author.

PZA's zpaq-std codec compiles its ZPAQL decoder with them. They are pinned:
the decoder's bytecode must not change once a codec is published, so an
update means regenerating the decoder and comparing it. A compiler bug goes
to PJA, not into this copy (one zpaqlc for the family). CI runs
`test_zpaqlc.py`.
