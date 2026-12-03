{ For the tests and the measurements: each FILE is one deflate stream
  (bare, or zlib-framed with -z), analyzed by PPA's engine (vendor/ppa):
  the recipe's kind, the bytes it holds, the recipe's size, and whether the
  rebuild gives the stream back (it must: Analyze checks it).
    probe_deflate [-z] FILE... }
program probe_deflate;
{$I ppa.inc}
uses {$ifdef UNIX} cthreads, {$endif} SysUtils, Classes, ppadeflate, ppapreflate;

function ReadFile(const f: string): TBytes;
var s: TFileStream;
begin
  s := TFileStream.Create(f, fmOpenRead or fmShareDenyNone);
  try
    Result := nil; SetLength(Result, s.Size);
    if s.Size > 0 then s.ReadBuffer(Result[0], s.Size);
  finally s.Free; end;
end;

var
  i, first: Integer; framing: TDeflFraming;
  a, plain, back, rb: TBytes; r: TDeflRecipe; st: TDeflStatus; t0: QWord;
const KIND_NAMES: array[0..3] of string = ('zlib', 'zlib-flow', 'encoder', 'corrections');
begin
  framing := dfRaw; first := 1;
  if (ParamCount >= 1) and (ParamStr(1) = '-z') then begin framing := dfZlib; first := 2; end;
  AnalyzeZopMax := 64 * 1024;
  for i := first to ParamCount do begin
    a := ReadFile(ParamStr(i));
    t0 := GetTickCount64;
    st := Analyze(a, framing, SizeInt(1) shl 30, plain, r);
    case st of
      dsNotDeflate: Writeln(ExtractFileName(ParamStr(i)), ': not deflate');
      dsNotTaken: Writeln(ExtractFileName(ParamStr(i)), ': deflate, no recipe');
      dsOk: begin
        rb := RecipeBytes(r);
        if not Rebuild(plain, r, back) or (Length(back) <> Length(a)) or
           ((Length(a) > 0) and not CompareMem(@back[0], @a[0], Length(a))) then
          Writeln(ExtractFileName(ParamStr(i)), ': REBUILD DIFFERS')
        else
          Writeln(Format('%s: kind %d (%s) enc %d, %d -> %d bytes, recipe %d bytes (v%d), %d ms',
            [ExtractFileName(ParamStr(i)), r.kind, KIND_NAMES[r.kind], r.encoder, Length(a), Length(plain),
             Length(rb), RecipeVersion(r), GetTickCount64 - t0]));
      end;
    end;
  end;
end.
