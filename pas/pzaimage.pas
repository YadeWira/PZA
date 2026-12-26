{ The JPEG and PNG images among a file's data, each through the codec of
  the sibling made for it: PJA's (vendor/pja) and PPA's (vendor/ppa). A
  program that uses this unit gives pzacodec its hooks: the pza command
  and libpza name it in their uses for that alone; the zpaq-std plugin does
  not (pza1 has no images). Without it a .pza with images is refused as a
  later PZA's.

  An image is found by its signature and by walking its markers or chunks
  to its end, inside one segment's bytes. It is taken only when its codec
  gives it back exactly and it comes out smaller; else its bytes stay with
  the others, for PZA's model. One that repeats an earlier one is kept as
  "the same as image k".

  Formats: PJA's codec stream versions 5 and 7 (without its parts: the JPEG
  inside a JPEG is not opened) and PPA's 2 to 9, which both projects have
  fixed since their 0.9.0.

  Work. A few bytes may declare a picture of gigabytes, or one that takes
  minutes, so a file's images together have a limit, by their work: the
  bytes their pixels or coefficients take (StreamWork). The encoder does
  not try an image that would pass, by its headers, WORK_BASE + WORK_RATE
  times the images' bytes; and what it writes stays, by its streams, in
  WORK_BASE2 + WORK_RATE2 times the streams' bytes and IMG_WORK an image,
  which is what the decoder accepts. Images are coded at once only while
  their work is within WORK_AT_ONCE. All fixed numbers: the .pza is the
  same on every machine. }
unit pzaimage;

{$I pza.inc}
{$ifopt R-}{$fatal pzaimage: range checks ($R+) are mandatory}{$endif}
{$ifopt Q-}{$fatal pzaimage: overflow checks ($Q+) are mandatory}{$endif}

interface

uses SysUtils, pzacodec;

