#!/usr/bin/env python3
"""ESign / W^X-safe static ARM64 Mach-O trampoline patcher for GTA SA iOS 2.2.21.

Why this exists:
  Non-jailbroken iOS (ESign / AltStore / Apple Dev certs) enforces W^X code signing,
  so runtime mprotect(PROT_WRITE|PROT_EXEC) and ShadowHook/Dobby inline hooks crash.

How this works (zero runtime code writes):
  1. Verifies the Mach-O 64-bit ARM64 binary has unused zero-padding at the end of
     __TEXT (executable) and unused zero-initialized space at the end of __DATA (RW).
  2. Writes a compact RLHK descriptor header + 24-byte W^X dispatch stubs into __TEXT:
       ADRP X16, data_slot@PAGE
       LDR  X16, [X16, data_slot@PAGEOFF]
       CBZ  X16, +8            ; if runtime hook not installed -> run original
       BR   X16                ; jump to libZonaAppleRuntime.dylib hook
       <original insn0>        ; original prologue instruction (position-independent)
       B    target + 4         ; resume original function
  3. Replaces target+0 with a single 4-byte ARM64 `B stub`.
  4. Applies any configured static NOP / RET patches in __TEXT.
  5. File size, segments, and __LINKEDIT offsets remain UNCHANGED -> 100% codesign-safe.

At runtime, GTAIOSStaticHooks::install() only writes a function pointer into writable
__DATA (0x929000+), which is 100% W^X compliant under ESign.
"""
from __future__ import annotations

import argparse
import json
import os
import struct
import sys

MH_MAGIC_64 = 0xFEEDFACF
LC_SEGMENT_64 = 0x19
HEADER64_SIZE = 32
SEGMENT64_SIZE = 72
SECTION64_SIZE = 80

ARM64_NOP = 0xD503201F
ARM64_RET = 0xD65F03C0

RLHK_MAGIC = b"RLHK"
RLHK_VERSION = 1
RLHK_HEADER_FMT = "<4sIIII"  # magic, version, count, data_table_rva, reserved
RLHK_ENTRY_FMT = "<IIII"      # name_hash, target_rva, orig_tramp_rva, data_slot_rva


def fnv1a_32(text: str) -> int:
    h = 0x811C9DC5
    for b in text.encode("utf-8"):
        h ^= b
        h = (h * 0x01000193) & 0xFFFFFFFF
    return h


def is_pc_relative_arm64(insn: int) -> bool:
    """Return True if an ARM64 instruction depends on its PC and cannot be relocated verbatim."""
    # B / BL
    if (insn & 0x7C000000) == 0x14000000:
        return True
    # B.cond / CBZ / CBNZ / TBZ / TBNZ
    if (insn & 0xFF000010) == 0x54000000:
        return True
    if (insn & 0x7E000000) == 0x34000000:
        return True
    if (insn & 0x7E000000) == 0x36000000:
        return True
    # ADR / ADRP
    if (insn & 0x1F000000) == 0x10000000:
        return True
    # LDR (literal)
    if (insn & 0x3B000000) == 0x18000000:
        return True
    return False


def encode_b(pc: int, target: int) -> int:
    delta = target - pc
    if (delta & 3) != 0:
        raise ValueError(f"unaligned branch target 0x{target:x} from 0x{pc:x}")
    imm26 = delta >> 2
    if imm26 < -(1 << 25) or imm26 >= (1 << 25):
        raise ValueError(f"branch out of +-128MB range: 0x{pc:x} -> 0x{target:x}")
    return 0x14000000 | (imm26 & 0x03FFFFFF)


def encode_adrp(pc: int, target: int, reg: int = 16) -> int:
    pc_page = pc & ~0xFFF
    tgt_page = target & ~0xFFF
    imm_pages = (tgt_page - pc_page) >> 12
    if imm_pages < -(1 << 20) or imm_pages >= (1 << 20):
        raise ValueError(f"ADRP out of +-4GB range: 0x{pc:x} -> 0x{target:x}")
    imm = imm_pages & 0x1FFFFF
    immlo = imm & 0x3
    immhi = (imm >> 2) & 0x7FFFF
    return 0x90000000 | (immlo << 29) | (immhi << 5) | (reg & 0x1F)


