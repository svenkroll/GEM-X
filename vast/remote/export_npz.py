#!/usr/bin/env python3
"""Wandelt eine GEM-Ausgabe (.pt) in .npz plus eine lesbare Schluessel-Liste um.

Blender bringt kein PyTorch mit. Die .npz laesst sich dort mit numpy lesen.

Aufruf: export_npz.py datei.pt [--all]
  ohne --all bleiben sehr grosse Felder weg (Mesh-Punkte, Query-Tokens,
  Bild-Features). Sie stehen weiter in der .pt.

Ergebnis neben der Eingabe:
  <name>.npz        alle Tensoren, Schluessel = Pfad mit "/" (z.B. "pred_soma_params_global/body_pose")
  <name>_keys.json  Aufbau: Pfad -> Form/Typ, dazu alle Nicht-Tensor-Werte (Metadaten)
"""
import json
import sys
from pathlib import Path

import numpy as np
import torch

SKIP_HINTS = ("vertices", "faces", "query", "f_imgseq", "token", "feature")
MAX_BYTES = 64 * 1024 * 1024


def walk(obj, prefix, arrays, meta, keep_all):
    if isinstance(obj, torch.Tensor):
        a = obj.detach().cpu()
        if a.dtype == torch.bfloat16:
            a = a.float()
        a = a.numpy()
        info = {"shape": list(a.shape), "dtype": str(a.dtype)}
        big = a.nbytes > MAX_BYTES or any(h in prefix.lower() for h in SKIP_HINTS)
        if big and not keep_all:
            info["exported"] = False
        else:
            arrays[prefix] = a
        meta[prefix] = info
    elif isinstance(obj, np.ndarray):
        arrays[prefix] = obj
        meta[prefix] = {"shape": list(obj.shape), "dtype": str(obj.dtype)}
    elif isinstance(obj, dict):
        for k, v in obj.items():
            walk(v, f"{prefix}/{k}" if prefix else str(k), arrays, meta, keep_all)
    elif isinstance(obj, (list, tuple)):
        if len(obj) <= 64 and all(isinstance(x, (str, int, float, bool, type(None))) for x in obj):
            meta[prefix] = list(obj)
        else:
            meta[prefix] = {"list_len": len(obj)}
            for i, v in enumerate(obj):
                walk(v, f"{prefix}/{i}", arrays, meta, keep_all)
    elif isinstance(obj, (str, int, float, bool)) or obj is None:
        meta[prefix] = obj
    else:
        meta[prefix] = {"type": type(obj).__name__, "repr": repr(obj)[:200]}


def main():
    if len(sys.argv) < 2:
        sys.exit(__doc__)
    src = Path(sys.argv[1])
    keep_all = "--all" in sys.argv[2:]
    try:
        data = torch.load(src, map_location="cpu", weights_only=True)
    except Exception:
        # eigene, gerade selbst erzeugte Datei: volle Deserialisierung ist hier in Ordnung
        data = torch.load(src, map_location="cpu", weights_only=False)
    arrays, meta = {}, {}
    walk(data, "", arrays, meta, keep_all)
    np.savez_compressed(src.with_suffix(".npz"), **arrays)
    keys = src.with_name(src.stem + "_keys.json")
    keys.write_text(json.dumps(meta, indent=1, default=str))
    skipped = [k for k, v in meta.items() if isinstance(v, dict) and v.get("exported") is False]
    print(f"{src.name}: {len(arrays)} Felder -> {src.with_suffix('.npz').name}, Aufbau -> {keys.name}")
    if skipped:
        print(f"  nicht exportiert (gross): {len(skipped)} Felder, mit --all erzwingen")


if __name__ == "__main__":
    main()
