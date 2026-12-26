{ The .pza container (pzaformat) and the checks around it (pzapack):
  round trips of edge-case inputs, and every kind of damage refused. }
program test_format;

{$I pza.inc}

uses {$ifdef UNIX} cthreads, {$endif} Classes, SysUtils, pzablake3, pzacodec, pzazpaq, pzaformat, pzapack, pzalimits;

var failures: Integer = 0;

procedure Check(ok: Boolean; const what: string);
begin
  if not ok then begin Inc(failures); Writeln('FAIL: ', what); end;
end;

function Same(const a, b: TBytes): Boolean;
begin
  Result := (Length(a) = Length(b)) and ((Length(a) = 0) or CompareMem(@a[0], @b[0], Length(a)));
end;

{ n pseudo-random bytes (a plain LCG, kept below 2^32 by hand: $Q+ is on) }
function Bytes(n: Integer; seed: QWord): TBytes;
var i: Integer;
begin
  SetLength(Result, n);
  for i := 0 to n - 1 do begin
    seed := (seed * 1103515245 + 12345) and $FFFFFFFF;
    Result[i] := Byte((seed shr 16) and $FF);
  end;
end;

procedure RoundTrip(const a: TBytes; const what: string);
var c, back: TBytes; r: TPackResult; h: THash16;
begin
  r := Pack(a, c, True);
  Check(r.Ok, what + ': pack');
  Check(Length(c) = PZA_HEADER + Length(a), what + ': stored size');
  r := Unpack(c, QWord(Length(a)), back, h);
  Check(r.Ok, what + ': unpack');
  Check(Same(back, a), what + ': same bytes');
  Check(Same(PdaDecode(c), a), what + ': PdaDecode');
end;

procedure Damaged;
var a, c, d, back: TBytes; r: TPackResult; h: THash16;
begin
  a := Bytes(1000, 7);
  Pack(a, c, True);
  { a flipped payload byte: the hash catches it }
  d := Copy(c); d[PZA_HEADER + 500] := d[PZA_HEADER + 500] xor 1;
  r := Unpack(d, 1 shl 20, back, h);
  Check(r.err = ukHashMismatch, 'flipped payload byte: hash mismatch');
  { a truncated file: the size catches it }
  d := Copy(c, 0, Length(c) - 1);
  r := Unpack(d, 1 shl 20, back, h);
  Check(r.err = ukSizeMismatch, 'truncated: size mismatch');
  { a declared size above the cap: refused before decoding }
  r := Unpack(c, 999, back, h);
  Check(r.err = ukTooLarge, 'above --max-output: refused');
  { an unknown format, unknown flags, a coded payload, a foreign file }
  d := Copy(c); d[4] := PZA_FORMAT + 1;
  Check(Unpack(d, 1 shl 20, back, h).err = ukFormat, 'unknown format');
  d := Copy(c); d[5] := d[5] or 2;
  Check(Unpack(d, 1 shl 20, back, h).err = ukFormat, 'unknown flags');
  d := Copy(c); d[5] := 0;
  Check(not Unpack(d, 1 shl 20, back, h).Ok, 'coded payload: not read by this version');
  d := Copy(c); d[0] := Ord('X');
  Check(Unpack(d, 1 shl 20, back, h).err = ukFormat, 'foreign magic');
  Check(Unpack(Copy(c, 0, 10), 1 shl 20, back, h).err = ukFormat, 'shorter than a header');
end;

function ReadFile(const f: string): TBytes;
var s: TFileStream;
begin
  s := TFileStream.Create(f, fmOpenRead or fmShareDenyNone);
  try
    SetLength(Result, s.Size);
    if s.Size > 0 then s.ReadBuffer(Result[0], s.Size);
  finally
    s.Free;
  end;
end;

procedure WriteFile(const f: string; const b: TBytes);
var s: TFileStream;
begin
  s := TFileStream.Create(f, fmCreate);
  try
    if Length(b) > 0 then s.WriteBuffer(b[0], Length(b));
  finally
    s.Free;
  end;
end;

{ A file's data cut into 3 blocks (MODEL_ZPAQ_BLOCKS): the same payload
  on 1 and 3 threads, back on 1 to 4, damage refused. outName: where the
  payload goes (CI hashes it). }