def encode_ldr_uimm64(rt: int, rn: int, byte_offset: int) -> int:
    if (byte_offset & 7) != 0 or byte_offset < 0 or byte_offset >= 32768:
        raise ValueError(f"invalid 64-bit LDR unsigned offset: {byte_offset}")
    imm12 = byte_offset >> 3
    return 0xF9400000 | (imm12 << 10) | ((rn & 0x1F) << 5) | (rt & 0x1F)


def encode_cbz64(rt: int, byte_delta: int) -> int:
    if (byte_delta & 3) != 0:
        raise ValueError(f"unaligned CBZ delta: {byte_delta}")
    imm19 = (byte_delta >> 2) & 0x7FFFF
    return 0xB4000000 | (imm19 << 5) | (rt & 0x1F)


def encode_br(rn: int) -> int:
    return 0xD61F0000 | ((rn & 0x1F) << 5)


def inspect_segments(data: bytearray):
    magic, _, _, _, ncmds, sizeofcmds, _, _ = struct.unpack_from("<IiiIIIII", data, 0)
    if magic != MH_MAGIC_64:
        raise ValueError(f"expected thin 64-bit Mach-O (0x{MH_MAGIC_64:x}), got 0x{magic:x}")

    pos = HEADER64_SIZE
    text_info = None
    data_info = None
    for _ in range(ncmds):
        cmd, cmdsize = struct.unpack_from("<II", data, pos)
        if cmd == LC_SEGMENT_64 and cmdsize >= SEGMENT64_SIZE:
            segname = data[pos + 8:pos + 24].split(b"\0", 1)[0].decode("ascii", "replace")
            vmaddr, vmsize, fileoff, filesize = struct.unpack_from("<QQQQ", data, pos + 24)
            nsects = struct.unpack_from("<I", data, pos + 64)[0]
            max_file_end = fileoff
            max_vm_end = vmaddr
            spos = pos + SEGMENT64_SIZE
            for _ in range(nsects):
                s_addr, s_size = struct.unpack_from("<QQ", data, spos + 32)
                s_off = struct.unpack_from("<I", data, spos + 48)[0]
                if s_off > 0:
                    max_file_end = max(max_file_end, s_off + s_size)
                max_vm_end = max(max_vm_end, s_addr + s_size)
                spos += SECTION64_SIZE
            if segname == "__TEXT":
                text_info = {
                    "vmaddr": vmaddr,
                    "vmsize": vmsize,
                    "fileoff": fileoff,
                    "filesize": filesize,
                    "cave_start": (max_file_end + 15) & ~15,
                    "cave_end": fileoff + filesize,
                }
            elif segname == "__DATA":
                data_info = {
                    "vmaddr": vmaddr,
                    "vmsize": vmsize,
                    "fileoff": fileoff,
                    "filesize": filesize,
                    "rw_cave_rva": ((max_vm_end - 0x100000000) + 0xFFF) & ~0xFFF,
                    "rw_end_rva": (vmaddr + vmsize) - 0x100000000,
                }
        pos += cmdsize

    if not text_info or not data_info:
        raise ValueError("missing __TEXT or __DATA segment in Mach-O")
    return text_info, data_info


def parse_hex(val) -> int:
    if isinstance(val, int):
        return val
    return int(str(val), 0)


