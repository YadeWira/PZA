{ libpza: PZA as a shared library with a C interface (pza.h), for archivers
  and other programs. From PEA's pas/lib/pealib.pas (itself from POA's,
  PPA's and PJA's).

    pas/lib/build.sh <out dir>   -> pza.so / pza.dll / pza.dylib

  pza_compress and pza_decompress are pzaformat's PdaEncode (verified by
  decoding it back) and PdaDecode: a .pza, the same bytes the pza command
  writes. The filter is pas/pzafilter.pas. The same file is a 7-Zip /
  7-Zip-zstd plugin: the functions 7-Zip looks for (GetNumberOfMethods,
  GetMethodProperty, CreateDecoder, CreateEncoder, CreateObject,
  GetModuleProp) are pza7z.c's, exported from here.

  No exception leaves the library: every export catches them and returns
  an error code. }
library pza;

{$mode objfpc}{$H+}

uses
  {$ifdef unix}cthreads,{$endif}{$ifdef windows}pzaheap,{$endif}
  SysUtils, pzaformat, pzacodec, pzaimage, pzasysinfo, pzafilter, pjareserve;

{$L pza7z.o}

const
  PZA_OK = 0;
  PZA_E_NOT_TAKEN = 1;
  PZA_E_DATA = 2;
  PZA_E_MEMORY = 3;
  PZA_E_READ = 4;
  PZA_E_WRITE = 5;
  PZA_E_ARG = 6;
  PZA_E_VERSION = 7;
  { the C name of a symbol: an underscore before it on 32-bit Windows and on macOS }
  CSYM = {$if (defined(windows) and defined(cpu32)) or defined(darwin)}'_'{$else}''{$endif};
  { pza_decompress's own cap on an original's size; pza_compress does not
    take a larger file, so that every .pza it gives opens again }
  MAX_ORIGINAL = QWord(1) shl 31;
  VERSION_TEXT: PChar = 'pza ' + PZA_VERSION;

