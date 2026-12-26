{ pzaskim against the parser (ppadeflate): the same length, bytes held and
  blocks for every zlib stream in the files given, whole and cut short, and
  nothing refused that the parser takes when a bit is flipped. Built as the
  release is (-O3), for the optimizer once broke it. }
program test_skim;

{$I pza.inc}

uses SysUtils, Classes, pzaskim, ppadeflate, ppapreflate;

var
  checks, fails: Integer;

procedure Check(ok: Boolean; const what: string);
begin
  Inc(checks);
  if not ok then begin Inc(fails); WriteLn('FAIL: ', what); end;
end;

procedure One(const s: TBytes; exact: Boolean; const what: string);
var used, plain, blocks: SizeInt; z: TZStream; r: TZResult; ok: Boolean;
begin
  ok := SkimDeflate(s, 0, Length(s), 1 shl 30, used, plain, blocks);
  r := Parse(s, dfRaw, 1 shl 30, z);
  if r.Ok then
    Check(ok and (used = Length(s) - Length(z.tail)) and (plain = Length(z.plain)) and
          (blocks = Length(z.blocks)), what)
  else if exact then Check(False, what + ': the parser refuses it');
  if exact and (plain > 0) then
    Check(not SkimDeflate(s, 0, Length(s), plain - 1, used, plain, blocks), what + ': above maxPlain');
end;

var i, k: Integer; m: TMemoryStream; s, d: TBytes; used, plain, blocks: SizeInt;
begin
  RandSeed := 7;
  for i := 1 to ParamCount do begin
    m := TMemoryStream.Create;
    m.LoadFromFile(ParamStr(i));
    SetLength(s, m.Size - 2);
    Move((PByte(m.Memory) + 2)^, s[0], Length(s));
    m.Free;
    One(s, True, ParamStr(i));
    if SkimDeflate(s, 0, Length(s), 1 shl 30, used, plain, blocks) and (used > 1) then
      Check(not SkimDeflate(s, 0, used - 1, 1 shl 30, used, plain, blocks), ParamStr(i) + ': cut short');
    for k := 1 to 12 do begin
      d := Copy(s);
      used := Random(Length(d));
      d[used] := d[used] xor (1 shl Random(8));
      One(d, False, ParamStr(i) + ': a bit flipped at ' + IntToStr(used));
    end;
  end;
  WriteLn('skim: ', checks, ' checks, ', fails, ' failures');
  if fails > 0 then Halt(1);
end.