def apply_static_hooks(macho_path: str, config_path: str, output_path: str | None) -> None:
    with open(config_path, "r", encoding="utf-8") as f:
        cfg = json.load(f)

    data = bytearray(open(macho_path, "rb").read())
    text_info, data_info = inspect_segments(data)

    cave_start = parse_hex(cfg.get("text_cave_rva", text_info["cave_start"]))
    cave_end = text_info["cave_end"]
    data_table_rva = parse_hex(cfg.get("data_table_rva", data_info["rw_cave_rva"]))
    data_end_rva = data_info["rw_end_rva"]

    if cave_start < text_info["cave_start"] or cave_start >= cave_end:
        raise ValueError(f"text_cave_rva 0x{cave_start:x} outside safe __TEXT tail 0x{text_info['cave_start']:x}..0x{cave_end:x}")
    if data_table_rva < data_info["rw_cave_rva"] or data_table_rva >= data_end_rva:
        raise ValueError(f"data_table_rva 0x{data_table_rva:x} outside safe __DATA tail 0x{data_info['rw_cave_rva']:x}..0x{data_end_rva:x}")

    hooks = [h for h in cfg.get("hooks", []) if h.get("enabled", True)]
    static_patches = [p for p in cfg.get("static_patches", []) if p.get("enabled", True)]

    # Static patches must still be checked/applied when the binary already has
    # an RLHK table.  The old early return made builds silently skip newly
    # added safety patches (including DisableDefaultAnimCallback), leaving the
    # original crash path active in an already-patched gtasa.
    already_patched = data[cave_start:cave_start + 4] == RLHK_MAGIC
    if already_patched:
        print(f"RLHK table already present at 0x{cave_start:x}; verifying static patches")

    # Apply static NOP / RET / byte patches idempotently.  A patch is valid if
    # the original bytes are present or if the requested replacement is already
    # present from an earlier invocation.
    for patch in static_patches:
        name = patch["name"]
        rva = parse_hex(patch["rva"])
        kind = patch["kind"].lower()
        expected = bytes(parse_hex(b) for b in patch.get("expected_bytes", []))
        if kind == "nop":
            count = int(patch.get("count", 1))
            replacement = b"".join(struct.pack("<I", ARM64_NOP) for _ in range(count))
        elif kind == "ret":
            replacement = struct.pack("<I", ARM64_RET)
        elif kind == "bytes":
            replacement = bytes(parse_hex(b) for b in patch["replacement_bytes"])
        else:
            raise ValueError(f"unsupported static patch kind '{kind}'")
        current = bytes(data[rva:rva + len(replacement)])
        if current == replacement:
            print(f"static-already-patched: {name} @ 0x{rva:x}")
            continue
        if expected and current != expected:
            raise ValueError(f"static patch '{name}' signature mismatch at 0x{rva:x}: expected original or replacement")
        data[rva:rva + len(replacement)] = replacement
        print(f"static-patch: {name} @ 0x{rva:x} ({len(replacement)}B)")

    if already_patched:
        out = output_path or macho_path
        open(out, "wb").write(data)
        print(f"verified-existing: {out} (static_patches={len(static_patches)})")
        return

    header_sz = struct.calcsize(RLHK_HEADER_FMT)
    entry_sz = struct.calcsize(RLHK_ENTRY_FMT)
    stub_sz = 24  # 6 ARM64 instructions per hook
    table_bytes = header_sz + len(hooks) * entry_sz
    stubs_start = (cave_start + table_bytes + 15) & ~15
    total_end = stubs_start + len(hooks) * stub_sz

    if total_end > cave_end:
        raise ValueError(f"__TEXT cave too small: need {total_end - cave_start}B, have {cave_end - cave_start}B")
    if data_table_rva + len(hooks) * 8 > data_end_rva:
        raise ValueError("__DATA RW cave too small for hook pointer table")
    if any(data[cave_start:total_end]):
        raise ValueError(f"__TEXT cave 0x{cave_start:x}..0x{total_end:x} is not zeroed; refusing to overwrite")

    # 1. Apply static NOP / RET patches
    for patch in static_patches:
        name = patch["name"]
        rva = parse_hex(patch["rva"])
        kind = patch["kind"].lower()
        expected = bytes(parse_hex(b) for b in patch.get("expected_bytes", []))
        if expected and bytes(data[rva:rva + len(expected)]) != expected:
            raise ValueError(f"static patch '{name}' signature mismatch at 0x{rva:x}")
        if kind == "nop":
            count = int(patch.get("count", 1))
            for i in range(count):
                struct.pack_into("<I", data, rva + i * 4, ARM64_NOP)
            print(f"static-nop: {name} @ 0x{rva:x} x{count}")
        elif kind == "ret":
            struct.pack_into("<I", data, rva, ARM64_RET)
            print(f"static-ret: {name} @ 0x{rva:x}")
        elif kind == "bytes":
            repl = bytes(parse_hex(b) for b in patch["replacement_bytes"])
            data[rva:rva + len(repl)] = repl
            print(f"static-bytes: {name} @ 0x{rva:x} ({len(repl)}B)")
        else:
            raise ValueError(f"unsupported static patch kind '{kind}'")

    # 2. Emit W^X trampoline stubs + RLHK descriptor table
    entries_blob = bytearray()
    for idx, hook in enumerate(hooks):
        name = hook["name"]
        target_rva = parse_hex(hook["rva"])
        expected = bytes(parse_hex(b) for b in hook.get("expected_bytes", []))
        if expected and bytes(data[target_rva:target_rva + len(expected)]) != expected:
            raise ValueError(f"hook '{name}' signature mismatch at 0x{target_rva:x}")

        orig_insn = struct.unpack_from("<I", data, target_rva)[0]
        if is_pc_relative_arm64(orig_insn):
            raise ValueError(f"hook '{name}' @ 0x{target_rva:x} starts with PC-relative insn 0x{orig_insn:08x}; cannot safely relocate 1 insn")

        stub_rva = stubs_start + idx * stub_sz
        orig_tramp_rva = stub_rva + 16
        slot_rva = data_table_rva + idx * 8

        insn0 = encode_adrp(stub_rva + 0, slot_rva, reg=16)
        insn1 = encode_ldr_uimm64(16, 16, slot_rva & 0xFFF)
        insn2 = encode_cbz64(16, 8)  # skip BR X16 -> land on orig_tramp_rva
        insn3 = encode_br(16)
        insn4 = orig_insn
        insn5 = encode_b(orig_tramp_rva + 4, target_rva + 4)

        struct.pack_into("<IIIIII", data, stub_rva, insn0, insn1, insn2, insn3, insn4, insn5)
        struct.pack_into("<I", data, target_rva, encode_b(target_rva, stub_rva))

        entries_blob += struct.pack(RLHK_ENTRY_FMT, fnv1a_32(name), target_rva, orig_tramp_rva, slot_rva)
        print(f"wx-hook[{idx}]: {name} @ 0x{target_rva:x} -> stub 0x{stub_rva:x} (orig=0x{orig_tramp_rva:x}, rw_slot=0x{slot_rva:x})")

    struct.pack_into(RLHK_HEADER_FMT, data, cave_start, RLHK_MAGIC, RLHK_VERSION, len(hooks), data_table_rva, 0)
    data[cave_start + header_sz:cave_start + header_sz + len(entries_blob)] = entries_blob

    out = output_path or macho_path
    open(out, "wb").write(data)
    print(f"patched-ok: {out} (hooks={len(hooks)}, static_patches={len(static_patches)}, text_cave=0x{cave_start:x}..0x{total_end:x}, rw_table=0x{data_table_rva:x})")


def main() -> int:
    ap = argparse.ArgumentParser(description="Apply W^X-safe static ARM64 hooks to GTA SA iOS Mach-O")
    ap.add_argument("macho", help="Path to decrypted thin ARM64 gtasa Mach-O binary")
    ap.add_argument("config", help="Path to GTAStaticHooks JSON config")
    ap.add_argument("-o", "--output", help="Output Mach-O path (defaults to in-place)")
    args = ap.parse_args()
    try:
        apply_static_hooks(args.macho, args.config, args.output)
    except Exception as exc:
        print(f"error: {exc}", file=sys.stderr)
        return 2
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
