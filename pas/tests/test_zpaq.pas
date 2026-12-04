{ The port of libzpaq's model against libzpaq: compress a file with a
  compiled ZPAQL header into a zpaq block (to compare with what libzpaq
  writes), and decompress it back.
    test_zpaq c HEADER IN OUT     compress (HEADER: a file, or a model's
                                  name: m4b4binary ... m5b6text)
    test_zpaq d IN OUT            decompress
    test_zpaq golden FILE DIR     each line of FILE, "blake3-128 model sample":
                                  the block of DIR/sample with that model
                                  must hash so (libzpaq's), and come back
    test_zpaq hash FILE           the BLAKE3-128 of a file (to write FILE) }
program test_zpaq;
{$I pza.inc}
uses SysUtils, Classes, pzazpaq, pzablake3;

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

function Hex(const b: TBytes): string;
var h: THash16; i: Integer;
begin
  h := Blake3_128(b);
  Result := '';
  for i := 0 to 15 do Result := Result + LowerCase(IntToHex(h[i], 2));
end;

function Header(const s: string): TBytes;
begin
  Result := ZpaqConfigByName(s);
  if Result = nil then Result := ReadFile(s);
end;

procedure Golden(const list, dir: string);
var sl, parts: TStringList; i, ok, pass: Integer; blk, data: TBytes;
begin
  sl := TStringList.Create; parts := TStringList.Create;
  try
    sl.LoadFromFile(list);
    ok := 0;
    { the written-out predictor (pzazpaqspec.inc), then the generic one }
    for pass := 0 to 1 do begin
    ZpaqGenericOnly := pass = 1;
    for i := 0 to sl.Count - 1 do begin
      if Trim(sl[i]) = '' then Continue;
      parts.DelimitedText := sl[i];
      data := ReadFile(IncludeTrailingPathDelimiter(dir) + parts[2]);
      blk := ZpaqCompress(Header(parts[1]), data);
      if Hex(blk) <> parts[0] then begin
        Writeln('FAIL: ', parts[1], ' on ', parts[2], ': not libzpaq''s block (generic: ', ZpaqGenericOnly, ')');
        Halt(1);
      end;
      if Hex(ZpaqDecompress(blk, Length(data))) <> Hex(data) then begin
        Writeln('FAIL: ', parts[1], ' on ', parts[2], ': does not come back (generic: ', ZpaqGenericOnly, ')');
        Halt(1);
      end;
      Inc(ok);
    end;
    end;
    ZpaqGenericOnly := False;
    Writeln('zpaq: ', ok div 2, ' blocks the same as libzpaq''s, written-out and generic, every one back');
  finally sl.Free; parts.Free; end;
end;

begin
  if (ParamCount = 4) and (ParamStr(1) = 'c') then
    WriteFile(ParamStr(4), ZpaqCompress(Header(ParamStr(2)), ReadFile(ParamStr(3))))
  else if (ParamCount = 3) and (ParamStr(1) = 'golden') then
    Golden(ParamStr(2), ParamStr(3))
  else if (ParamCount = 2) and (ParamStr(1) = 'hash') then
    Writeln(Hex(ReadFile(ParamStr(2))))
  else if (ParamCount = 3) and (ParamStr(1) = 'd') then
    WriteFile(ParamStr(3), ZpaqDecompress(ReadFile(ParamStr(2)), High(SizeInt)))
  else begin
    Writeln('usage: test_zpaq c HEADER IN OUT | d IN OUT');
    Halt(2);
  end;
end.
