{ test_pza1: zpaq-std's codec pza1 (pzapza1) on files.

    test_pza1 FILE...            each file (and the file with 16 bytes after
                                 it, as zpaq-std hands it over: its list of
                                 fragments) through Pza1Encode and back
    test_pza1 -seg FILE OUT      OUT: the segment pza1's ZPAQL decodes (the
                                 size, u32, then the stream), and its $3 $4
                                 $5 printed }
program test_pza1;

{$I pza.inc}

uses SysUtils, Classes, pzacodec, pzapza1;

function ReadAll(const name: string): TBytes;
var f: TFileStream;
begin
  f := TFileStream.Create(name, fmOpenRead or fmShareDenyNone);
  try
    Result := nil;
    SetLength(Result, f.Size);
    if f.Size > 0 then f.ReadBuffer(Result[0], f.Size);
  finally
    f.Free;
  end;
end;

procedure WriteAll(const name: string; const b: TBytes);
var f: TFileStream;
begin
  f := TFileStream.Create(name, fmCreate);
  try
    if Length(b) > 0 then f.WriteBuffer(b[0], Length(b));
  finally
    f.Free;
  end;
end;

function Same(const a, b: TBytes): Boolean;
begin
  Result := (Length(a) = Length(b)) and ((Length(a) = 0) or CompareMem(@a[0], @b[0], Length(a)));
end;

var
  bad: Integer = 0;

procedure One(const name: string; const a: TBytes);
var s, less, back: TBytes; st, st2: TCodecStats; args: Int64; k, room: SizeInt;
begin
  if not Pza1Encode(a, s, st) then begin
    Writeln(name, ': not taken (', st.Streams, ' streams)');
    Exit;
  end;
  args := Pza1Args(s);
  back := Pza1Decode(s, Length(a));
  if not Same(back, a) then begin
    Writeln('FAIL ', name, ': does not come back');
    Inc(bad);
    Exit;
  end;
  { with less room: not taken, or a stream that keeps to it and comes back }
  for k := 0 to 4 do begin
    room := Length(s) - 1 - k * (Length(s) div 5);
    if not Pza1Encode(a, less, st2, room) then Continue;
    if (Length(less) > room) or not Same(Pza1Decode(less, Length(a)), a) then begin
      Writeln('FAIL ', name, ': with room for ', room, ' bytes');
      Inc(bad);
      Exit;
    end;
  end;
  Writeln(name, ': ', Length(a), ' -> ', Length(s), ' (', st.Streams, ' streams), args ',
    args and 255, ' ', (args shr 8) and 255, ' ', (args shr 16) and 255);
  if args < 0 then begin
    Writeln('FAIL ', name, ': no args');
    Inc(bad);
  end;
end;

var
  i, k: Integer; a, b, s: TBytes; st: TCodecStats; args: Int64;
begin
  if (ParamCount = 3) and (ParamStr(1) = '-seg') then begin
    a := ReadAll(ParamStr(2));
    if not Pza1Encode(a, s, st) then begin
      Writeln('not taken');
      Halt(1);
    end;
    args := Pza1Args(s);
    SetLength(b, 4 + Length(s));
    b[0] := Length(a) and 255; b[1] := (Length(a) shr 8) and 255;
    b[2] := (Length(a) shr 16) and 255; b[3] := (Length(a) shr 24) and 255;
    Move(s[0], b[4], Length(s));
    WriteAll(ParamStr(3), b);
    Writeln(args and 255, ' ', (args shr 8) and 255, ' ', (args shr 16) and 255);
    Exit;
  end;
  for i := 1 to ParamCount do begin
    a := ReadAll(ParamStr(i));
    One(ParamStr(i), a);
    b := Copy(a, 0, Length(a));
    SetLength(b, Length(a) + 16);
    for k := 0 to 15 do b[Length(a) + k] := k * 17;
    One(ParamStr(i) + '+16', b);
  end;
  if bad > 0 then Halt(1);
end.
