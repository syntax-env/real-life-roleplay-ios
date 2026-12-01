#@category ZonaApple
# Ghidra Jython script: exports all user-defined/analysis function names and data labels
# from the currently opened GTA SA iOS program to JSON for offline comparison.
import json, os
from ghidra.program.model.symbol import SourceType

out = askFile("Salvar mapa Zona Apple", "Salvar").getAbsolutePath()
fm = currentProgram.getFunctionManager()
sm = currentProgram.getSymbolTable()

functions = []
it = fm.getFunctions(True)
while it.hasNext():
    f = it.next()
    name = f.getName()
    src = str(f.getSymbol().getSource())
    if src != "DEFAULT":
        functions.append({
            "name": name,
            "address": "0x" + f.getEntryPoint().toString(),
            "source": src,
            "signature": f.getSignature().getPrototypeString()
        })

labels = []
sit = sm.getAllSymbols(True)
while sit.hasNext():
    s = sit.next()
    if str(s.getSource()) == "DEFAULT":
        continue
    if s.getSymbolType().toString() == "Function":
        continue
    labels.append({
        "name": s.getName(),
        "address": "0x" + s.getAddress().toString(),
        "type": s.getSymbolType().toString(),
        "source": str(s.getSource())
    })

obj = {
    "program": currentProgram.getName(),
    "image_base": "0x" + currentProgram.getImageBase().toString(),
    "functions": functions,
    "labels": labels
}
with open(out, "w") as fp:
    json.dump(obj, fp, indent=2, sort_keys=True)
print("Zona Apple: exported %d functions and %d labels to %s" % (len(functions), len(labels), out))
