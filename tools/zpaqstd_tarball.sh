#!/bin/bash
# The tarball zpaq-std vendors: the sources PZA's zpaq-std plugin (codec
# pza1) is built from, at a commit, with VENDOR.md (pas/plugin/VENDOR.md,
# the commit, the tag and the decoder's size filled in), VERSION.txt and
# SHA256SUMS of every file. As PMPA's tools/zpaqstd_tarball.sh.
#
#   tools/zpaqstd_tarball.sh <out dir> [commit-ish]   -> <out dir>/pza-<tag or commit>-zpaqstd.tar.gz (+ .sha256)
set -euo pipefail
OUT=${1:?usage: zpaqstd_tarball.sh <out dir> [commit-ish]}
REV=${2:-HEAD}
mkdir -p "$OUT"; OUT=$(cd "$OUT" && pwd)
cd "$(dirname "$0")/.."
C=$(git rev-parse --short=7 "$REV^{commit}")
TAG=$(git describe --tags --exact-match "$C" 2>/dev/null || true)
NAME=pza-${TAG:-$C}-zpaqstd
W=$(mktemp -d)
trap 'rm -rf "$W"' EXIT
mkdir -p "$W/$NAME"
# PZA's units (not the command's, libpza's or the tests'), the plugin and
# its ZPAQL sources, and the vendored PPA engine without its golden streams
# nor PPA's PNG codec (the images are the command's and libpza's),
# and of PJA's units the one for a host with no memory left
# shellcheck disable=SC2046
git archive "$C" LICENSE NOTICE pas/plugin vendor/ppa vendor/pja/LICENSE vendor/pja/pas/pjareserve.pas \
  $(git ls-tree --name-only "$C" pas/ | grep -E '\.(pas|inc|c|h)$|build_c\.sh$' | grep -v pzaimage) | tar -x -C "$W/$NAME" --exclude='vendor/ppa/tests' $(printf -- '--exclude=vendor/ppa/pas/%s ' ppacodec.pas ppapng.pas 'ppapix*' 'ppamodel*' 'ppafast*' 'ppastatic*' ppastage.pas ppacpu.pas)
# nor what their notes say of the images
sed -i '/^Image codecs$/,/^ZPAQL compiler$/{/^ZPAQL compiler$/!d}' "$W/$NAME/NOTICE"
sed -i -e '/^- `pas\/` too: ppacodec/,/^- `vendor\/libdeflate`/{/^- `vendor\/libdeflate`/!d}' \
  -e 's/: the deflate engine and the PNG codec, vendored/: the deflate engine, vendored/' "$W/$NAME/vendor/ppa/VENDOR.md"
PCOMP=$(git show "$C:pas/plugin/pza1zpaql.inc" | sed -n 's/.*PZA1_ZPAQL_PCOMP_BYTES = \([0-9]*\);.*/\1/p')
sed -e "s/@COMMIT@/$C/g" -e "s/@TAG@/${TAG:+ (tag \`$TAG\`)}/" -e "s/@PCOMP@/${PCOMP:-?}/" \
  "$W/$NAME/pas/plugin/VENDOR.md" > "$W/$NAME/VENDOR.md"
rm "$W/$NAME/pas/plugin/VENDOR.md"
V=$(git show "$C:pas/pzasysinfo.pas" | sed -n "s/.*PZA_VERSION = '\([^']*\)'.*/\1/p")
[ -n "$V" ]
cat > "$W/$NAME/VERSION.txt" <<END
PZA $V (${TAG:+tag $TAG, }commit $C), https://github.com/YadeWira/PZA,
made by tools/zpaqstd_tarball.sh (SHA256SUMS lists each file).
One codec, pza1, experimental: gzip, zip and zlib files with deflate
streams of zlib's parameters. See VENDOR.md.
END
(cd "$W/$NAME" && find . -type f ! -name SHA256SUMS -print0 | sort -z | xargs -0 sha256sum | sed 's|  \./|  |' > SHA256SUMS)
tar --owner=0 --group=0 --sort=name -czf "$OUT/$NAME.tar.gz" -C "$W" "$NAME"
(cd "$OUT" && sha256sum "$NAME.tar.gz" > "$NAME.tar.gz.sha256" && cat "$NAME.tar.gz.sha256")
