#!/bin/sh
# What CI runs on every platform: build (FPC from $FPC), the unit tests,
# the command line's checks, the selftest, the round trip of every sample,
# and hash.txt: the SHA-256 of every sample's .pza, which must be the same
# everywhere. (Adapted from POA's .github/test.sh; libpza comes later.)
set -eu
# the same order of files everywhere (the globs sort by the locale)
LC_ALL=C; export LC_ALL
HERE=$(cd "$(dirname "$0")/.." && pwd)
cd "$HERE"
./build.sh build/ci
OUT=$HERE/build/ci
T=$OUT/tests
# a command's last line, or all it said and the end when it fails (a pipe
# to tail would give tail's exit code, and a failed check would pass)
last() {
  if "$@" > "$OUT/last.txt" 2>&1; then tail -1 "$OUT/last.txt"
  else cat "$OUT/last.txt"; echo "FAIL: $*"; exit 1; fi
}
last "$T/test_blake3" pas/tests/kat.txt
# the model against libzpaq: each block the same bytes as libzpaq's, with
# the written-out predictor (pzazpaqspec.inc) and with the generic one
"$T/test_zpaq" golden tests/zpaq/golden.txt tests/samples
# the written-out predictor up to date with its generator
python3 tools/gen_zpaqspec.py --check
last env PZA="$OUT/pza" pas/tests/cli.sh
last "$OUT/pza" selftest
# the round trip of every sample, and the .pza of each, hashed
D=$OUT/pzas
rm -rf "$D"; mkdir -p "$D/x"
for f in tests/samples/*; do
  n=$(basename "$f")
  "$OUT/pza" a -q --no-sync "$f" -o "$D/$n.pza"
  "$OUT/pza" x -q --no-sync "$D/$n.pza" -o "$D/x/$n"
  cmp -s "$f" "$D/x/$n" || { echo "FAIL: $n does not come back"; exit 1; }
done
echo "every sample back"
# what earlier builds wrote keeps opening (doc/STABILITY.md): each file
# verified against the size and BLAKE3 it carries
last "$OUT/pza" t tests/compat/*/*.pza
# streams of zlib-ng (PPA's golden ones), their .pza hashed too
for f in vendor/ppa/tests/recipes/*-zngk2-*.zlib; do
  n=$(basename "$f")
  "$OUT/pza" a -q --no-sync "$f" -o "$D/$n.pza"
  "$OUT/pza" x -q --no-sync "$D/$n.pza" -o "$D/x/$n"
  cmp -s "$f" "$D/x/$n" || { echo "FAIL: $n does not come back"; exit 1; }
done
# a file's data in several zpaq blocks (MODEL_ZPAQ_BLOCKS, blocks of a
# third of mixed.zip): the same payload on 1 and 3 threads, hashed
last "$T/test_format" tests/samples/mixed.zip "$D/mixed.zip.blocks"
# zpaq-std's codec pza1: its ZPAQL up to date with its sources (and the
# compiler's own tests), every sample through its stream and back, and its
# PCOMP in zpaqlvm on the samples, one block of segments (its streams are
# hashed with the .pza files)
python3 tools/gen_pzadec.py --check
(cd vendor/pja/zpaql && last python3 test_zpaqlc.py)
"$T/test_pza1" tests/samples/* > "$OUT/pza1.txt" || { cat "$OUT/pza1.txt"; exit 1; }
VM=
for f in tests/samples/*.gz tests/samples/*.zlib tests/samples/*.zip; do
  n=$(basename "$f")
  a=$("$T/test_pza1" -seg "$f" "$D/$n.pza1")
  # the interpreter is slow: the small ones (a gzip of two members, a zlib)
  case $n in text1.gz|two.gz|text.zlib) VM="$VM $D/$n.pza1 $f $a" ;; esac
done
python3 tools/pza1_vm.py $VM
# zpaq-std's plugin builds
P=$(sh pas/plugin/build.sh "$OUT/plugin") || { echo "$P"; echo "FAIL: the zpaq-std plugin did not build"; exit 1; }
echo "plugin: $(basename "$P")"
# vendor/ppa's golden streams through the engine as PZA builds it: each
# recipe's kind and size must be the same on every platform
"$T/probe_deflate" vendor/ppa/tests/recipes/*.raw > "$OUT/probe.txt"
"$T/probe_deflate" -z vendor/ppa/tests/recipes/*.zlib >> "$OUT/probe.txt"
sed 's/, [0-9]* ms$//' "$OUT/probe.txt" > "$OUT/recipes.txt"
if grep -v ': kind ' "$OUT/recipes.txt"; then echo "FAIL: a golden stream not rebuilt"; exit 1; fi
echo "golden streams: $(wc -l < "$OUT/recipes.txt") rebuilt"
python3 -c '
import hashlib, os, sys
d = sys.argv[1]
for n in sorted(os.listdir(d)):
    p = os.path.join(d, n)
    if os.path.isfile(p):
        print(hashlib.sha256(open(p, "rb").read()).hexdigest(), n)
 ' "$D" > hash.txt
echo "$(python3 -c 'import hashlib,sys; print(hashlib.sha256(open(sys.argv[1],"rb").read()).hexdigest())' "$OUT/recipes.txt") golden-recipes" >> hash.txt
echo "hash.txt: $(wc -l < hash.txt) streams"
