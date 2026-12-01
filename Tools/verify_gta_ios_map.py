#!/usr/bin/env python3
import struct
import sys
from pathlib import Path

MAP={
 'FindPlayerCoors':(0x190FC8,'882d00b008613891'),
 'FindPlayerHeading':(0x191860,'892d009029a12991'),
 'CPed::SetModelIndex':(0x23CDD8,'f44fbea9fd7b01a9'),
 'CPed::SetCurrentWeapon':(0x243220,'f44fbea9fd7b01a9'),
 'CStreaming::RequestModel':(0x307D54,'f657bda9f44f01a9'),
 'CStreaming::LoadRequestedModels':(0x3078A4,'f657bda9f44f01a9'),
}
STRINGS={
 'CCivilianPed RTTI name':(0x46553E,b'12CCivilianPed\0'),
 'CPed RTTI name':(0x465748,b'4CPed\0'),
 'CPlayerPed RTTI name':(0x465C70,b'10CPlayerPed\0'),
}
POINTERS={
 'CCivilianPed vtable -> RTTI':(0x4A70F0,0x1004A71D0),
 'CCivilianPed SetModel slot':(0x4A7128,0x10023CDD8),
}

if len(sys.argv)!=2:
 print('uso: verify_gta_ios_map.py /caminho/GTA.app/gtasa'); raise SystemExit(2)
b=Path(sys.argv[1]).read_bytes(); ok=True
for name,(rva,hx) in MAP.items():
 exp=bytes.fromhex(hx); got=b[rva:rva+len(exp)]; hit=got==exp; ok &= hit
 print(f"{'OK' if hit else 'FAIL':4} {name:34} RVA=0x{rva:08X} got={got.hex()}")
for name,(rva,exp) in STRINGS.items():
 got=b[rva:rva+len(exp)]; hit=got==exp; ok &= hit
 print(f"{'OK' if hit else 'FAIL':4} {name:34} RVA=0x{rva:08X} got={got!r}")
for name,(rva,exp) in POINTERS.items():
 got=struct.unpack_from('<Q',b,rva)[0] if rva+8 <= len(b) else 0
 hit=got==exp; ok &= hit
 print(f"{'OK' if hit else 'FAIL':4} {name:34} RVA=0x{rva:08X} got=0x{got:016X}")
raise SystemExit(0 if ok else 1)
