#!/bin/sh
# The C part of the images' codecs (pzaimage): PPA's pixel models and PJA's
# version 7 model, with each project's own flags, into objects FreePascal
# finds through -Fo<dir>. Apart from build_c.sh: the zpaq-std plugin has no
# images.
#
#   pas/build_imgc.sh <out dir> [extra C flags]
#
# CC picks the compiler (cc by default).
set -eu
OUT=${1:?usage: build_imgc.sh <out dir> [extra C flags]}
shift
HERE=$(cd "$(dirname "$0")" && pwd)
V=$HERE/../vendor
CC=${CC:-cc}
FLAGS="-O3 -fwrapv -ffp-contract=off -fno-stack-protector"
if $CC --version 2>/dev/null | grep -qi clang; then
  FLAGS="$FLAGS -fno-builtin"
else
  FLAGS="$FLAGS -fno-tree-loop-distribute-patterns"
fi
J=; case "$CC $* $($CC -dumpmachine 2>/dev/null)" in
  *-m32*|*i686*|*i386*|*i586*) J="-march=i686"; case " $* " in *" -fPIC "*) ;; *) FLAGS="$FLAGS -fno-pic" ;; esac ;;
esac
mkdir -p "$OUT"
pids=
for f in ppa/pas/ppapixc ppa/pas/ppamodelc ppa/pas/ppafastc ppa/pas/ppastaticc pja/pas/pjav7c pja/pas/pjasysc pja/pas/b3chunks; do
  case $f in pja/*) X=$J ;; *) X= ;; esac
  # shellcheck disable=SC2086
  $CC $FLAGS $X "$@" -c "$V/$f.c" -o "$OUT/$(basename $f).o" &
  pids="$pids $!"
done
bad=0
for p in $pids; do wait "$p" || bad=1; done
exit $bad
