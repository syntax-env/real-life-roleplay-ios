#!/usr/bin/env python3
import re, sys
from pathlib import Path

if len(sys.argv) != 2:
    print("uso: check_ghidra_lfs.py /caminho/gtasa-ios-ghidra")
    raise SystemExit(2)

root=Path(sys.argv[1])
pointers=[]
real=[]
for p in root.rglob("*"):
    if not p.is_file():
        continue
    try:
        head=p.read_bytes()[:512]
    except OSError:
        continue
    if head.startswith(b"version https://git-lfs.github.com/spec/v1"):
        text=head.decode("utf-8","replace")
        oid=re.search(r"oid sha256:([0-9a-f]{64})",text)
        size=re.search(r"size (\d+)",text)
        pointers.append((p, oid.group(1) if oid else "?", int(size.group(1)) if size else -1))
    elif p.suffix in {".gbf",".ps"}:
        real.append((p,p.stat().st_size))

if pointers:
    print("INCOMPLETO: foram encontrados ponteiros Git LFS em vez dos bancos reais:")
    for p,oid,size in pointers:
        print(f"  {p.relative_to(root)} -> {size:,} bytes  sha256={oid}")
    print("\nBaixe o repositório com Git LFS (git lfs install + git clone / git lfs pull) e rode novamente.")
    raise SystemExit(1)

print(f"OK: nenhum ponteiro Git LFS encontrado. Bancos candidatos reais: {len(real)}")
for p,size in real:
    print(f"  {p.relative_to(root)}  {size:,} bytes")
