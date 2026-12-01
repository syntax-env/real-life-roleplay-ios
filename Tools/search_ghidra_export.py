#!/usr/bin/env python3
import json, re, sys
from pathlib import Path
if len(sys.argv)<3:
    print("uso: search_ghidra_export.py mapa.json termo [termo...]"); raise SystemExit(2)
d=json.loads(Path(sys.argv[1]).read_text())
terms=[x.lower() for x in sys.argv[2:]]
rows=d.get("functions",[])+d.get("labels",[])
for r in rows:
    hay=(r.get("name","")+" "+r.get("signature","")+" "+r.get("type","")).lower()
    if any(t in hay for t in terms):
        print(f"{r.get('address','?'):18} {r.get('name','?')}  {r.get('signature',r.get('type',''))}")
