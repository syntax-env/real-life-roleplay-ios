#!/usr/bin/env python3
"""Append an LC_LOAD_DYLIB command to a thin 64-bit little-endian Mach-O executable.

Zona Apple uses this only on a user-supplied GTA SA iOS app during local build.
It does not bundle or download the GTA executable.
"""
from __future__ import annotations
import argparse
import os
import struct
import sys

MH_MAGIC_64 = 0xFEEDFACF
LC_SEGMENT_64 = 0x19
LC_LOAD_DYLIB = 0x0C
LC_LOAD_WEAK_DYLIB = 0x80000018
HEADER64_SIZE = 32
SEGMENT64_SIZE = 72
SECTION64_SIZE = 80


def align(value: int, n: int = 8) -> int:
    return (value + n - 1) & ~(n - 1)


def parse(path: str):
    data = bytearray(open(path, "rb").read())
    if len(data) < HEADER64_SIZE:
        raise ValueError("arquivo pequeno demais para Mach-O 64-bit")
    magic, cputype, cpusubtype, filetype, ncmds, sizeofcmds, flags, reserved = struct.unpack_from("<IiiIIIII", data, 0)
    if magic != MH_MAGIC_64:
        raise ValueError(f"esperado Mach-O 64-bit little-endian (magic 0x{MH_MAGIC_64:x}), recebido 0x{magic:x}")
    commands = []
    pos = HEADER64_SIZE
    first_section_offset = len(data)
    dylibs = []
    for _ in range(ncmds):
        if pos + 8 > len(data):
            raise ValueError("load commands truncados")
        cmd, cmdsize = struct.unpack_from("<II", data, pos)
        if cmdsize < 8 or pos + cmdsize > len(data):
            raise ValueError("load command inválido")
        commands.append((pos, cmd, cmdsize))
        if cmd == LC_SEGMENT_64 and cmdsize >= SEGMENT64_SIZE:
            nsects = struct.unpack_from("<I", data, pos + 64)[0]
            sect = pos + SEGMENT64_SIZE
            for _ in range(nsects):
                if sect + SECTION64_SIZE > pos + cmdsize:
                    break
                file_offset = struct.unpack_from("<I", data, sect + 48)[0]
                if file_offset > 0:
                    first_section_offset = min(first_section_offset, file_offset)
                sect += SECTION64_SIZE
        if cmd in (LC_LOAD_DYLIB, LC_LOAD_WEAK_DYLIB) and cmdsize >= 24:
            nameoff = struct.unpack_from("<I", data, pos + 8)[0]
            start = pos + nameoff
            end = data.find(b"\0", start, pos + cmdsize)
            if end >= 0:
                dylibs.append(data[start:end].decode("utf-8", "replace"))
        pos += cmdsize
    return data, ncmds, sizeofcmds, first_section_offset, dylibs


def inject(path: str, install_name: str, output: str | None):
    data, ncmds, sizeofcmds, first_section_offset, dylibs = parse(path)
    if install_name in dylibs:
        if output and os.path.abspath(output) != os.path.abspath(path):
            open(output, "wb").write(data)
        print(f"already-present: {install_name}")
        return

    raw_name = install_name.encode("utf-8") + b"\0"
    cmdsize = align(24 + len(raw_name), 8)
    command = bytearray(cmdsize)
    struct.pack_into("<IIIIII", command, 0, LC_LOAD_DYLIB, cmdsize, 24, 2, 0x00010000, 0x00010000)
    command[24:24 + len(raw_name)] = raw_name

    insert_at = HEADER64_SIZE + sizeofcmds
    available = first_section_offset - insert_at
    if available < cmdsize:
        raise ValueError(f"sem header padding suficiente: precisa {cmdsize} bytes, disponível {available}")
    if any(data[insert_at:insert_at + cmdsize]):
        raise ValueError("header padding não está zerado; recusando sobrescrever dados")

    data[insert_at:insert_at + cmdsize] = command
    struct.pack_into("<I", data, 16, ncmds + 1)
    struct.pack_into("<I", data, 20, sizeofcmds + cmdsize)
    target = output or path
    open(target, "wb").write(data)
    print(f"injected: {install_name}")
    print(f"load-commands: {ncmds} -> {ncmds + 1}")
    print(f"sizeofcmds: {sizeofcmds} -> {sizeofcmds + cmdsize}")
    print(f"header-padding-left: {available - cmdsize}")


def main():
    p = argparse.ArgumentParser()
    p.add_argument("macho")
    p.add_argument("install_name")
    p.add_argument("-o", "--output")
    args = p.parse_args()
    try:
        inject(args.macho, args.install_name, args.output)
    except Exception as exc:
        print(f"erro: {exc}", file=sys.stderr)
        return 2
    return 0

if __name__ == "__main__":
    raise SystemExit(main())
