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

  Formats: PJA's codec stream versions 5 to 7 and PPA's 2 to 9, which both
  projects have fixed since their 0.9.0. }
unit pzaimage;

{$I pza.inc}
{$ifopt R-}{$fatal pzaimage: range checks ($R+) are mandatory}{$endif}
{$ifopt Q-}{$fatal pzaimage: overflow checks ($Q+) are mandatory}{$endif}

interface

uses SysUtils, pzacodec;

const
  { an image smaller than this gains nothing }
  IMG_MIN = 128;
  { the most bytes of an image, and of what its pixels take: 64 MiB and 64
    times its size (IMG_PIXELS). A small file may declare a picture of
    gigabytes }
  IMG_MAX = 256 * 1024 * 1024;
  IMG_PIXELS_BASE = 64 * 1024 * 1024;
  IMG_PIXELS_RATE = 64;

{ the length of the JPEG (or JPEG-LS), or of the PNG, at d[p], which must
  end before stop; 0: none there. looked: the bytes read. }
function JpegAt(const d: TBytes; p, stop: SizeInt; out looked: SizeInt): SizeInt;
function PngAt(const d: TBytes; p, stop: SizeInt; out looked: SizeInt): SizeInt;

implementation

uses pzablake3, pzapar, pzazpaq, pjacodec, pjav7, ppacodec;

function Be16(const d: TBytes; p: SizeInt): LongInt; inline;
begin
  Result := (LongInt(d[p]) shl 8) or d[p + 1];
end;

function Be32(const d: TBytes; p: SizeInt): Int64; inline;
begin
  Result := (Int64(Be16(d, p)) shl 16) or Be16(d, p + 2);
end;

function PixelsFit(bytes, size: Int64): Boolean;
begin
  Result := bytes <= IMG_PIXELS_BASE + IMG_PIXELS_RATE * size;
end;

function JpegAt(const d: TBytes; p, stop: SizeInt; out looked: SizeInt): SizeInt;
var i, len: SizeInt; m: Byte; ls, inScan: Boolean; frames, scans, c: Integer; samples, one: Int64;
begin
  Result := 0; looked := 0;
  if stop > p + IMG_MAX then stop := p + IMG_MAX;
  i := p + 2;
  ls := False; inScan := False; frames := 0; scans := 0; samples := 0;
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
        if (frames > 0) and (scans > 0) and PixelsFit(samples, i - p) then Result := i - p;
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
        { two bytes a sample }
        c := d[i + 7];
        one := Int64(Be16(d, i + 3)) * Be16(d, i + 5) * c * 2;
        Inc(samples, one);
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

function PngAt(const d: TBytes; p, stop: SizeInt; out looked: SizeInt): SizeInt;
var i, k: SizeInt; len, w, h, pixels, frames: Int64; t: LongWord; bits, chans: Integer;
begin
  Result := 0; looked := 0;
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
        pixels := h * ((w * bits * chans + 7) div 8 + 1);
      end;
      if t = $6663544C then Inc(frames);     { fcTL }
      Inc(i, 12 + SizeInt(len));
      if t = $49454E44 then begin            { IEND }
        if (frames < 1 shl 16) and (pixels < Int64(1) shl 40) and PixelsFit(frames * pixels, i - p) then Result := i - p;
        Exit;
      end;
    until False;
  finally
    looked := i - p;
  end;
end;

type
  TWork = class
    level, inner: Integer;
    data: TBytes;
    at: array of SizeInt;
    recs: TImageRecs;
    procedure Encode(i: SizeInt);
  end;

{ image i's stream, or none when its codec does not take it }
procedure TWork.Encode(i: SizeInt);
var img, s: TBytes; why: string; st: ppacodec.TCodecStats; ok: Boolean; lv: Integer;
begin
  if recs[i].kind = IMG_SAME then Exit;
  img := Copy(data, at[i], recs[i].size);
  s := nil;
  try
    if recs[i].kind = IMG_JPEG then
      { as the pja command writes it: the JPEGs inside a JPEG on their own,
        version 7's model; decoded back and compared }
      ok := pjacodec.Compress(img, s, True, inner, False, True, True).Ok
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
  if ok and (Length(s) > 0) and (Length(s) < recs[i].size) then recs[i].stream := s;
end;

{ pzacodec.ImagesTake }
function Take(var data: TBytes; const ends: array of SizeInt; level, threads: Integer): TImageRecs;
var
  w: TWork; n, i, k, p, stop, len, looked, seg, outN, last: SizeInt; budget: Int64;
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
          len := JpegAt(data, p, stop, looked);
          Dec(budget, looked);
        end
        else if (data[p] = $89) and (data[p + 1] = $50) and (data[p + 2] = $4E) and (data[p + 3] = $47) and
          (data[p + 4] = $0D) and (data[p + 5] = $0A) and (data[p + 6] = $1A) and (data[p + 7] = $0A) then begin
          kind := IMG_PNG;
          len := PngAt(data, p, stop, looked);
          Dec(budget, looked);
        end;
        if len < IMG_MIN then begin Inc(p); Continue; end;
        if n = Length(w.recs) then begin
          SetLength(w.recs, 2 * n + 16); SetLength(w.at, 2 * n + 16); SetLength(hashes, 2 * n + 16);
        end;
        w.recs[n] := Default(TImageRec);
        w.recs[n].kind := kind;
        w.recs[n].size := len;
        w.at[n] := p;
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
    w.inner := threads div n;
    if w.inner < 1 then w.inner := 1;
    ParallelFor(n, threads, @w.Encode);
    w.data := nil;
    { those taken, out of the data; an image's repeats go with it }
    SetLength(Result, n);
    SetLength(index, 0); SetLength(index, n);
    k := 0; outN := 0; last := 0;
    for i := 0 to n - 1 do begin
      index[i] := -1;
      if w.recs[i].kind = IMG_SAME then begin
        if index[w.recs[i].same] < 0 then Continue;
        w.recs[i].same := index[w.recs[i].same];
      end
      else if w.recs[i].stream = nil then Continue;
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

{ pzacodec.ImageBack }
function Back(kind: Byte; const stream: TBytes; size: SizeInt; threads: Integer; out img: TBytes): TImageBack;
var r: pjacodec.TCodecResult; why: string; fail: ppacodec.TDecodeFailure; w: ppacodec.TDecodeWork; m: Integer; sum: Int64;
begin
  img := nil;
  Result := ibDamaged;
  try
    if kind = IMG_JPEG then begin
      r := pjacodec.Decompress(stream, img, size, threads, size);
      if r.err = ceFutureVersion then Exit(ibLater);
      if not r.Ok then Exit;
    end else begin
      w := Default(ppacodec.TDecodeWork);
      w.fullLen := Length(stream);
      if ppacodec.DecodeWork(stream, size, w) then begin
        sum := 0;
        for m := Low(w.work) to High(w.work) do Inc(sum, w.work[m]);
        if not PixelsFit(sum, size) then Exit;
      end;
      if not ppacodec.DecompressEx(stream, size, img, why, fail, threads) then begin
        if fail = dfMemory then raise EOutOfMemory.Create('Out of memory');
        if fail = dfFuture then Exit(ibLater);
        Exit;
      end;
    end;
  except
    on EOutOfMemory do raise;
    on Exception do Exit;
  end;
  if Length(img) = size then Result := ibOk;
end;

initialization
  { the settings PPA's tests take from the environment: never here }
  ppacodec.ResetTestSettings;
  ImagesTake := @Take;
  ImageBack := @Back;
end.
