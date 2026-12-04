{ A file -> its segments and the coded payload, and back.

  A file is cut into segments, in order: bytes kept as they are (a gzip
  header and trailer, a zip's local headers, data descriptors and central
  directory, anything not understood), and deflate streams, each kept as
  the bytes it holds and the recipe that writes it again bit for bit
  (pzadefl, over PPA's engine). The containers are only read to find where
  streams start: a candidate becomes a stream only when its recipe gives it
  back exactly, so a container read wrong costs ratio, never bytes.

  Found today:
    - gzip: every member, one after another (RFC 1952: FEXTRA, FNAME,
      FCOMMENT, FHCRC);
    - zip: the local headers from the start of the file, entries of method
      8 (deflate), with or without a data descriptor, zip64 sizes;
    - a zlib stream at the start of the file (a bare .zlib, a git object).

  The payload (codec version 1):
    byte     codec version (CODEC_VERSION)
    byte     model of the data: MODEL_NONE, the data as they are;
             MODEL_ZPAQ, one zpaq block of them (pzazpaq: libzpaq's
             model, zpaq-std's -m4 or -m5)
    varint   number of segments
    per segment:
      byte   type: SEG_RAW, SEG_DEFLATE
      varint SEG_RAW: its length; SEG_DEFLATE: the length of the bytes it
             holds, the length of the stream (checked on rebuild), the
             length of its recipe, then the recipe
    the data: the raw segments' bytes, one after another, then the
    deflate segments' bytes (what they inflate to), one after another;
    through the model
  Varints: 7 bits a byte, low first, at most 9 bytes (63 bits).
  The types 2 to 255 are reserved: a file inside a stream given to a
  sibling (a JPEG to PJA, a PNG to PPA), and other compressions. }
unit pzacodec;

{$I pza.inc}
{$ifopt R-}{$fatal pzacodec: range checks ($R+) are mandatory}{$endif}
{$ifopt Q-}{$fatal pzacodec: overflow checks ($Q+) are mandatory}{$endif}

interface

uses SysUtils, pzadefl, pzazpaq;

const
  CODEC_VERSION = 1;
  MODEL_NONE = 0;
  MODEL_ZPAQ = 1;
  SEG_RAW = 0;
  SEG_DEFLATE = 1;
  { the most bytes one stream may inflate to }
  MAX_PLAIN = SizeInt(1) shl 30;

type
  { what the coder saw }
  TCodecStats = record
    Streams: SizeInt;            { deflate streams taken }
    Refused: SizeInt;            { candidates that were not taken }
    StreamBytes: QWord;          { their compressed size }
    PlainBytes: QWord;           { what they inflate to }
    RecipeBytes: QWord;
    RawBytes: QWord;             { kept as they are }
  end;

  ECodec = class(Exception);

  { a segment of a file: SEG_RAW, the bytes a[pos .. pos+len); SEG_DEFLATE,
    the stream there, the bytes it holds and its recipe (pzadefl) }
  TCodecSeg = record
    kind: Byte;
    pos, len: SizeInt;
    plain, recipe: TBytes;
  end;
  TCodecSegs = array of TCodecSeg;

{ A file's segments, in order, covering it all (the codecs' common part:
  this one's and zpaq-std's pza1). False when no stream was found. }
function CodecSegments(const a: TBytes; out segs: TCodecSegs; out st: TCodecStats): Boolean;

{ The payload for a file; False when no stream was found (the caller
  stores the file). }
function CodecEncode(const a: TBytes; out payload: TBytes; out st: TCodecStats;
  level: Integer = ZLEVEL_STRONG): Boolean;

{ The file a payload gives. cap: the most bytes it may give (the declared
  size). Raises ECodec on a damaged payload, one of a later PZA, or an
  output that would pass cap. }
function CodecDecode(const p: TBytes; cap: QWord): TBytes;

implementation

type
  TSeg = TCodecSeg;

  TBuilder = record
    a: TBytes;
    segs: array of TSeg;
    n: SizeInt;
    rawStart: SizeInt;           { the first byte not in a segment yet }
    defl: TPzaDefl;
    st: TCodecStats;
    procedure Add(const s: TSeg);
    { a[start..start+maxLen) may hold a stream at its start: when taken,
      the bytes before it become a raw segment; the stream's length, or 0 }
    function TryAt(start, maxLen: SizeInt; framing: TStreamFraming): SizeInt;
    procedure Finish;
  end;

procedure TBuilder.Add(const s: TSeg);
begin
  if n = Length(segs) then SetLength(segs, 2 * n + 16);
  segs[n] := s;
  Inc(n);
end;

function TBuilder.TryAt(start, maxLen: SizeInt; framing: TStreamFraming): SizeInt;
var s: TSeg; plain, recipe: TBytes; used: SizeInt;
begin
  Result := 0;
  if (start < rawStart) or (maxLen <= 0) or (start > Length(a) - maxLen) then Exit;
  if not defl.Analyze(a, start, maxLen, framing, plain, recipe, used) then begin
    Inc(st.Refused);
    Exit;
  end;
  if start > rawStart then begin
    s := Default(TSeg);
    s.kind := SEG_RAW; s.pos := rawStart; s.len := start - rawStart;
    Add(s);
    Inc(st.RawBytes, s.len);
  end;
  s := Default(TSeg);
  s.kind := SEG_DEFLATE; s.pos := start; s.len := used;
  s.plain := plain; s.recipe := recipe;
  Add(s);
  Inc(st.Streams);
  Inc(st.StreamBytes, used);
  Inc(st.PlainBytes, Length(plain));
  Inc(st.RecipeBytes, Length(recipe));
  rawStart := start + used;
  Result := used;
end;

procedure TBuilder.Finish;
var s: TSeg;
begin
  if rawStart < Length(a) then begin
    s := Default(TSeg);
    s.kind := SEG_RAW; s.pos := rawStart; s.len := Length(a) - rawStart;
    Add(s);
    Inc(st.RawBytes, s.len);
    rawStart := Length(a);
  end;
end;

function U16(const a: TBytes; p: SizeInt): LongWord; inline;
begin
  Result := a[p] or (LongWord(a[p + 1]) shl 8);
end;

function U32(const a: TBytes; p: SizeInt): LongWord; inline;
begin
  Result := U16(a, p) or (U16(a, p + 2) shl 16);
end;

function U64(const a: TBytes; p: SizeInt): QWord; inline;
begin
  Result := U32(a, p) or (QWord(U32(a, p + 4)) shl 32);
end;

function Sig(const a: TBytes; p: SizeInt; b2, b3: Byte): Boolean; inline;
begin
  Result := (p >= 0) and (p + 4 <= Length(a)) and (a[p] = $50) and (a[p + 1] = $4B) and
            (a[p + 2] = b2) and (a[p + 3] = b3);
end;

{ gzip members from p on: each member's deflate stream }
procedure ScanGzip(var b: TBuilder; p: SizeInt);
var flg: Byte; j, used: SizeInt; len: SizeInt;
begin
  len := Length(b.a);
  while (p + 18 <= len) and (b.a[p] = $1F) and (b.a[p + 1] = $8B) and (b.a[p + 2] = 8) do begin
    flg := b.a[p + 3];
    if (flg and $E0) <> 0 then Exit;
    j := p + 10;
    if (flg and 4) <> 0 then begin
      if j + 2 > len then Exit;
      j := j + 2 + SizeInt(U16(b.a, j));
    end;
    if (flg and 8) <> 0 then begin
      while (j < len) and (b.a[j] <> 0) do Inc(j);
      Inc(j);
    end;
    if (flg and 16) <> 0 then begin
      while (j < len) and (b.a[j] <> 0) do Inc(j);
      Inc(j);
    end;
    if (flg and 2) <> 0 then Inc(j, 2);
    if j >= len then Exit;
    used := b.TryAt(j, len - j, sfRaw);
    if used = 0 then Exit;
    { the trailer (CRC-32, ISIZE) stays raw; the next member after it }
    p := j + used + 8;
  end;
end;

{ zip's local headers from p on }
procedure ScanZip(var b: TBuilder; p: SizeInt);
var flags, method, nl, el, id, sz: LongWord; csize, usize: QWord; d, q, e, used, len, maxLen: SizeInt;
    z64, known: Boolean;
begin
  len := Length(b.a);
  while Sig(b.a, p, 3, 4) and (p + 30 <= len) do begin
    flags := U16(b.a, p + 6);
    method := U16(b.a, p + 8);
    csize := U32(b.a, p + 18);
    usize := U32(b.a, p + 22);
    nl := U16(b.a, p + 26);
    el := U16(b.a, p + 28);
    d := p + 30 + SizeInt(nl) + SizeInt(el);
    if d > len then Exit;
    { zip64: the sizes in the extra field 1, those the header gives as FFFFFFFF }
    z64 := False;
    q := p + 30 + SizeInt(nl); e := d;
    while q + 4 <= e do begin
      id := U16(b.a, q); sz := U16(b.a, q + 2);
      if q + 4 + SizeInt(sz) > e then Break;
      if id = 1 then begin
        z64 := True;
        q := q + 4;
        if (usize = $FFFFFFFF) and (sz >= 8) then begin usize := U64(b.a, q); q := q + 8; sz := sz - 8; end;
        if (csize = $FFFFFFFF) and (sz >= 8) then csize := U64(b.a, q);
        Break;
      end;
      q := q + 4 + SizeInt(sz);
    end;
    { the size is known unless a data descriptor gives it after the data }
    known := ((flags and 8) = 0) or (csize <> 0);
    if known and (csize > QWord(len - d)) then Exit;
    used := 0;
    if (method = 8) and ((flags and 1) = 0) then begin
      if known then maxLen := SizeInt(csize) else maxLen := len - d;
      used := b.TryAt(d, maxLen, sfRaw);
    end;
    if known then e := d + SizeInt(csize)
    else if used > 0 then e := d + used
    else Exit;
    if (flags and 8) <> 0 then begin
      if Sig(b.a, e, 7, 8) then Inc(e, 4);
      if z64 then Inc(e, 20) else Inc(e, 12);
    end;
    p := e;
  end;
end;

function IsZlibHeader(const a: TBytes; p: SizeInt): Boolean;
begin
  Result := (p + 2 <= Length(a)) and ((a[p] and $0F) = 8) and ((a[p] shr 4) <= 7) and
            ((((LongWord(a[p]) shl 8) or a[p + 1]) mod 31) = 0);
end;

{ ---- varints and the payload ---- }

type
  TOut = record
    b: TBytes;
    n: SizeInt;
    procedure Need(k: SizeInt);
    procedure Byte1(v: Byte);
    procedure VarInt(v: QWord);
    procedure Bytes(const s: TBytes; from, count: SizeInt);
  end;

procedure TOut.Need(k: SizeInt);
begin
  if n + k > Length(b) then SetLength(b, 2 * (n + k) + 64);
end;

procedure TOut.Byte1(v: Byte);
begin
  Need(1); b[n] := v; Inc(n);
end;

procedure TOut.VarInt(v: QWord);
begin
  repeat
    if v >= $80 then Byte1(Byte(v and $7F) or $80) else Byte1(Byte(v));
    v := v shr 7;
  until v = 0;
end;

procedure TOut.Bytes(const s: TBytes; from, count: SizeInt);
begin
  if count <= 0 then Exit;
  Need(count);
  Move(s[from], b[n], count);
  Inc(n, count);
end;

function CodecSegments(const a: TBytes; out segs: TCodecSegs; out st: TCodecStats): Boolean;
var bd: TBuilder;
begin
  bd := Default(TBuilder);
  bd.a := a;
  bd.defl := TPzaDefl.Create(MAX_PLAIN);
  try
    if (Length(a) >= 18) and (a[0] = $1F) and (a[1] = $8B) then ScanGzip(bd, 0)
    else if Sig(a, 0, 3, 4) then ScanZip(bd, 0)
    else if IsZlibHeader(a, 0) then bd.TryAt(0, Length(a), sfZlib);
    bd.Finish;
  finally
    bd.defl.Free;
  end;
  st := bd.st;
  segs := Copy(bd.segs, 0, bd.n);
  Result := st.Streams > 0;
end;

function CodecEncode(const a: TBytes; out payload: TBytes; out st: TCodecStats;
  level: Integer): Boolean;
var segs: TCodecSegs; o, dt: TOut; i: SizeInt; blk: TBytes;
begin
  payload := nil;
  if not CodecSegments(a, segs, st) then Exit(False);
  o := Default(TOut);
  o.Byte1(CODEC_VERSION);
  if level = 0 then o.Byte1(MODEL_NONE) else o.Byte1(MODEL_ZPAQ);
  o.VarInt(Length(segs));
  for i := 0 to High(segs) do
    with segs[i] do begin
      o.Byte1(kind);
      if kind = SEG_RAW then o.VarInt(len)
      else begin
        o.VarInt(Length(plain));
        o.VarInt(len);
        o.VarInt(Length(recipe));
        o.Bytes(recipe, 0, Length(recipe));
      end;
    end;
  dt := Default(TOut);
  for i := 0 to High(segs) do
    if segs[i].kind = SEG_RAW then dt.Bytes(a, segs[i].pos, segs[i].len);
  for i := 0 to High(segs) do
    if segs[i].kind = SEG_DEFLATE then dt.Bytes(segs[i].plain, 0, Length(segs[i].plain));
  SetLength(dt.b, dt.n);
  if level = 0 then o.Bytes(dt.b, 0, dt.n)
  else begin
    blk := ZpaqCompress(ZpaqModelHeader(level, dt.b), dt.b);
    o.Bytes(blk, 0, Length(blk));
  end;
  SetLength(o.b, o.n);
  payload := o.b;
  Result := True;
end;

type
  TIn = record
    b: TBytes;
    pos: SizeInt;
    function Byte1: Byte;
    function VarInt: QWord;
    { a length that must fit in what is left }
    function Len: SizeInt;
  end;

procedure Damaged(const why: string);
begin
  raise ECodec.Create('damaged: ' + why);
end;

function TIn.Byte1: Byte;
begin
  if pos >= Length(b) then Damaged('cut short');
  Result := b[pos];
  Inc(pos);
end;

function TIn.VarInt: QWord;
var sh: Integer; c: Byte;
begin
  Result := 0; sh := 0;
  repeat
    if sh > 56 then Damaged('a number too long');
    c := Byte1;
    Result := Result or (QWord(c and $7F) shl sh);
    Inc(sh, 7);
  until c < $80;
end;

function TIn.Len: SizeInt;
var v: QWord;
begin
  v := VarInt;
  if v > QWord(Length(b) - pos) then Damaged('a length past the end');
  Result := SizeInt(v);
end;

function CodecDecode(const p: TBytes; cap: QWord): TBytes;
var r: TIn; nseg, i, rawAt, plainAt, outN, total, rawTotal, plainTotal: SizeInt; model: Byte;
    kinds: array of Byte; lens, slen: array of SizeInt; recipes: array of TBytes;
    v: QWord; defl: TPzaDefl; plain, stream, d: TBytes;
  { a length of the data: at most what the model can give (its own bound
    is checked again by the decoder), and with MODEL_NONE what is left }
  function DataLen(limit: QWord): SizeInt;
  begin
    v := r.VarInt;
    if (model = MODEL_NONE) and (v > QWord(Length(p) - r.pos)) then Damaged('a length past the end');
    if v > limit then Damaged('a length past the declared size');
    Result := SizeInt(v);
  end;
begin
  Result := nil;
  r.b := p; r.pos := 0;
  v := r.Byte1;
  if v > CODEC_VERSION then raise ECodec.Create('a payload of a later PZA (codec version ' + IntToStr(v) + ')');
  if v <> CODEC_VERSION then Damaged('codec version');
  model := r.Byte1;
  if not (model in [MODEL_NONE, MODEL_ZPAQ]) then Damaged('unknown model');
  v := r.VarInt;
  { every segment takes at least a byte of the payload }
  if v > QWord(Length(p)) then Damaged('too many segments');
  nseg := SizeInt(v);
  SetLength(kinds, nseg); SetLength(lens, nseg); SetLength(slen, nseg); SetLength(recipes, nseg);
  total := 0; rawTotal := 0; plainTotal := 0;
  for i := 0 to nseg - 1 do begin
    kinds[i] := r.Byte1;
    case kinds[i] of
      SEG_RAW: begin
        lens[i] := DataLen(cap);
        Inc(rawTotal, lens[i]);
        slen[i] := lens[i];
      end;
      SEG_DEFLATE: begin
        lens[i] := DataLen(MAX_PLAIN);
        Inc(plainTotal, lens[i]);
        v := r.VarInt;
        if (v = 0) or (v > cap) then Damaged('a stream''s length');
        slen[i] := SizeInt(v);
        recipes[i] := Copy(p, r.pos, r.Len);
        Inc(r.pos, Length(recipes[i]));
        if TPzaDefl.TooNew(recipes[i]) then
          raise ECodec.Create('a recipe of a later PZA (version ' + IntToStr(recipes[i][0]) + ')');
      end;
    else
      Damaged('segment type ' + IntToStr(kinds[i]));
    end;
    if QWord(total) + QWord(slen[i]) > cap then Damaged('longer than its declared size');
    Inc(total, slen[i]);
    { deflate gives at most 1032 bytes a byte: the data are bounded by the
      declared size }
    if (model = MODEL_NONE) and ((rawTotal > Length(p)) or (plainTotal > Length(p))) then
      Damaged('a length past the end');
    if QWord(plainTotal) > 1033 * cap + 1024 then Damaged('more data than the streams can hold');
  end;
  if model = MODEL_NONE then begin
    d := p;
    rawAt := r.pos;
  end else begin
    try
      d := ZpaqDecompress(Copy(p, r.pos, Length(p) - r.pos), rawTotal + plainTotal);
    except
      on e: EZpaq do Damaged(e.Message);
    end;
    rawAt := 0;
  end;
  plainAt := rawAt + rawTotal;
  if (plainAt > Length(d)) or (plainAt + plainTotal <> Length(d)) then Damaged('the data''s length');
  SetLength(Result, total);
  outN := 0;
  defl := TPzaDefl.Create(MAX_PLAIN);
  try
    for i := 0 to nseg - 1 do
      if kinds[i] = SEG_RAW then begin
        if lens[i] > 0 then Move(d[rawAt], Result[outN], lens[i]);
        Inc(rawAt, lens[i]);
        Inc(outN, lens[i]);
      end else begin
        plain := Copy(d, plainAt, lens[i]);
        Inc(plainAt, lens[i]);
        if not defl.Rebuild(plain, recipes[i], stream) then Damaged('a recipe that does not rebuild');
        if Length(stream) <> slen[i] then Damaged('a stream rebuilt to another length');
        Move(stream[0], Result[outN], slen[i]);
        Inc(outN, slen[i]);
      end;
  finally
    defl.Free;
  end;
end;

end.
