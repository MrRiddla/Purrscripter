"""Run by Setup, with documents\\venv: fetches the reading and straightening models into the folder given.
Only the models named here. LegereOCR's own downloader with no names would fetch every language."""
import shutil, sys, time
from pathlib import Path

LEGERE = ["det_v6_tiny", "rec_v6_medium", "rec_latin", "ori_linea", "ori_pagina", "layout_v3", "uvdoc"]

models = Path(sys.argv[1])

from legereocr.motores.descarga import descargar_todo
for attempt in range(3):                             # a dropped connection is common; what arrived is kept
    done = descargar_todo(str(models / "legere"), claves=LEGERE)
    if not done["errores"]: break
    print("Trying the missing ones again in 20 seconds...", flush=True)
    time.sleep(20)
if done["errores"] or done["charset"].get("faltantes"):
    sys.exit(f"Some reading models did not download: {done['errores'] or done['charset']['faltantes']}")

from flattener.scan.download import MODEL_FILES, download_bundle
for attempt in range(3):
    try:
        source = download_bundle("onnx").parent
        break
    except Exception:
        if attempt == 2: raise
        time.sleep(20)
target = models / "flattener"
target.mkdir(parents=True, exist_ok=True)
for name in reversed(MODEL_FILES["onnx"]):           # the manifest last: it marks the set as whole
    shutil.copyfile(source / name, target / name)