type
  { pza7z.c's host7z_t }
  THost7z = record
    bstr: function(bytes: Pointer; len: LongWord): Pointer; cdecl;
    alloc: function(size: SizeUInt): Pointer; cdecl;
    release: procedure(p: Pointer); cdecl;
    threads: LongInt;
  end;
  { 7-Zip's calling convention for its exports and interfaces }
  HRESULT = LongInt;

procedure pza7z_host(constref h: THost7z); cdecl; external;
function pza7z_GetNumberOfMethods(n: PLongWord): HRESULT; cdecl; external;
function pza7z_GetMethodProperty(index, prop: LongWord; v: Pointer): HRESULT; cdecl; external;
function pza7z_CreateDecoder(index: LongWord; iid: Pointer; out obj: Pointer): HRESULT; cdecl; external;
function pza7z_CreateEncoder(index: LongWord; iid: Pointer; out obj: Pointer): HRESULT; cdecl; external;
function pza7z_CreateObject(clsid, iid: Pointer; out obj: Pointer): HRESULT; cdecl; external;
function pza7z_GetModuleProp(prop: LongWord; v: Pointer): HRESULT; cdecl; external;

{$ifdef windows}
function SysAllocStringByteLen(s: Pointer; len: LongWord): Pointer; stdcall; external 'oleaut32.dll';

function MakeBstr(bytes: Pointer; len: LongWord): Pointer; cdecl;
begin
  Result := SysAllocStringByteLen(bytes, len);
end;
{$else}
function malloc(size: SizeUInt): Pointer; cdecl; external 'c';

{ 7-Zip's BSTR outside Windows (CPP/Common/MyWindows.cpp): from malloc, a
  32-bit byte count, the bytes, and two zero bytes; 7-Zip frees it }
function MakeBstr(bytes: Pointer; len: LongWord): Pointer; cdecl;
var p: PByte;
begin
  p := malloc(SizeUInt(len) + 4 + 4);
  if p = nil then Exit(nil);
  PLongWord(p)^ := len;
  Result := p + 4;
  if len > 0 then Move(bytes^, Result^, len);
  FillChar((p + 4 + len)^, 4, 0);
end;
{$endif}

function HostAlloc(size: SizeUInt): Pointer; cdecl;
begin
  try
    Result := GetMem(size);
  except
    Result := nil;
  end;
end;

{ for 7-Zip's coders: the first thing of a call from the host }
function CoderAlloc(size: SizeUInt): Pointer; cdecl;
begin
  if not RoomForCall then Exit(nil);
  Result := HostAlloc(size);
end;

procedure HostRelease(p: Pointer); cdecl;
begin
  FreeOrLater(p);
end;

{ bytes -> a fresh buffer for the caller, nil when there is no memory; one
  byte more, so that an empty result is not a null pointer }
function Hand(const b: TBytes; out output: PByte; out outSize: SizeUInt): Boolean;
begin
  outSize := Length(b);
  output := HostAlloc(outSize + 1);
  Result := output <> nil;
  if Result and (outSize > 0) then Move(b[0], output^, outSize);
end;

function InBytes(input: PByte; size: SizeUInt): TBytes;
begin
  Result := nil;
  SetLength(Result, size);
  if size > 0 then Move(input^, Result[0], size);
end;

function SameBytes(const a, b: TBytes): Boolean;
begin
  Result := (Length(a) = Length(b)) and ((Length(a) = 0) or CompareMem(@a[0], @b[0], Length(a)));
end;

{ a caller's thread count: 1 to 64, as the 7-Zip plugin takes them }
function Threads1to64(threads: LongInt): LongInt;
begin
  if threads < 1 then Result := 1
  else if threads > 64 then Result := 64
  else Result := threads;
end;

function FilterCode(r: TFilterResult): LongInt;
const CODES: array[TFilterResult] of LongInt = (PZA_OK, PZA_E_DATA, PZA_E_VERSION, PZA_E_READ, PZA_E_WRITE);
begin
  Result := CODES[r];
end;

{ the filter, for pza.h's functions and for pza7z.c }
function pzafilter_encode(read: TFilterRead; readCtx: Pointer; write: TFilterWrite; writeCtx: Pointer;
  threads: LongInt): LongInt; cdecl; public name CSYM + 'pzafilter_encode';
begin
  if not Assigned(read) or not Assigned(write) then Exit(PZA_E_ARG);
  if not RoomForCall then Exit(PZA_E_MEMORY);
  try
    Result := FilterCode(FilterEncode(read, readCtx, write, writeCtx, Threads1to64(threads)));
  except
    { nothing but memory should fail here }
    Result := PZA_E_MEMORY;
  end;
end;

function pzafilter_decode(read: TFilterRead; readCtx: Pointer; write: TFilterWrite; writeCtx: Pointer;
  threads: LongInt): LongInt; cdecl; public name CSYM + 'pzafilter_decode';
begin
  if not Assigned(read) or not Assigned(write) then Exit(PZA_E_ARG);
  if not RoomForCall then Exit(PZA_E_MEMORY);
  try
    Result := FilterCode(FilterDecode(read, readCtx, write, writeCtx, Threads1to64(threads)));
  except
    on EOutOfMemory do Result := PZA_E_MEMORY;
    else Result := PZA_E_DATA;
  end;
end;

function pza_version: PChar; cdecl;
begin
  Result := VERSION_TEXT;
end;

{ out and outSize are pointers, not out parameters, so that a null one is
  an error and not a crash }
function DoCompress(input: PByte; size: SizeUInt; output: PPByte; outSize: PSizeUInt; threads: LongInt): LongInt;
var a, c: TBytes; st: TPdaStats;
begin
  if (output = nil) or (outSize = nil) then Exit(PZA_E_ARG);
  output^ := nil; outSize^ := 0;
  if (input = nil) and (size > 0) then Exit(PZA_E_ARG);
  if (size = 0) or (QWord(size) > MAX_ORIGINAL) then Exit(PZA_E_NOT_TAKEN);
  CallThreads := Threads1to64(threads);
  try
    a := InBytes(input, size);
    c := PdaEncode(a, st);
    { stored by PZA, or not smaller, or (a bug) not given back: the caller
      keeps the bytes its own way }
    if ((c[5] and PZA_FLAG_STORED) <> 0) or (Length(c) >= Length(a)) then Exit(PZA_E_NOT_TAKEN);
    if not SameBytes(PdaDecode(c), a) then Exit(PZA_E_NOT_TAKEN);
    if Hand(c, output^, outSize^) then Result := PZA_OK else Result := PZA_E_MEMORY;
  except
    on EOutOfMemory do Result := PZA_E_MEMORY;
    { the codec failed on this file (a bug): stored by the caller, safe }
    else Result := PZA_E_NOT_TAKEN;
  end;
end;

function DoDecompress(input: PByte; size: SizeUInt; output: PPByte; outSize: PSizeUInt;
                      maxSize: SizeUInt; threads: LongInt): LongInt;
var c, a: TBytes; cap, declared: QWord; i: Integer;
begin
  if (output = nil) or (outSize = nil) then Exit(PZA_E_ARG);
  output^ := nil; outSize^ := 0;
  if (input = nil) and (size > 0) then Exit(PZA_E_ARG);
  cap := MAX_ORIGINAL;
  if (maxSize > 0) and (QWord(maxSize) < cap) then cap := maxSize;
  CallThreads := Threads1to64(threads);
  try
    c := InBytes(input, size);
    if not PdaIsPda(c) then Exit(PZA_E_DATA);
    if c[4] > PZA_FORMAT then Exit(PZA_E_VERSION);
    declared := 0;
    for i := 13 downto 6 do declared := (declared shl 8) or c[i];
    if declared > cap then Exit(PZA_E_MEMORY);
    a := PdaDecodeData(c, declared, maxSize = High(SizeUInt));
    if Hand(a, output^, outSize^) then Result := PZA_OK else Result := PZA_E_MEMORY;
  except
    on EOutOfMemory do Result := PZA_E_MEMORY;
    on EPdaLater do Result := PZA_E_VERSION;
    on EPdaLimit do Result := PZA_E_MEMORY;
    { a damaged stream may break the codec's own checks }
    else Result := PZA_E_DATA;
  end;
end;

{ the exports ask for a call's own memory first, and have no arrays among
  their variables: those would use it before (pjareserve.RoomForCall) }
function pza_compress(input: PByte; size: SizeUInt; output: PPByte; outSize: PSizeUInt;
                      threads: LongInt): LongInt; cdecl;
begin
  if (output = nil) or (outSize = nil) then Exit(PZA_E_ARG);
  output^ := nil; outSize^ := 0;
  if not RoomForCall then Exit(PZA_E_MEMORY);
  Result := DoCompress(input, size, output, outSize, threads);
end;

function pza_decompress(input: PByte; size: SizeUInt; output: PPByte; outSize: PSizeUInt;
                        maxSize: SizeUInt; threads: LongInt): LongInt; cdecl;
begin
  if (output = nil) or (outSize = nil) then Exit(PZA_E_ARG);
  output^ := nil; outSize^ := 0;
  if not RoomForCall then Exit(PZA_E_MEMORY);
  Result := DoDecompress(input, size, output, outSize, maxSize, threads);
end;

procedure pza_free(p: Pointer); cdecl;
begin
  FreeOrLater(p);
end;

function pza_filter_encode(read: TFilterRead; readCtx: Pointer; write: TFilterWrite; writeCtx: Pointer;
                           threads: LongInt): LongInt; cdecl;
begin
  Result := pzafilter_encode(read, readCtx, write, writeCtx, threads);
end;

function pza_filter_decode(read: TFilterRead; readCtx: Pointer; write: TFilterWrite; writeCtx: Pointer;
                           threads: LongInt): LongInt; cdecl;
begin
  Result := pzafilter_decode(read, readCtx, write, writeCtx, threads);
end;

{ the 7-Zip plugin's exports: STDAPI, __stdcall on Windows x86 }
function GetNumberOfMethods(n: PLongWord): HRESULT; {$ifdef windows}stdcall{$else}cdecl{$endif};
begin
  Result := pza7z_GetNumberOfMethods(n);
end;

function GetMethodProperty(index, prop: LongWord; v: Pointer): HRESULT; {$ifdef windows}stdcall{$else}cdecl{$endif};
begin
  Result := pza7z_GetMethodProperty(index, prop, v);
end;

function CreateDecoder(index: LongWord; iid: Pointer; out obj: Pointer): HRESULT; {$ifdef windows}stdcall{$else}cdecl{$endif};
begin
  Result := pza7z_CreateDecoder(index, iid, obj);
end;

function CreateEncoder(index: LongWord; iid: Pointer; out obj: Pointer): HRESULT; {$ifdef windows}stdcall{$else}cdecl{$endif};
begin
  Result := pza7z_CreateEncoder(index, iid, obj);
end;

function CreateObject(clsid, iid: Pointer; out obj: Pointer): HRESULT; {$ifdef windows}stdcall{$else}cdecl{$endif};
begin
  Result := pza7z_CreateObject(clsid, iid, obj);
end;

function GetModuleProp(prop: LongWord; v: Pointer): HRESULT; {$ifdef windows}stdcall{$else}cdecl{$endif};
begin
  Result := pza7z_GetModuleProp(prop, v);
end;

var host7z: THost7z;

exports
  pza_version, pza_compress, pza_decompress, pza_free, pza_filter_encode, pza_filter_decode,
  GetNumberOfMethods, GetMethodProperty, CreateDecoder, CreateEncoder, CreateObject, GetModuleProp;

begin
  InstallReserve({$ifdef windows}True{$endif});
  IsMultiThread := True;
  host7z.bstr := @MakeBstr;
  host7z.alloc := @CoderAlloc;
  host7z.release := @HostRelease;
  { 7-Zip on 32 bits: fewer, for the memory }
  host7z.threads := DefaultThreads;
  if (SizeOf(Pointer) = 4) and (host7z.threads > 2) then host7z.threads := 2;
  pza7z_host(host7z);
end.