procedure Blocks(const f, outName: string);
var a, p1, p3, back, d: TBytes; st: TCodecStats; segs: TCodecSegs; i, k, tab: SizeInt; ok: Boolean;
begin
  a := ReadFile(f);
  { a third of the file's data (its raw bytes and what its streams hold) }
  CodecSegments(a, segs, st);
  CodecBlock := SizeInt(st.RawBytes + st.PlainBytes) div 3 + 1;
  CodecThreads := 1;
  Check(CodecEncode(a, p1, st, ZLEVEL_FAST), 'blocks: encode');
  CodecThreads := 3;
  Check(CodecEncode(a, p3, st, ZLEVEL_FAST), 'blocks: encode on 3 threads');
  Check(Same(p1, p3), 'blocks: the same payload on 1 and 3 threads');
  Check((Length(p1) > 1) and (p1[1] = MODEL_ZPAQ_BLOCKS), 'blocks: the model is MODEL_ZPAQ_BLOCKS');
  for i := 1 to 4 do begin
    CodecThreads := i;
    back := CodecDecode(p1, Length(a));
    Check(Same(back, a), 'blocks: back on ' + IntToStr(i) + ' thread(s)');
  end;
  { damage: ECodec or other bytes, never a crash. The block table is
    just before the blocks: the first block starts with 'zPQ' }
  CodecThreads := 3;
  tab := 2;
  while (tab + 2 < Length(p1)) and not ((p1[tab] = Ord('z')) and (p1[tab + 1] = Ord('P')) and (p1[tab + 2] = Ord('Q'))) do
    Inc(tab);
  Check(tab + 2 < Length(p1), 'blocks: the first block found');
  { cut short: in the table, in each block, one byte short }
  for k := 0 to 5 do begin
    case k of
      0: i := tab - 3;
      1: i := tab - 1;
      2: i := tab + 10;
      3: i := tab + (Length(p1) - tab) div 2;
      4: i := Length(p1) - 5;
    else i := Length(p1) - 1;
    end;
    d := Copy(p1, 0, i);
    ok := False;
    try CodecDecode(d, Length(a)); except on ECodec do ok := True; end;
    Check(ok, 'blocks: cut at ' + IntToStr(i) + ' refused');
  end;
  { each byte of the table (and the 8 before it) flipped }
  for i := tab - 16 to tab - 1 do begin
    if i < 2 then Continue;
    for k := 0 to 1 do begin
      d := Copy(p1);
      if k = 0 then d[i] := d[i] xor $01 else d[i] := d[i] xor $80;
      ok := False;
      try
        back := CodecDecode(d, Length(a));
      except
        on ECodec do ok := True;
      end;
      Check(ok or not Same(back, a), 'blocks: byte ' + IntToStr(i) + ' flipped, nothing said');
    end;
  end;
  { ZLEVEL_BEST: blocks 4 times as large, here the whole file in one;
    MODEL_ZPAQ, back }
  CodecThreads := 2;
  Check(CodecEncode(a, p3, st, ZLEVEL_BEST), 'best: encode');
  Check((Length(p3) > 1) and (p3[1] = MODEL_ZPAQ), 'best: one block');
  Check(Same(CodecDecode(p3, Length(a)), a), 'best: back');
  CodecBlock := ZPAQ_BLOCK;
  CodecThreads := 1;
  if outName <> '' then WriteFile(outName, p1);
end;

{ A payload whose streams hold more than CodecKeep allows: refused before
  anything is decoded; with anyData it is read (and here is damaged) }
procedure Limit;
const
  { codec version 1, one zpaq block, one deflate segment: 2^30 bytes held,
    2,000,000 of stream, a recipe of 2 bytes, no data }
  P: array[0..15] of Byte = (1, 1, 1, 1, $80, $80, $80, $80, $04, $80, $89, $7A, 2, 3, 0, 0);
var d: TBytes; k: Integer; what: string;
begin
  Check(CodecKeep(0) = 256 * 1024 * 1024, 'CodecKeep: 256 MiB');
  Check(CodecKeep(1000) = 256 * 1024 * 1024 + 16000, 'CodecKeep: 16 times the file');
  Check(CodecKeep(High(QWord)) = High(LongInt), 'CodecKeep: 2 GiB at most');
  SetLength(d, Length(P));
  Move(P[0], d[0], Length(P));
  for k := 0 to 1 do begin
    what := '';
    try
      CodecDecode(d, 2000000, k = 1);
    except
      on ECodecLimit do what := 'limit';
      on ECodec do what := 'damaged';
    end;
    if k = 0 then Check(what = 'limit', 'too much data: ' + what) else Check(what = 'damaged', 'any data: ' + what);
  end;
end;

begin
  Limit;
  if ParamCount >= 1 then Blocks(ParamStr(1), ParamStr(2));
  RoundTrip(nil, 'empty');
  RoundTrip(Bytes(1, 1), 'one byte');
  RoundTrip(Bytes(65537, 2), '64 KiB + 1');
  Damaged;
  if failures = 0 then Writeln('test_format: ok') else begin
    Writeln('test_format: ', failures, ' failures');
    Halt(1);
  end;
end.
