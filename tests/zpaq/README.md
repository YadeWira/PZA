# The model's golden blocks

`golden.txt`: one line per block, `BLAKE3-128 model sample`. Each is the
BLAKE3-128 of the zpaq block that libzpaq 7.12 (zpaq 7.15's sources,
built with `-DNOJIT`) writes for `tests/samples/<sample>` with the model's
configuration (`Compressor::startBlock(config)`, one segment with no name,
no comment and no SHA-1, `endBlock`). `build/tests/test_zpaq golden` makes
the same blocks with `pas/pzazpaq.pas` and checks every hash, and that every
block decompresses back; CI runs it on every platform.

The configurations are zpaq-std's `-m4` and `-m5` (binary and text, blocks
4 and 6), compiled by libzpaq into `pas/pzazpaqcfg.inc`
(`tools/gen_zpaqcfg.py`).