const
  { an image smaller than this gains nothing }
  IMG_MIN = 128;
  { and a smaller PNG not enough for the time PPA takes to start (tens of
    ms: the model's tables) }
  PNG_MIN = 1024;
  { the most bytes of an image }
  IMG_MAX = 256 * 1024 * 1024;
  { the limits of the work (above) }
  IMG_WORK = Int64(512) * 1024 * 1024;
  WORK_BASE = 32 * 1024 * 1024;
  WORK_RATE = 32;
  WORK_BASE2 = 64 * 1024 * 1024;
  WORK_RATE2 = 256;
  WORK_AT_ONCE = Int64(512) * 1024 * 1024;

{ the length of the JPEG (or JPEG-LS), or of the PNG, at d[p], which must
  end before stop; 0: none there. looked: the bytes read. work: what coding
  it takes, by its headers. }
function JpegAt(const d: TBytes; p, stop: SizeInt; out looked: SizeInt; out work: Int64): SizeInt;
function PngAt(const d: TBytes; p, stop: SizeInt; out looked: SizeInt; out work: Int64): SizeInt;

implementation

uses pzablake3, pzapar, pzazpaq, pjajpeg, pjajls, pjamodel, pjacodec, pjav7, ppalibdeflate, ppamodel, ppacodec;

function Be16(const d: TBytes; p: SizeInt): LongInt; inline;
begin
  Result := (LongInt(d[p]) shl 8) or d[p + 1];
end;

function Be32(const d: TBytes; p: SizeInt): Int64; inline;
begin
  Result := (Int64(Be16(d, p)) shl 16) or Be16(d, p + 2);
end;

{ a JPEG's coefficients, and its passes over them }
function BlocksWork(blocks, scans: Int64): Int64;
begin
  Result := blocks * 128 + blocks * 8 * scans;
end;

function JpegAt(const d: TBytes; p, stop: SizeInt; out looked: SizeInt; out work: Int64): SizeInt;
var i, len: SizeInt; m: Byte; ls, inScan: Boolean; frames, scans, c, k, hm, vm: Integer; blocks, w, h: Int64;
begin
  Result := 0; looked := 0; work := 0;
  if stop > p + IMG_MAX then stop := p + IMG_MAX;
  i := p + 2;
  ls := False; inScan := False; frames := 0; scans := 0; blocks := 0;
  try
    repeat
      if inScan then begin
        { the entropy-coded bytes, up to the next marker }
        while i + 2 <= stop do begin
          if d[i] <> $FF then begin Inc(i); Continue; end;
          m := d[i + 1];
          if ls then begin
            if m >= $80 then Break;
            Inc(i, 2);
          end
          else if (m = 0) or ((m >= $D0) and (m <= $D7)) then Inc(i, 2)
          else if m = $FF then Inc(i)
          else Break;
        end;
        inScan := False;
      end;
      if (i + 2 > stop) or (d[i] <> $FF) then Exit;
      while d[i + 1] = $FF do begin
        Inc(i);
        if i + 2 > stop then Exit;
      end;
      m := d[i + 1];
      Inc(i, 2);
      if m = $D9 then begin
        if (frames = 1) and (scans > 0) then begin
          Result := i - p;
          work := BlocksWork(blocks, scans);
        end;
        Exit;
      end;
      if (m = 0) or (m = $D8) then Exit;
      if (m = 1) or ((m >= $D0) and (m <= $D7)) then Continue;
      if i + 2 > stop then Exit;
      len := Be16(d, i);
      if (len < 2) or (len > stop - i) then Exit;
      if ((m >= $C0) and (m <= $CF) and (m <> $C4) and (m <> $C8) and (m <> $CC)) or (m = $F7) then begin
        Inc(frames);
        if m = $F7 then ls := True;
        if len < 8 then Exit;
        h := Be16(d, i + 3); w := Be16(d, i + 5); c := d[i + 7];
        { a height of 0 comes later (DNL): its size is not known here }
        if (h = 0) or (w = 0) or (c = 0) or (len < 8 + 3 * c) then Exit;
        { the blocks of 64 samples, padded to whole MCUs }
        hm := 1; vm := 1;
        for k := 0 to c - 1 do begin
          if d[i + 9 + 3 * k] shr 4 > hm then hm := d[i + 9 + 3 * k] shr 4;
          if d[i + 9 + 3 * k] and 15 > vm then vm := d[i + 9 + 3 * k] and 15;
        end;
        blocks := 0;
        for k := 0 to c - 1 do
          Inc(blocks, ((w + 8 * hm - 1) div (8 * hm)) * (d[i + 9 + 3 * k] shr 4) * ((h + 8 * vm - 1) div (8 * vm)) *
            (d[i + 9 + 3 * k] and 15));
      end;
      Inc(i, len);
      if m = $DA then begin
        if frames = 0 then Exit;
        Inc(scans);
        inScan := True;
      end;
    until False;
  finally
    looked := i - p;
  end;
end;

{ the bytes of an image's lines, each with its filter byte, in all its
  passes }
function LinesWork(w, h: Int64; bitsPixel: Integer; interlaced: Boolean): Int64;
const
  X0: array[0..6] of Integer = (0, 4, 0, 2, 0, 1, 0);
  Y0: array[0..6] of Integer = (0, 0, 4, 0, 2, 0, 1);
  DX: array[0..6] of Integer = (8, 8, 4, 4, 2, 2, 1);
  DY: array[0..6] of Integer = (8, 8, 8, 4, 4, 2, 2);
var i: Integer; pw, ph: Int64;
begin
  if not interlaced then Exit(h * ((w * bitsPixel + 7) div 8 + 1));
  Result := 0;
  for i := 0 to 6 do begin
    if (w <= X0[i]) or (h <= Y0[i]) then Continue;
    pw := (w - X0[i] + DX[i] - 1) div DX[i];
    ph := (h - Y0[i] + DY[i] - 1) div DY[i];
    Inc(Result, ph * ((pw * bitsPixel + 7) div 8 + 1));
  end;
end;

function PngAt(const d: TBytes; p, stop: SizeInt; out looked: SizeInt; out work: Int64): SizeInt;
var i, k: SizeInt; len, w, h, pixels, frames: Int64; t: LongWord; bits, chans: Integer;
begin
  Result := 0; looked := 0; work := 0;
  if stop > p + IMG_MAX then stop := p + IMG_MAX;
  i := p + 8;
  pixels := 0; frames := 1;
  try
    repeat
      if i + 12 > stop then Exit;
      len := Be32(d, i);
      if len > stop - i - 12 then Exit;
      for k := i + 4 to i + 7 do
        if not (d[k] in [Ord('A')..Ord('Z'), Ord('a')..Ord('z')]) then Exit;
      t := LongWord(Be32(d, i + 4));
      if i = p + 8 then begin
        { IHDR first }
        if (t <> $49484452) or (len <> 13) then Exit;
        w := Be32(d, i + 8); h := Be32(d, i + 12);
        bits := d[i + 16];
        case d[i + 17] of
          2: chans := 3;
          4: chans := 2;
          6: chans := 4;
        else chans := 1;
        end;
        if (w > $FFFFFF) or (h > $FFFFFF) or (bits > 16) then Exit;
        pixels := LinesWork(w, h, bits * chans, d[i + 20] <> 0);
      end
      { a second image in the file: not a PNG }
      else if t = $49484452 then Exit;
      if t = $6663544C then Inc(frames);     { fcTL }
      Inc(i, 12 + SizeInt(len));
      if t = $49454E44 then begin            { IEND }
        if (frames < 1 shl 16) and (pixels < Int64(1) shl 40) then begin
          Result := i - p;
          work := frames * pixels;
        end;
        Exit;
      end;
    until False;
  finally
    looked := i - p;
  end;
end;

type
  TStreamCheck = (scOk, scDamaged, scLater);

{ what decoding an image's stream takes, from its start alone. size: the
  image's }
function StreamWork(kind: Byte; const s: TBytes; size: SizeInt; out work: Int64): TStreamCheck;
var j: TJpeg; jl: TJls; sym: Boolean; w: ppacodec.TDecodeWork; m: Integer; blocks: Int64;
begin
  Result := scDamaged; work := 0;
  if s = nil then Exit;
  if kind = IMG_PNG then begin
    if s[0] > ppacodec.STREAM_VERSION then Exit(scLater);
    w := Default(ppacodec.TDecodeWork);
    w.fullLen := Length(s);
    if not ppacodec.DecodeWork(s, size, w) then Exit;
    for m := Low(w.work) to High(w.work) do Inc(work, w.work[m]);
    Exit(scOk);
  end;
  if s[0] > pjacodec.STREAM_J2K then Exit(scLater);
  if (s[0] <> pjacodec.STREAM_VERSION) and (s[0] <> pjacodec.STREAM_V7) then Exit;
  if pjacodec.StreamHeaders(s, j, size).Ok then begin
    blocks := 0;
    for m := 0 to High(j.comp) do
      if j.lossless then Inc(blocks, (Int64(j.comp[m].bw) * j.comp[m].bh + 63) div 64)
      else Inc(blocks, Int64(j.comp[m].bw) * j.comp[m].bh);
    work := BlocksWork(blocks, Length(j.scans));
  end
  else if pjacodec.StreamJlsHeaders(s, jl, sym, size).Ok then
    work := BlocksWork((Int64(jl.width) * jl.height * Length(jl.comp) + 63) div 64, Length(jl.scans))
  else Exit;
  Result := scOk;
end;

{ how many images at once, the largest taking most }
function AtOnce(threads: Integer; n: SizeInt; most: Int64): Integer;
begin
  Result := threads;
  if Result > n then Result := n;
  if (most > 0) and (Result > WORK_AT_ONCE div most) then Result := WORK_AT_ONCE div most;
  if Result < 1 then Result := 1;
end;

{ the smallest PJA's or PPA's stream may be for an image that deflate makes
  smaller too: its bytes repeat (a flat picture's IDAT), and PZA's model
  makes them smaller still. 0: not worth trying }
function MostStream(const img: TBytes): SizeInt;
var prm: TLdfParams; z: TBytes; n: SizeInt;
begin
  Result := Length(img) - 1;
  prm := Default(TLdfParams);
  prm.level := 6;
  if not LdfDeflate(img, prm, z) then Exit;
  n := Length(z);
  if n >= Length(img) - Length(img) div 16 then Exit;
  if n < Length(img) div 4 then Exit(0);
  Result := n - n div 4;
end;

type
  TWork = class
    level, inner: Integer;
    data: TBytes;
    at: array of SizeInt;
    recs: TImageRecs;
    works: array of Int64;       { the images', then their streams' }
    procedure Encode(i: SizeInt);
  end;

{ image i's stream, or none when its codec does not take it }
procedure TWork.Encode(i: SizeInt);
var img, s: TBytes; why: string; st: ppacodec.TCodecStats; ok: Boolean; lv: Integer; most: SizeInt;
begin
  if (recs[i].kind = IMG_SAME) or (works[i] < 0) then Exit;
  img := Copy(data, at[i], recs[i].size);
  most := MostStream(img);
  if most <= 0 then Exit;
  s := nil;
  try
    if recs[i].kind = IMG_JPEG then
      { version 7's model, without the parts; decoded back and compared }
      ok := pjacodec.Compress(img, s, True, inner, False, False, True).Ok
    else begin
      case level of
        ZLEVEL_FAST: lv := ppacodec.LEVEL_FASTEST;
        ZLEVEL_BEST: lv := ppacodec.LEVEL_MAX;
      else lv := ppacodec.LEVEL_DEFAULT;
      end;
      ok := ppacodec.Compress(img, s, why, st, True, inner, -1, ppacodec.STREAM_VERSION, lv);
    end;
  except
    on EOutOfMemory do raise;
    { a bug in the codec: the image stays as it is }
    on Exception do ok := False;
  end;
  if ok and (Length(s) > 0) and (Length(s) <= most) and (StreamWork(recs[i].kind, s, recs[i].size, works[i]) = scOk) and
    (works[i] <= IMG_WORK) then recs[i].stream := s;
end;

{ pzacodec.ImagesTake }
function Take(var data: TBytes; const ends: array of SizeInt; level, threads: Integer): TImageRecs;
var
  w: TWork; n, i, k, p, stop, len, looked, seg, outN, last: SizeInt; budget, work, most, sum, got: Int64; k2: Integer;
  hashes: array of THash16; kind: Byte; index: array of SizeInt; slot: SizeInt; h: LongWord;
begin
  Result := nil;
  w := TWork.Create;
  try
    n := 0; p := 0; hashes := nil;
    { candidates that are not images may cost some times the data }
    budget := 64 * 1024 * 1024 + 8 * Int64(Length(data));
    for seg := 0 to High(ends) do begin
      stop := ends[seg];
      while (p + IMG_MIN <= stop) and (budget > 0) do begin
        kind := 0; len := 0;
        if (data[p] = $FF) and (data[p + 1] = $D8) and (data[p + 2] = $FF) then begin
          kind := IMG_JPEG;
          len := JpegAt(data, p, stop, looked, work);
          Dec(budget, looked);
        end
        else if (data[p] = $89) and (data[p + 1] = $50) and (data[p + 2] = $4E) and (data[p + 3] = $47) and
          (data[p + 4] = $0D) and (data[p + 5] = $0A) and (data[p + 6] = $1A) and (data[p + 7] = $0A) then begin
          kind := IMG_PNG;
          len := PngAt(data, p, stop, looked, work);
          Dec(budget, looked);
          if len < PNG_MIN then len := 0;
        end;
        if len < IMG_MIN then begin Inc(p); Continue; end;
        if n = Length(w.recs) then begin
          SetLength(w.recs, 2 * n + 16); SetLength(w.at, 2 * n + 16); SetLength(w.works, 2 * n + 16); SetLength(hashes, 2 * n + 16);
        end;
        w.recs[n] := Default(TImageRec);
        w.recs[n].kind := kind;
        w.recs[n].size := len;
        w.at[n] := p;
        w.works[n] := work;
        hashes[n] := Blake3_128(Copy(data, p, len));
        Inc(n);
        Inc(p, len);
      end;
      p := stop;
    end;
    if n = 0 then Exit;
    SetLength(w.recs, n);
    { the repeated ones, by their hash }
    SetLength(index, 4 * n + 1);
    for i := 0 to n - 1 do begin
      h := hashes[i][0] or (LongWord(hashes[i][1]) shl 8) or (LongWord(hashes[i][2]) shl 16) or (LongWord(hashes[i][3]) shl 24);
      slot := SizeInt(h mod LongWord(Length(index)));
      while index[slot] <> 0 do begin
        k := index[slot] - 1;
        if (w.recs[k].size = w.recs[i].size) and CompareMem(@hashes[k][0], @hashes[i][0], SizeOf(THash16)) and
          CompareMem(@data[w.at[k]], @data[w.at[i]], w.recs[i].size) then begin
          w.recs[i].kind := IMG_SAME;
          w.recs[i].same := k;
          Break;
        end;
        slot := (slot + 1) mod Length(index);
      end;
      if index[slot] = 0 then index[slot] := i + 1;
    end;
    { (the streams do not depend on the threads) }
    w.data := data;
    w.level := level;
    { those within the work's limit, in the file's order }
    sum := 0; got := 0; most := 0;
    for i := 0 to n - 1 do begin
      if w.recs[i].kind = IMG_SAME then Continue;
      if (w.works[i] > IMG_WORK) or (sum + w.works[i] > WORK_BASE + WORK_RATE * (got + w.recs[i].size)) then begin
        w.works[i] := -1;
        Continue;
      end;
      Inc(sum, w.works[i]); Inc(got, w.recs[i].size);
      if w.works[i] > most then most := w.works[i];
    end;
    k2 := AtOnce(threads, n, most);
    w.inner := threads div k2;
    ModelPoolHold;
    try
      ParallelFor(n, k2, @w.Encode);
    finally
      ModelPoolRelease;
    end;
    w.data := nil;
    { those taken, out of the data; an image's repeats go with it }
    SetLength(Result, n);
    SetLength(index, 0); SetLength(index, n);
    k := 0; outN := 0; last := 0; sum := 0; got := 0;
    for i := 0 to n - 1 do begin
      index[i] := -1;
      if w.recs[i].kind = IMG_SAME then begin
        if index[w.recs[i].same] < 0 then Continue;
        w.recs[i].same := index[w.recs[i].same];
      end
      else begin
        if w.recs[i].stream = nil then Continue;
        if sum + w.works[i] > WORK_BASE2 + WORK_RATE2 * (got + Length(w.recs[i].stream)) then Continue;
        Inc(sum, w.works[i]); Inc(got, Length(w.recs[i].stream));
      end;
      index[i] := k;
      len := w.at[i] - last;
      if len > 0 then Move(data[last], data[outN], len);
      Inc(outN, len);
      Result[k] := w.recs[i];
      Result[k].gap := len;
      w.recs[i].stream := nil;
      last := w.at[i] + w.recs[i].size;
      Inc(k);
    end;
    SetLength(Result, k);
    if k = 0 then Exit;
    len := Length(data) - last;
    if len > 0 then Move(data[last], data[outN], len);
    SetLength(data, outN + len);
  finally
    w.Free;
  end;
end;

{ pzacodec.ImagesBack }
type
  TBack = class
    recs: TImageRecs;
    imgs: TImageBytes;
    inner: Integer;
    procedure Decode(i: SizeInt);
  end;

procedure DamagedStream;
begin
  raise ECodec.Create('damaged: an image''s stream');
end;

procedure TBack.Decode(i: SizeInt);
var why: string; fail: ppacodec.TDecodeFailure; ok: Boolean;
begin
  if recs[i].kind = IMG_SAME then Exit;
  try
    if recs[i].kind = IMG_JPEG then ok := pjacodec.Decompress(recs[i].stream, imgs[i], recs[i].size, inner, recs[i].size).Ok
    else begin
      ok := ppacodec.DecompressEx(recs[i].stream, recs[i].size, imgs[i], why, fail, inner);
      if not ok and (fail = dfMemory) then raise EOutOfMemory.Create('Out of memory');
    end;
  except
    on EOutOfMemory do raise;
    on Exception do ok := False;
  end;
  if not ok or (Length(imgs[i]) <> recs[i].size) then DamagedStream;
  recs[i].stream := nil;
end;

function Back(const recs: TImageRecs; threads: Integer): TImageBytes;
var b: TBack; i: SizeInt; k: Integer; sum, got, work, most: Int64;
begin
  b := TBack.Create;
  try
    b.recs := recs;
    SetLength(b.imgs, Length(recs));
    { the work, before any is decoded }
    sum := 0; got := 0; most := 0;
    for i := 0 to High(recs) do begin
      if recs[i].kind = IMG_SAME then Continue;
      try
        case StreamWork(recs[i].kind, recs[i].stream, recs[i].size, work) of
          scLater: raise ECodecLater.Create('an image''s stream of a later PZA');
          scDamaged: DamagedStream;
        end;
      except
        on EOutOfMemory do raise;
        on ECodec do raise;
        on Exception do DamagedStream;
      end;
      if work > IMG_WORK then DamagedStream;
      Inc(sum, work); Inc(got, Length(recs[i].stream));
      if work > most then most := work;
    end;
    if sum > WORK_BASE2 + WORK_RATE2 * got then raise ECodec.Create('damaged: images larger than PZA takes');
    k := AtOnce(threads, Length(recs), most);
    b.inner := threads div k;
    ModelPoolHold;
    try
      ParallelFor(Length(recs), k, @b.Decode);
    finally
      ModelPoolRelease;
    end;
    for i := 0 to High(recs) do
      if recs[i].kind = IMG_SAME then b.imgs[i] := b.imgs[recs[i].same];
    Result := b.imgs;
  finally
    b.Free;
  end;
end;

initialization
  { the settings PPA's tests take from the environment: never here }
  ppacodec.ResetTestSettings;
  ImagesTake := @Take;
  ImagesBack := @Back;
  OnWorkEnd := @ReleaseThreadModels;
end.
