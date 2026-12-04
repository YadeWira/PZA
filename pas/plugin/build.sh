#!/bin/bash
# PZA as a zpaq-std plugin (pza_zpaqstd.pas): the .so of this platform
# (Linux; on macOS a .dylib named pza.so), and on Linux, with the MinGW-w64
# cross compilers, the 64-bit .dll (fpc -Twin64 -Px86_64,
# x86_64-w64-mingw32-gcc) and, with FPCW32 (an i386-win32 FreePascal: a
# script that runs ppc386 -Twin32 with its units) and i686-w64-mingw32-gcc,
# the 32-bit .dll. As PPA's pas/plugin/build.sh.
#
#   pas/plugin/build.sh <out dir>   -> <out dir>/pza.so [pza.dll pza32.dll]
#
# zpaq-std looks for codecs/pza.so (or codecs\pza.dll) next to its binary.
# WIN=0 skips the .dll files; FPCW32= (empty) skips the 32-bit one.
set -euo pipefail
FPC=${FPC:-fpc}
PAS=$(cd "$(dirname "$0")/.." && pwd); OUT=${1:?usage: build.sh <out dir>}
ROOT=$(cd "$PAS/.." && pwd)
W32DEF=/mnt/IA_LAB/agentes/pza/fpc-i386/fpcw32
[ -x "$W32DEF" ] || W32DEF=
FPCW32=${FPCW32-$W32DEF}
WIN=${WIN:-1}
mkdir -p "$OUT"; OUT=$(realpath "$OUT"); B=$OUT/build
rm -rf "$B"; mkdir -p "$B/lin" "$B/win" "$B/w32"
SRC=$PAS/plugin/pza_zpaqstd.pas
UNITS=(-Fu"$PAS" -Fi"$PAS" -Fu"$PAS/plugin" -Fi"$PAS/plugin" -Fu"$ROOT/vendor/ppa/pas" -Fi"$ROOT/vendor/ppa/pas")
# the commit the plugin's info card names (codecinfoex in zpaq-std)
export PZA_COMMIT=${PZA_COMMIT:-$(git -C "$ROOT" describe --always --dirty --abbrev=7 2>/dev/null || true)}
run() { "$@" > "$B/fpc.log" 2>&1 || { cat "$B/fpc.log"; exit 1; }; }
# -Cg: position-independent code, needed by a shared library (and -fPIC for its C)
run sh "$PAS/build_c.sh" "$B/lin/c" -fPIC
run $FPC -O3 -dPZA_FAST -dPPA_FAST -Cg "${UNITS[@]}" -Fo"$B/lin/c" -FU"$B/lin" -o"$B/lin/pza.so" "$SRC"
cp "$B/lin/pza.so" "$OUT/pza.so"
if [ "$WIN" = 1 ] && [ "$(uname -s)" = Linux ] && command -v x86_64-w64-mingw32-gcc > /dev/null; then
  CC=x86_64-w64-mingw32-gcc run sh "$PAS/build_c.sh" "$B/win/c"
  run $FPC -Twin64 -Px86_64 -O3 -dPZA_FAST -dPPA_FAST "${UNITS[@]}" -Fo"$B/win/c" -FU"$B/win" -o"$OUT/pza.dll" "$SRC"
  if [ -n "$FPCW32" ]; then
    CC=i686-w64-mingw32-gcc run sh "$PAS/build_c.sh" "$B/w32/c"
    run "$FPCW32" -O3 -dPZA_FAST -dPPA_FAST "${UNITS[@]}" -Fo"$B/w32/c" -FU"$B/w32" -o"$OUT/pza32.dll" "$SRC"
  fi
fi
ls -l "$OUT"/pza*
