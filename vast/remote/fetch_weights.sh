#!/usr/bin/env bash
# Laedt Gewichte und SOMA-Assets auf die Instanz (einmal pro Instanz).
# Aufruf: fetch_weights.sh [body|hands|all]     Standard: all
# Token:  HF_TOKEN in der Umgebung oder in /root/.hf_token
# Ziel:   $GEMX_HOME/weights und $GEMX_HOME/assets/soma   (Standard /workspace)
set -euo pipefail

WHAT="${1:-all}"
GEMX_HOME="${GEMX_HOME:-/workspace}"
W="$GEMX_HOME/weights"
S="$GEMX_HOME/assets/soma"
mkdir -p "$W" "$S"

if [ -z "${HF_TOKEN:-}" ] && [ -s /root/.hf_token ]; then
  HF_TOKEN="$(cat /root/.hf_token)"
fi
export HF_TOKEN="${HF_TOKEN:-}"
[ -n "$HF_TOKEN" ] || echo "[fetch] Hinweis: kein HF_TOKEN gesetzt. Oeffentliche Dateien gehen evtl. trotzdem, das Hand-Modell nicht."

hf_get() {  # repo, Zielordner, Dateien...   optional REV=...
  local repo="$1" dest="$2"; shift 2
  local missing=()
  for f in "$@"; do [ -s "$dest/$f" ] || missing+=("$f"); done
  if [ "${#missing[@]}" -eq 0 ]; then echo "[fetch] $repo: vorhanden"; return 0; fi
  echo "[fetch] $repo: lade ${missing[*]}"
  if [ -n "${REV:-}" ]; then
    hf download "$repo" "${missing[@]}" --revision "$REV" --local-dir "$dest"
  else
    hf download "$repo" "${missing[@]}" --local-dir "$dest"
  fi
}

fetch_body() {
  # Body Motion native77 samt Feature-Modell, ViTPose und Video-Konfiguration
  hf_get nvidia/GEM-X "$W" \
    body_s240000.ckpt body_config.json vitpose.pth body_video_native77.yaml \
    motion_native77_e774_s292175.ckpt motion_stats_raw.npz motion_native77.yaml

  # Personen-Detektor (YOLOX-X HumanArt, OpenMMLab)
  if [ ! -s "$W/yolox_humanart.onnx" ]; then
    echo "[fetch] YOLOX Personen-Detektor"
    curl --fail --location --silent --show-error \
      https://download.openmmlab.com/mmpose/v1/projects/rtmposev1/onnx_sdk/yolox_x_8xb8-300e_humanart-a39d44ed.zip \
      --output "$W/yolox_humanart.zip"
    python - "$W" <<'PY'
import sys
from pathlib import Path
from shutil import copyfileobj
from zipfile import ZipFile

w = Path(sys.argv[1])
with ZipFile(w / "yolox_humanart.zip") as archive:
    member = next(n for n in archive.namelist() if n.endswith("/end2end.onnx"))
    with archive.open(member) as src, (w / "yolox_humanart.onnx").open("wb") as dst:
        copyfileobj(src, dst)
PY
    rm -f "$W/yolox_humanart.zip"
  fi

  # SOMA 0.3.3: Rig, Form, Korrektur-Gewichte (fuer Contact/IK und Rendern)
  REV=v0.3.3 hf_get nvidia/SOMA-X "$S" \
    SOMA_neutral.npz SOMA_template_rig.usda SOMA_procedural_transforms.json correctives_model.pt
}

fetch_hands() {
  # Zugang zu beiden Repos muss im Hugging-Face-Konto freigeschaltet sein.
  hf_get nvidia/EgoHand-v1 "$W" egohand_s060000.ckpt
  hf_get nvidia/RT-DETR-Hand-Detector-v1 "$W" hand_detector.onnx
  REV=v0.3.3 hf_get nvidia/SOMA-X "$S" \
    SOMA_neutral.npz SOMA_template_rig.usda SOMA_procedural_transforms.json \
    SOMAHand.npz MHR/mhr_model_lod1.pt MHR/base_body_lod1.obj MHR/SOMA_wrap_lod1.obj
}

case "$WHAT" in
  body)  fetch_body ;;
  hands) fetch_hands ;;
  all)   fetch_body; fetch_hands ;;
  *) echo "Aufruf: fetch_weights.sh [body|hands|all]"; exit 2 ;;
esac

echo "[fetch] fertig. Belegung:"
du -sh "$W" "$S" 2>/dev/null || true
