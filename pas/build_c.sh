#!/bin/sh
# The C part PZA links: pzazpaqc.c (the model's mixer loops) and PPA's
# deflate engine (vendor/ppa/pas: zlib's
# longest_match, the deflate parser's loops, the predictor's, miniz's,
# libdeflate's and zopfli's compressors, the memory functions), built with
# PPA's own flags (vendor/ppa/pas/build_c.sh), into objects that FreePascal
# finds through -Fo<dir>.
#
#   pas/build_c.sh <out dir> [extra C flags]
#
# CC picks the compiler (cc by default), as PPA's.
set -eu
OUT=${1:?usage: build_c.sh <out dir> [extra C flags]}
shift
HERE=$(cd "$(dirname "$0")" && pwd)
V=$HERE/../vendor/ppa
CC=${CC:-cc}
FLAGS="-O3 -fwrapv -ffp-contract=off -fno-stack-protector"
if $CC --version 2>/dev/null | grep -qi clang; then
  FLAGS="$FLAGS -fno-builtin"
else
  FLAGS="$FLAGS -fno-tree-loop-distribute-patterns"
fi
case "$CC $*" in
  *-m32*|*i686*|*i386*) FLAGS="$FLAGS -fno-pic" ;;
esac
mkdir -p "$OUT"
# shellcheck disable=SC2086
$CC $FLAGS "$@" -c "$HERE/pzazpaqc.c" -o "$OUT/pzazpaqc.o"
for f in ppazlibc ppadeflatec ppacorrc ppaminizc ppamemc; do
  # shellcheck disable=SC2086
  $CC $FLAGS "$@" -c "$V/pas/$f.c" -o "$OUT/$f.o"
done
# shellcheck disable=SC2086
$CC $FLAGS "$@" -I"$V/vendor/libdeflate" -c "$V/pas/ppaldfc.c" -o "$OUT/ppaldfc.o"
ZF=; case "$CC $*" in *-m32*|*i686*|*i386*|*i586*) ZF="-msse2 -mfpmath=sse" ;; esac
# shellcheck disable=SC2086
$CC $FLAGS "$@" $ZF -I"$V/vendor/zopfli" -c "$V/pas/ppazopc.c" -o "$OUT/ppazopc.o"
