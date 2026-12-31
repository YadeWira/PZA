#!/bin/sh
# What CI runs on every platform: build (FPC from $FPC), the unit tests,
# the command line's checks, the selftest, the round trip of every sample,
# and hash.txt: the SHA-256 of every sample's .pza, which must be the same
# everywhere; and libpza (pas/lib: its C test, and 7-Zip with the plugin
# where there is one). (Adapted from POA's and PEA's .github/test.sh.)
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
# the images in a zip: six taken (one of them a repeat); not the
# cut ones, nor those that would not come out smaller than by the model
"$OUT/pza" info tests/samples/images.zip | grep -q ', 6 images' || { "$OUT/pza" info tests/samples/images.zip | tail -1; echo 'FAIL: images.zip'; exit 1; }
# a PDF's streams, each up to its own "endstream": seven taken, two that
# are not whole refused (one of them cut, right before a good one), a JPEG
"$OUT/pza" info tests/samples/doc.pdf | grep -q ', 7 streams, 1 images (2 not rebuilt)' || { "$OUT/pza" info tests/samples/doc.pdf | tail -1; echo 'FAIL: doc.pdf'; exit 1; }
"$OUT/pza" info tests/samples/movie.swf | grep -q ', 1 streams' || { echo 'FAIL: movie.swf'; exit 1; }
[ "$(wc -c < "$D/movie.swf.pza")" -lt "$(wc -c < tests/samples/movie.swf)" ] || { echo 'FAIL: movie.swf is only stored'; exit 1; }
# a PDF of thousands of streams alike: smaller with none opened
python3 -c "
import sys, zlib
s = zlib.compress(b'q 0.1 0 0 0.1 0 0 cm\nBT /F1 12 Tf (page) Tj ET\nQ\n' * 2)
open(sys.argv[1], 'wb').write(b'%PDF-1.4\n' + b''.join(b'%d 0 obj<</Filter/FlateDecode>>stream\n' % i + s + b'\nendstream endobj\n' for i in range(3000)))" "$D/alike.pdf"
"$OUT/pza" a -q --fast --no-sync "$D/alike.pdf" -o "$D/x/alike.pza" && "$OUT/pza" x -q --no-sync "$D/x/alike.pza" -o "$D/x/alike.pdf" \
  && cmp -s "$D/alike.pdf" "$D/x/alike.pdf" && [ "$(wc -c < "$D/x/alike.pza")" -lt 5000 ] || { echo 'FAIL: alike.pdf'; exit 1; }
