{ The port of libzpaq's model against libzpaq: compress a file with a
  compiled ZPAQL header into a zpaq block (to compare with what libzpaq
  writes), and decompress it back.
    test_zpaq c HEADER IN OUT     compress
    test_zpaq d IN OUT            decompress }
program test_zpaq;
{$I pza.inc}
uses SysUtils, Classes, pzazpaq;

function ReadFile(const f: string): TBytes;
var s: TFileStream;
begin
  s := TFileStream.Create(f, fmOpenRead or fmShareDenyNone);
  try
    Result := nil; SetLength(Result, s.Size);
    if s.Size > 0 then s.ReadBuffer(Result[0], s.Size);
  finally s.Free; end;
end;

procedure WriteFile(const f: string; const b: TBytes);
var s: TFileStream;
begin
  s := TFileStream.Create(f, fmCreate);
  try
    if Length(b) > 0 then s.WriteBuffer(b[0], Length(b));
  finally s.Free; end;
end;

begin
  if (ParamCount = 4) and (ParamStr(1) = 'c') then
    WriteFile(ParamStr(4), ZpaqCompress(ReadFile(ParamStr(2)), ReadFile(ParamStr(3))))
  else if (ParamCount = 3) and (ParamStr(1) = 'd') then
    WriteFile(ParamStr(3), ZpaqDecompress(ReadFile(ParamStr(2)), High(SizeInt)))
  else begin
    Writeln('usage: test_zpaq c HEADER IN OUT | d IN OUT');
    Halt(2);
  end;
end.
