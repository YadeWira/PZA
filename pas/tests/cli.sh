#!/bin/bash
# The command line: exit codes, naming, refusals, --json, t, list, info,
# selftest, report, -n, --clean-temps. Exit 1 at the first failure.
set -u
HERE=$(cd "$(dirname "$0")/../.." && pwd)
PZA=${PZA:-$HERE/build/pza}
W=$(mktemp -d)
trap 'rm -rf "$W"' EXIT
cd "$W"
n=0
ok()   { n=$((n + 1)); echo "ok   $1"; }
fail() { echo "FAIL $1"; exit 1; }
rc()   { "$@" > out.txt 2> err.txt; echo $?; }
expect() { local want=$1 what=$2; shift 2; local got; got=$(rc "$@"); [ "$got" = "$want" ] && ok "$what (exit $want)" || { cat err.txt; fail "$what: exit $got, want $want"; }; }

cp "$HERE/tests/samples/text6.gz" a.gz
cp "$HERE/tests/samples/mixed.zip" b.zip
: > c.bin

expect 0 "a two files"             "$PZA" a a.gz b.zip
[ -f a.gz.pza ] && [ -f b.zip.pza ] && ok "outputs named FILE.pza" || fail "outputs"
expect 1 "a refuses an existing output" "$PZA" a a.gz
expect 0 "a -f replaces it"        "$PZA" a -f a.gz
expect 0 "a takes an empty file"    "$PZA" a c.bin
expect 2 "unknown command"         "$PZA" zz a.gz
expect 2 "unknown option"          "$PZA" a --zz a.gz
expect 2 "--cpu=avx2 refused"      "$PZA" a --cpu=avx2 a.gz
expect 0 "t"                       "$PZA" t a.gz.pza b.zip.pza
expect 0 "list"                    "$PZA" list a.gz.pza
expect 0 "info on a file and its .pza"    "$PZA" info a.gz a.gz.pza
expect 0 "x -o"                    "$PZA" x a.gz.pza -o back.gz
cmp -s a.gz back.gz && ok "x gives the original" || fail "x output differs"
expect 0 "a --fast"                  "$PZA" a --fast b.zip -o fast.pza
expect 0 "x of a --fast .pza"        "$PZA" x fast.pza -o fast.zip
cmp -s b.zip fast.zip && ok "--fast gives the original back" || fail "--fast output differs"
expect 2 "--fast is for a"           "$PZA" x --fast fast.pza -o fast2.zip
expect 0 "a --best"                  "$PZA" a --best b.zip -o best.pza
cmp -s best.pza b.zip.pza && ok "--best: the same .pza below 16 MiB" || fail "--best differs below 16 MiB"
expect 2 "--best is for a"           "$PZA" t --best best.pza
expect 2 "--fast and --best"         "$PZA" a --fast --best b.zip -o fb.pza
cp "$HERE/tests/samples/plain.txt" p.txt
expect 0 "a of a file with no stream" "$PZA" a p.txt
[ "$(wc -c < p.txt.pza)" -lt "$(wc -c < p.txt)" ] && ok "a file with no stream still coded smaller" || fail "no-stream file not coded"
expect 0 "its x"                     "$PZA" x p.txt.pza -o p2.txt
cmp -s p.txt p2.txt && ok "it comes back" || fail "no-stream file differs"
# zlib-ng's stream (PPA's golden one): a recipe of version 7, a few bytes
cp "$HERE/vendor/ppa/tests/recipes/mixed-zngk2-L5-pyone.zlib" zng.zlib
"$PZA" info --json zng.zlib | grep -q '"streams":1,' && ok "zlib-ng's stream taken" || fail "zlib-ng's stream"
expect 0 "its a"                     "$PZA" a zng.zlib
expect 0 "its x"                     "$PZA" x zng.zlib.pza -o zng2.zlib
cmp -s zng.zlib zng2.zlib && ok "it comes back" || fail "zng.zlib differs"
# a first local header whose sizes do not fit (as Krita writes): the
# scan goes on, and the zip's 4 streams are taken all the same
python3 -c 'import struct,sys; a=bytearray(open("b.zip","rb").read()); a[18:22]=struct.pack("<I",0x7fffffff); open("bad.zip","wb").write(a)'
"$PZA" info --json bad.zip | grep -q '"streams":4,' && ok "a bad local header: the 4 streams taken" || fail "bad local header"
expect 0 "its a"                     "$PZA" a bad.zip
expect 0 "its x"                     "$PZA" x bad.zip.pza -o bad2.zip
cmp -s bad.zip bad2.zip && ok "it comes back" || fail "bad.zip differs"
expect 1 "x refuses an existing output" "$PZA" x a.gz.pza -o back.gz
head -c 300 a.gz.pza > bad.pza
expect 1 "x of a truncated .pza"   "$PZA" x bad.pza -o bad.gz
[ ! -e bad.gz ] && ok "nothing written for it" || fail "bad.gz written"
expect 1 "t of a truncated .pza"   "$PZA" t bad.pza
"$PZA" t --json a.gz.pza b.zip.pza > j.txt && python3 -c 'import json,sys; [json.loads(l) for l in open("j.txt")]' \
  && ok "--json lines parse" || fail "--json"