rm "$D/alike.pdf" "$D/x/alike.pza" "$D/x/alike.pdf"
# the reader without memory agrees with the parser
"$OUT/tests/test_skim" vendor/ppa/tests/recipes/*.zlib
# made to take memory: a zip of 300 MB of zeros (more than PZA opens for its
# size: raw bytes), a gzip of
# 2.4 million empty blocks, at its start and after 1 MB of bytes; a PDF whose
# candidates each read on to its end and are refused there; on Linux with 1.5 GB
# of address space, which 0.2.0 passed
python3 - "$D" <<'PY'
import sys, zipfile
d = sys.argv[1]
with zipfile.ZipFile(d + '/zeros.zip', 'w', zipfile.ZIP_DEFLATED) as z:
    z.writestr('zeros', bytes(300 * 1000 * 1000))
four = sum(2 << (10 * i) for i in range(4)).to_bytes(5, 'little')
with open(d + '/blocks.gz', 'wb') as f:
    f.write(b'\x1f\x8b\x08\0\0\0\0\0\0\3' + four * 600000 + b'\3\0' + bytes(8))
import random
random.seed(1)
b = b''.join(b'\0' + (50000).to_bytes(2, 'little') + (15535).to_bytes(2, 'little') + random.randbytes(50000) for _ in range(20))
with open(d + '/late.gz', 'wb') as f:
    f.write(b'\x1f\x8b\x08\0\0\0\0\0\0\3' + b + four * 600000 + b'\3\0' + bytes(8))
u = b'stream\n\x78\1'
one = b'\0' + (48 + 1).to_bytes(2, 'little') + (65535 - 49).to_bytes(2, 'little') + random.randbytes(40) + u
with open(d + '/chain.pdf', 'wb') as f:
    f.write(b'%PDF-1.4\n' + u + one * 18000 + b'\7')
# images of a few KB that declare hundreds of MB: a flat PNG, one with a
# second IHDR, a tall interlaced one, a JPEG whose height comes in a DNL
import struct, zlib
def ch(t, d): return struct.pack('>I', len(d)) + t + d + struct.pack('>I', zlib.crc32(t + d))
def ihdr(w, h, b=8, i=0): return ch(b'IHDR', struct.pack('>IIBBBBB', w, h, b, 0, 0, 0, i))
def seg(m, d): return bytes([255, m]) + struct.pack('>H', len(d) + 2) + d
S, E = b'\x89PNG\r\n\x1a\n', ch(b'IEND', b'')
z = zlib.compress(bytes(20000 * 20001), 9)
ht = b''.join(seg(0xC4, bytes([c, 1] + [0] * 16)) for c in (0, 16))
j = (b'\xff\xd8' + seg(0xDB, b'\0' + b'\1' * 64) + seg(0xC0, struct.pack('>BHHB', 8, 0, 16384, 1) + b'\1\x11\0') + ht
     + seg(0xDA, b'\1\1\0\0\x3f\0') + random.randbytes(300).replace(b'\xff', b'\0') + seg(0xDC, struct.pack('>H', 16384)) + b'\xff\xd9')
with zipfile.ZipFile(d + '/pixels.zip', 'w') as f:
    f.writestr('flat', S + ihdr(20000, 20000) + ch(b'IDAT', z) + E)
    f.writestr('two', S + ihdr(16, 16) + ch(b'IDAT', zlib.compress(bytes(272))) + ihdr(20000, 20000) + ch(b'IDAT', z) + E)
    f.writestr('tall', S + ihdr(64, 40000000, 1, 1) + ch(b'IDAT', z) + ch(b'teXt', random.randbytes(300000)) + E)
    for i in range(4): f.writestr('dnl%d' % i, j[:-2] + seg(0xFE, b'%d' % i) + j[-2:])
PY
for n in zeros.zip blocks.gz late.gz pixels.zip chain.pdf; do
  ( [ "$(uname -s)" != Linux ] || ulimit -v 1500000
    "$OUT/pza" a -q --fast --no-sync -th 1 "$D/$n" -o "$D/x/$n.pza" && "$OUT/pza" x -q --no-sync -th 1 "$D/x/$n.pza" -o "$D/x/$n" ) \
    && cmp -s "$D/$n" "$D/x/$n" || { echo "FAIL: $n, made to take memory"; exit 1; }
  rm "$D/$n" "$D/x/$n" "$D/x/$n.pza"      # (not in hash.txt: Python's zlib made them)
done
echo "files made to take memory: back"
# .pza files made by hand whose images' streams, of a few hundred bytes,
# hold hundreds of MB of pixels: refused before any is decoded
for f in tests/bad/image-*.pza; do
  r=0; ( [ "$(uname -s)" != Linux ] || ulimit -v 600000; "$OUT/pza" t --max-output=0 "$f" ) > "$OUT/bad.txt" 2>&1 || r=$?
  [ $r = 1 ] && grep -q 'damaged: .*image' "$OUT/bad.txt" || { cat "$OUT/bad.txt"; echo "FAIL: $f (exit $r)"; exit 1; }
done
echo "images made by hand: refused"
# a .pza whose zpaq block has a model of its own: one that never ends, one of
# 4 GiB; refused at once
python3 - "$D" <<'PY'
import sys
def model(comp, code):
    h = bytes([0, 0, 0, 0, 1]) + comp + b'\0' + code + b'\0'
    return b'PZA\x1a\1\0' + (100).to_bytes(8, 'little') + bytes(16) + bytes([1, 1, 1, 0, 100]) + \
        b'zPQ\1\1' + len(h).to_bytes(2, 'little') + h + b'\1\0\0\0' + b'\xff' * 64
open(sys.argv[1] + '/hang.pza', 'wb').write(model(bytes([1, 128]), bytes([0x3f, 0xfe])))
open(sys.argv[1] + '/huge.pza', 'wb').write(model(bytes([2, 30, 255]), bytes([0x38])))
PY
for n in hang huge; do
  "$OUT/pza" t "$D/$n.pza" 2>&1 | grep -q "a zpaq model PZA does not write" || { echo "FAIL: $n.pza"; exit 1; }
  rm "$D/$n.pza"
done
echo "zpaq models made by hand: refused"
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
# and by itself, from the tarball zpaq-std vendors, at the commit under test
if [ "$(uname -s)" = Linux ] && git cat-file -e HEAD:pas/plugin/VENDOR.md 2> /dev/null; then
  rm -rf "$OUT/tarball"; mkdir -p "$OUT/tarball"
  bash tools/zpaqstd_tarball.sh "$OUT/tarball" HEAD > /dev/null
  (cd "$OUT/tarball" && tar xzf pza-*-zpaqstd.tar.gz && cd pza-*-zpaqstd/ && sha256sum -c --quiet SHA256SUMS \
    && PZA_COMMIT=tarball sh pas/plugin/build.sh out > ../log 2>&1) \
    || { cat "$OUT/tarball/log"; echo "FAIL: the plugin does not build from its tarball"; exit 1; }
  echo "plugin: builds from its tarball"
fi
echo "== libpza"
# a C compiler given by its full path (MSYS2's MinGW-w64 gcc on Windows)
# needs its own folder on PATH for its DLLs and its cc1/as; without it, it
# fails without a word (from PJA's test.sh)
case ${CC:-} in /*) PATH=$(dirname "$CC"):$PATH; export PATH ;; esac
case "$(uname -s)" in MINGW*|MSYS*|CYGWIN*) EXE=.exe ;; *) EXE= ;; esac
FPC=${FPC:-fpc}
sh pas/lib/build.sh "$OUT/lib" > "$OUT/lib.log" 2>&1 || { cat "$OUT/lib.log"; echo "FAIL: libpza did not build"; exit 1; }
LIBF=$(tail -1 "$OUT/lib.log")
# its C objects call no library either (the DLL has no C runtime)
# (pzafilter_*: the Pascal side's, which pza7z.o calls)
# (the 32-bit PIC objects name the GOT, which the linker makes: not a library)
if [ "$(uname -s)" = Linux ] && command -v nm > /dev/null; then
  nm "$OUT"/lib/c/*.o | awk '$2 ~ /^[TDBR]$/ {print $3}' | sort -u > "$OUT/lib/defined.txt"
  nm -u "$OUT"/lib/c/*.o | awk 'NF {print $NF}' | grep -v ':$' | grep -vx -e '_GLOBAL_OFFSET_TABLE_' -e 'pzafilter_[a-z]*' | sort -u | comm -23 - "$OUT/lib/defined.txt" > "$OUT/lib/undefined.txt"
  if [ -s "$OUT/lib/undefined.txt" ]; then cat "$OUT/lib/undefined.txt"; echo "FAIL: libpza's C objects need a library"; exit 1; fi
fi
# the test finds the library by its rpath alone (no DYLD_LIBRARY_PATH: on
# macOS the install name a program records is @rpath/pza.dylib, not the
# path the library was built at)
RP=; case "$(uname -s)" in Linux) RP="-pthread -Wl,-rpath,$(dirname "$LIBF")" ;; Darwin) RP="-Wl,-rpath,$(dirname "$LIBF")" ;; esac
if [ "$(uname -s)" = Darwin ]; then
  ID=$(otool -D "$LIBF" | tail -1)
  [ "$ID" = "@rpath/pza.dylib" ] || { echo "FAIL: libpza's install name is $ID"; exit 1; }
fi
# shellcheck disable=SC2086
${CC:-cc} -O2 -Ipas/lib pas/lib/test_lib.c -o "$OUT/lib/test_lib$EXE" "$LIBF" $RP
LIBSET="tests/samples/mixed.zip tests/samples/text.zlib tests/samples/two.gz"
# shellcheck disable=SC2086
PZA_FILTER_OUT="$D/samples.pzaf" PZA_FILTER_IN=tests/compat/filter1/samples.pzaf "$OUT/lib/test_lib$EXE" $LIBSET > "$OUT/lib/test.txt" \
  || { cat "$OUT/lib/test.txt"; echo "FAIL: libpza's test"; exit 1; }
tail -3 "$OUT/lib/test.txt"
# and the images (apart: the stream of an earlier release holds the three above)
"$OUT/lib/test_lib$EXE" tests/samples/images.zip > "$OUT/lib/test2.txt" \
  || { cat "$OUT/lib/test2.txt"; echo "FAIL: libpza's test with images"; exit 1; }
tail -1 "$OUT/lib/test2.txt"
# with little memory left: an error, never the end of the host nor a damaged
# heap (0.2.1's fail here): libpza and the zpaq-std plugin
# (a 64-bit Python does not load the 32-bit library)
if [ "$(uname -s)" = Linux ] && python3 -c 'import ctypes, sys; ctypes.CDLL(sys.argv[1])' "$LIBF" 2> /dev/null; then
  LM=
  for l in "$LIBF" "$P"; do
    PZA_TEST_THREADS=4 python3 pas/tests/check_low_memory.py "$l" tests/samples/mixed.zip & LM="$LM $!"
  done
  for p in $LM; do wait "$p" || { echo "FAIL: with little memory"; exit 1; }; done
fi
case "$LIBF" in *.dll)
  L="$OUT/lowmem"; rm -rf "$L"; mkdir -p "$L"
  ${CC:-cc} -O1 -static pas/tests/low_memory_win.c -o "$L/low_memory.exe" -lpsapi \
    || { echo "FAIL: low_memory_win.c did not build"; exit 1; }
  cp "$LIBF" "$L/lib.dll"; cp "$P" "$L/plugin.dll"
  LM=
  for d in "lib images 0 700000 14000" "plugin mixed 0 60000 4000"; do
    # shellcheck disable=SC2086
    set -- $d
    cp "tests/samples/$2.zip" "$L/$1.zip"
    (cd "$L" && ./low_memory.exe "$1.dll" "$1.zip" 4 "$3" "$4" "$5") & LM="$LM $!"
  done
  for p in $LM; do wait "$p" || { echo "FAIL: with little memory"; exit 1; }; done ;;
esac
# 7-Zip 23 or later (not p7zip, whose IUnknown differs): a copy with the
# plugin in its Codecs folder (the same word size as the library), an
# archive written and extracted. Linux: 7-Zip's package; Windows: the
# 7-Zip installed (64-bit on the runners), and for a 32-bit library a
# 32-bit 7-Zip in SEVEN32 if one is given
case "$LIBF" in
  *.dll) SEVEN="/c/Program Files/7-Zip"; SLIB=7z.dll
    [ -f "$SEVEN/$SLIB" ] || { S=$(command -v 7z 2> /dev/null) && SEVEN=$(dirname "$S"); } || SEVEN= ;;
  *.so) SEVEN=/usr/lib/7zip; SLIB=7z.so ;;
  *) SEVEN=; SLIB= ;;
esac
case "${CC:-} $FPC" in *-m32*|*i386*) SEVEN=${SEVEN32:-} ;; esac
if [ -z "$SEVEN" ] || [ ! -f "$SEVEN/$SLIB" ] || [ ! -f "$SEVEN/7z$EXE" ]; then
  echo "7-Zip: none of the library's word size here, not tried"
else
  Z="$OUT/7z"; rm -rf "$Z" "$OUT/7in" "$OUT/7x" "$OUT/a.7z"; mkdir -p "$Z/Codecs" "$OUT/7in" "$OUT/7x"
  cp "$SEVEN/7z$EXE" "$SEVEN/$SLIB" "$Z/"
  cp "$LIBF" "$Z/Codecs/"
  cp tests/samples/* README.md "$OUT/7in/"
  "$Z/7z$EXE" i | grep -q '37F80 PZA1' || { echo "FAIL: 7-Zip does not list PZA1 (37F80)"; exit 1; }
  # a fresh folder and -y: 7-Zip asks before replacing a file, and waits for
  # an answer that never comes; a hang is a failure anyway (timeout where
  # there is one)
  TO=; command -v timeout > /dev/null && TO="timeout 600"
  # -mf=off: otherwise 7-Zip puts its own BCJ2 before PZA1 on executables
  (cd "$OUT/7in" && $TO "../7z/7z$EXE" a -bso0 -bsp0 -mf=off -m0=PZA1 -m1=LZMA2 ../a.7z .) || { echo "FAIL: 7z a (exit $?)"; exit 1; }
  "$Z/7z$EXE" l -slt "$OUT/a.7z" | grep -q '^Method = .*PZA1' || { echo "FAIL: the archive's method is not PZA1"; exit 1; }
  $TO "$Z/7z$EXE" x -y -bso0 -bsp0 -o"$OUT/7x" "$OUT/a.7z" || { echo "FAIL: 7z x (exit $?)"; exit 1; }
  for f in "$OUT"/7in/*; do
    cmp -s "$f" "$OUT/7x/$(basename "$f")" || { echo "FAIL: 7-Zip: $(basename "$f") does not come back"; exit 1; }
  done
  echo "7-Zip with the PZA1 plugin: every file back, $(wc -c < "$OUT/a.7z" | tr -d ' ') bytes"
fi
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
