#!/bin/sh
# libpza: PZA as a shared library (pza.h) and 7-Zip codec plugin, from
# pzalib.pas (with pas/pzafilter.pas) and the 7-Zip side (pza7z.c), all
# position-independent. From PZA's pas/lib/build.sh.
#
#   pas/lib/build.sh <out dir>     -> <out dir>/pza.so (pza.dll, pza.dylib)
#
# FPC picks the FreePascal compiler and its target options (fpc by default:
# "fpc -Twin64 -Px86_64" cross-compiles), CC the C compiler for the same
# target.
set -eu
OUT=${1:?usage: build.sh <out dir>}
# a folder's absolute path; on Windows (MSYS, Git Bash) in Windows' form,
# since FreePascal gets it glued to an option (-Fu...), which MSYS does not
# translate
apath() {
  p=$(cd "$1" && pwd)
  case "$(uname -s)" in MINGW*|MSYS*|CYGWIN*) p=$(echo "$p" | sed -E 's|^/([A-Za-z])/|\1:/|') ;; esac
  echo "$p"
}
HERE=$(apath "$(dirname "$0")"); PAS=$(dirname "$HERE")
FPC=${FPC:-fpc}
CC=${CC:-cc}
# a compiler given by its full path (MSYS2's on Windows) needs its folder on PATH
case $CC in /*) PATH=$(dirname "$CC"):$PATH; export PATH ;; esac
mkdir -p "$OUT/c" "$OUT/u"
OUT=$(apath "$OUT")
# Windows: a native build (MSYS, Git Bash: by uname, as .github/test.sh)
# or a cross one
WIN=; case "$(uname -s)" in MINGW*|MSYS*|CYGWIN*) WIN=1 ;; esac
case "$CC $FPC" in *mingw*|*-Twin*) WIN=1 ;; esac
if [ -n "$WIN" ]; then PIC=; EXT=dll; else PIC=-fPIC; EXT=so; fi
# macOS: the install name is @rpath/pza.dylib, not the path it was built
# at, so that a program linked against it finds it by its own rpath
LDN=
if [ -z "$WIN" ] && [ "$(uname -s)" = Darwin ]; then EXT=dylib; LDN="-k-install_name -k@rpath/pza.dylib"; fi
FLAGS="-O3 -fwrapv -ffp-contract=off -fno-stack-protector"
# no memset or memcpy calls: the DLL has no C runtime
if $CC --version 2>/dev/null | grep -qi clang; then
  FLAGS="$FLAGS -fno-builtin"
else
  FLAGS="$FLAGS -fno-tree-loop-distribute-patterns"
fi
# 32-bit x86: any 686
case "$CC $($CC -dumpmachine 2>/dev/null)" in
  *-m32*|*i686*|*i386*|*i586*) FLAGS="$FLAGS -march=i686" ;;
esac
# shellcheck disable=SC2086
for f in pza7z; do
  $CC $FLAGS $PIC -c "$HERE/$f.c" -o "$OUT/c/$f.o"
done
# the deflate search and engine (pas/build_c.sh), with the same options
A=; case "$CC $($CC -dumpmachine 2>/dev/null)" in *-m32*|*i686*|*i386*|*i586*) A="-march=i686" ;; esac
# shellcheck disable=SC2086
sh "$PAS/build_c.sh" "$OUT/c" $PIC $A
# shellcheck disable=SC2086
sh "$PAS/build_imgc.sh" "$OUT/c" $PIC $A
VP=$(dirname "$PAS")/vendor/ppa/pas; VJ=$(dirname "$PAS")/vendor/pja/pas
CG=; [ -n "$PIC" ] && CG=-Cg
echo "units from $PAS, objects in $OUT/c"
# MSYS would take "-Fud:/..." for a list of paths (the colon) and rewrite
# it: no conversion for FreePascal's arguments
# shellcheck disable=SC2086
MSYS_NO_PATHCONV=1 MSYS2_ARG_CONV_EXCL='*' $FPC -B -O3 -dPZA_FAST -dPPA_FAST -dPJA_FAST $CG $LDN -Fu"$PAS" -Fi"$PAS" -Fu"$VP" -Fi"$VP" -Fu"$VJ" -Fi"$VJ" -Fo"$OUT/c" -FU"$OUT/u" -o"$OUT/pza.$EXT" "$HERE/pzalib.pas" \
  > "$OUT/fpc.log" 2>&1 || { cat "$OUT/fpc.log"; exit 1; }
echo "$OUT/pza.$EXT"