expect 0 "-n writes nothing"       "$PZA" a -n -o dry.pza a.gz
[ ! -e dry.pza ] && ok "no dry.pza" || fail "dry run wrote"
expect 0 "selftest"                "$PZA" selftest
expect 0 "report without a file"   "$PZA" report
expect 2 "report --with-file without a file" "$PZA" report --with-file
touch .pza-tmp-99999-1
python3 -c 'import os,time; t=time.time()-7200; os.utime(".pza-tmp-99999-1",(t,t))'
expect 0 "--clean-temps"           "$PZA" a -f --clean-temps a.gz
[ ! -e .pza-tmp-99999-1 ] && ok "old temporary deleted" || fail "temporary left"
# an input is never written over, -f or not, by its name or by another
mkdir own; cp b.zip own/in.zip; cp b.zip.pza own/in.pza
kept() { grep -q "$1" err.txt && cmp -s b.zip own/in.zip && cmp -s b.zip.pza own/in.pza && ok "refused, and the input kept" || { cat err.txt; fail "input changed or another message"; }; }
own() { expect 1 "$@"; kept 'is the input itself'; }
own "a -f over its input"          "$PZA" a -f own/in.zip -o own/in.zip
own "a over its input"             "$PZA" a own/in.zip -o own/../own/in.zip
own "a -n -f over its input"       "$PZA" a -n -f own/in.zip -o own/in.zip
own "x -f over its input"          "$PZA" x -f own/in.pza -o own/in.pza
expect 1 "report over its input"   "$PZA" report own/in.zip -o own/in.zip
kept 'own/in.zip'
ln own/in.zip own/hard.zip
own "a -f over a hard link of it"  "$PZA" a -f own/in.zip -o own/hard.zip
case "$(uname -s)" in
  MINGW*|MSYS*|CYGWIN*) ;;
  *)
    ln -s in.zip own/soft.zip; ln -s own alias
    own "a -f over a symbolic link of it" "$PZA" a -f own/in.zip -o own/soft.zip
    own "a -f from a link over the file"  "$PZA" a -f own/soft.zip -o own/in.zip
    own "x -f through a linked directory" "$PZA" x -f own/in.pza -o alias/in.pza
    # another job's input, through the linked directory
    cp b.zip own/two; cp b.zip.pza own/two.pza
    expect 1 "a -f over another input" "$PZA" a -f own/two own/two.pza --output-dir=alias
    kept 'also an input of this run'
    cmp -s b.zip.pza own/two.pza && ok "the other input kept" || fail "the other input changed" ;;
esac
expect 0 "a -f still replaces an output" "$PZA" a -f own/in.zip -o own/out.pza
expect 0 "a -f replaces it again"  "$PZA" a -f own/in.zip -o own/out.pza
expect 0 "--version"               "$PZA" --version
echo "$n checks passed"
