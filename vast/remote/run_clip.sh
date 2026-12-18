#!/usr/bin/env bash
# Laeuft AUF der vast.ai-Instanz. Ein Video rein, Koerper (und Haende) raus.
#
# Aufruf: run_clip.sh VIDEO [START_SEK] [DAUER_SEK]
# Umgebung (alle optional):
#   HANDS=auto|1|0        Haende mitrechnen (auto: nur wenn Gewichte ladbar)   Standard auto
#   DETECTOR=auto|cuda|cpu  Personen-/Hand-Detektor (auto: GPU, sonst CPU)     Standard auto
#   CAMERA_MODE=static|background|vipe|provided                              Standard static
#   RENDER=1|0            Kontrollvideos (CPU-Renderer, kostet Minuten)       Standard 1
#   RENDER_WIDTH=960      Breite der Kontrollvideos
#   SMOOTH_HAND=1|0       Hand-Parameter zeitlich glaetten                    Standard 1
#   OUT=/workspace/job/out
#
# Ergebnis in $OUT:
#   clip_30fps.mp4   der ausgewertete Ausschnitt, 30 fps. DIESE Datei ist die
#                    gemeinsame Zeitachse: Frame n hier = Frame n in motion/hands.
#                    Gesichts-Capture (video_to_arkit_csv.py) auf dieselbe Datei laufen lassen.
#   motion.pt/.npz   Koerper (SOMA 77 Gelenke, Kamera- und Welt-Parameter, mit Contact/IK)
#   hands.pt/.npz    Haende pro Frame (falls HANDS aktiv)
#   *_keys.json      Aufbau der .pt-Dateien (Schluessel, Formen)
#   render_*/        Kontrollvideos
#   job.json         Zeiten, GPU, Speicher-Spitze
set -uo pipefail

VIDEO="${1:?Aufruf: run_clip.sh VIDEO [START] [DAUER]}"
START="${2:-0}"
DUR="${3:-}"
HANDS="${HANDS:-auto}"
DETECTOR="${DETECTOR:-auto}"
CAMERA_MODE="${CAMERA_MODE:-static}"
RENDER="${RENDER:-1}"
RENDER_WIDTH="${RENDER_WIDTH:-960}"
SMOOTH_HAND="${SMOOTH_HAND:-1}"
GEMX_HOME="${GEMX_HOME:-/workspace}"
OUT="${OUT:-$GEMX_HOME/job/out}"
W="$GEMX_HOME/weights"
S="$GEMX_HOME/assets/soma"
export GEMX_HOME TORCH_ALLOW_TF32_CUBLAS_OVERRIDE=0

mkdir -p "$OUT"
rm -f "$OUT/DONE" "$OUT/FAILED"
fail() { echo "[run] FEHLER: $*"; echo "$*" > "$OUT/FAILED"; exit 1; }
step() { echo; echo "[run] === $* ($(date +%H:%M:%S)) ==="; }
T0=$(date +%s)

[ -f "$VIDEO" ] || fail "Video nicht gefunden: $VIDEO"

step "GPU"
nvidia-smi --query-gpu=name,memory.total,driver_version --format=csv,noheader || fail "keine NVIDIA-GPU sichtbar"
python -c "import torch; assert torch.cuda.is_available(), 'CUDA nicht verfuegbar'; print('torch', torch.__version__, 'cuda', torch.version.cuda)" \
  || fail "PyTorch sieht die GPU nicht (Treiber zu alt fuer dieses Image?)"
# Speicherverbrauch mitschreiben, damit wir wissen, wie viel VRAM wirklich noetig ist
( while true; do nvidia-smi --query-gpu=memory.used --format=csv,noheader,nounits; sleep 2; done ) > "$OUT/vram.log" 2>/dev/null &
VRAM_PID=$!
trap 'kill $VRAM_PID 2>/dev/null' EXIT

step "Gewichte"
/opt/gemx/fetch_weights.sh body || fail "Koerper-Gewichte nicht ladbar"
if [ "$HANDS" != "0" ]; then
  if /opt/gemx/fetch_weights.sh hands; then
    HANDS=1
  elif [ "$HANDS" = "1" ]; then
    fail "Hand-Gewichte nicht ladbar (Zugang zu nvidia/EgoHand-v1 und RT-DETR-Hand-Detector-v1 im HF-Konto?)"
  else
    echo "[run] Hand-Gewichte nicht ladbar, rechne nur den Koerper."
    HANDS=0
  fi
fi

step "Detektor (ONNX Runtime)"
# Auf der CPU braucht der Personen-Detektor viele Minuten pro Clip. Hier wird
# probiert, ob ONNX Runtime das Modell wirklich auf die GPU legen kann.
DET_DEVICE=cpu
if [ "$DETECTOR" != "cpu" ]; then
  if python - "$W/yolox_humanart.onnx" <<'PY'
import sys
import torch  # zuerst: laedt die CUDA-Bibliotheken aus den PyTorch-Paketen
import onnxruntime as ort

if "CUDAExecutionProvider" not in ort.get_available_providers():
    sys.exit(f"onnxruntime {ort.__version__} hat keinen CUDAExecutionProvider (CPU-Paket installiert?)")
session = ort.InferenceSession(
    sys.argv[1], providers=[("CUDAExecutionProvider", {"device_id": 0}), "CPUExecutionProvider"]
)
if "CUDAExecutionProvider" not in session.get_providers():
    sys.exit(f"onnxruntime {ort.__version__}: CUDA-Provider nicht aktiv (CUDA-/cuDNN-Bibliotheken nicht gefunden?)")
print("onnxruntime", ort.__version__, "Detektor laeuft auf der GPU")
PY
  then
    DET_DEVICE=cuda
  elif [ "$DETECTOR" = "cuda" ]; then
    fail "Detektor laeuft nicht auf der GPU (DETECTOR=cuda verlangt es)"
  else
    echo "[run] WARNUNG: Detektor laeuft nicht auf der GPU, rechne ihn auf der CPU (langsam)."
  fi
fi
echo "[run] Detektor: $DET_DEVICE"
# motion-video nimmt das Geraet des Detektors aus der Konfiguration. Kopie im selben
# Ordner, weil die Pfade darin relativ zur Datei gelten.
CFG="$W/body_video_native77_run.yaml"
python - "$W/body_video_native77.yaml" "$CFG" "$DET_DEVICE" <<'PY' || fail "Konfiguration nicht schreibbar"
import sys
from omegaconf import OmegaConf

config = OmegaConf.load(sys.argv[1])
config.detector.device = sys.argv[3]
OmegaConf.save(config, sys.argv[2])
PY

step "Ausschnitt auf 30 fps normalisieren"
SRC_DUR=$(ffprobe -v error -show_entries format=duration -of default=nk=1:nw=1 "$VIDEO")
DUR=$(python - "$SRC_DUR" "$START" "${DUR:-}" <<'PY'
import sys
src, start = float(sys.argv[1]), float(sys.argv[2])
want = float(sys.argv[3]) if sys.argv[3] else src - start
dur = min(want, src - start, 60.0)          # motion-video nimmt hoechstens 60 s
print(f"{int(dur * 30) / 30:.4f}")          # auf ganze 30-fps-Frames abrunden
PY
) || fail "Dauer nicht berechenbar"
echo "[run] Quelle ${SRC_DUR}s, nehme ab ${START}s fuer ${DUR}s"
CLIP="$OUT/clip_30fps.mp4"
ffmpeg -y -loglevel error -ss "$START" -i "$VIDEO" -t "$DUR" \
  -vf "fps=30" -c:v libx264 -preset veryfast -crf 16 -pix_fmt yuv420p -movflags +faststart -an "$CLIP" \
  || fail "ffmpeg konnte den Ausschnitt nicht erzeugen"
FRAMES=$(ffprobe -v error -select_streams v:0 -count_frames -show_entries stream=nb_read_frames -of default=nk=1:nw=1 "$CLIP")
echo "[run] $CLIP: $FRAMES Frames"

step "Koerper (Body Motion native77, Kamera: $CAMERA_MODE)"
TB=$(date +%s)
cd "$GEMX_HOME" || fail "Arbeitsordner fehlt"
gem-infer motion-video --task body --input "$CLIP" \
  --config "$CFG" \
  --start 0 --duration "$DUR" --camera-mode "$CAMERA_MODE" \
  --device cuda --postprocess --soma-assets "$S" \
  --output "$OUT/motion.pt" || fail "motion-video fehlgeschlagen"
BODY_S=$(( $(date +%s) - TB ))

HAND_S=0
if [ "$HANDS" = "1" ]; then
  step "Haende (Hand Pose pro Frame, Sicht von aussen)"
  TH=$(date +%s)
  SMOOTH_FLAG="--smooth-hand"; [ "$SMOOTH_HAND" = "1" ] || SMOOTH_FLAG="--no-smooth-hand"
  if gem-infer pose-video --task hand --input "$CLIP" \
      --hand-detector "$W/hand_detector.onnx" --detector-device "$DET_DEVICE" \
      --hand-view exo $SMOOTH_FLAG \
      --checkpoint "$W/egohand_s060000.ckpt" --soma-assets "$S" \
      --device cuda --output "$OUT/hands.pt"; then
    HAND_S=$(( $(date +%s) - TH ))
  else
    echo "[run] Haende fehlgeschlagen, Koerper-Ergebnis bleibt gueltig."
    HANDS=0
  fi
fi

step "Export nach NPZ"
python /opt/gemx/export_npz.py "$OUT/motion.pt" || echo "[run] Export motion fehlgeschlagen"
[ "$HANDS" = "1" ] && { python /opt/gemx/export_npz.py "$OUT/hands.pt" || echo "[run] Export hands fehlgeschlagen"; }

if [ "$RENDER" = "1" ]; then
  step "Kontrollvideos (CPU-Renderer)"
  gem-render --task body --input "$OUT/motion.pt" --soma-assets "$S" --device cuda \
    --source-video "$CLIP" --width "$RENDER_WIDTH" --output-dir "$OUT/render_body" \
    || echo "[run] Rendern Koerper fehlgeschlagen (Ergebnisse bleiben gueltig)"
  if [ "$HANDS" = "1" ]; then
    gem-render --task hand --input "$OUT/hands.pt" --width "$RENDER_WIDTH" --output-dir "$OUT/render_hands" \
      || echo "[run] Rendern Haende fehlgeschlagen (Ergebnisse bleiben gueltig)"
  fi
fi

kill $VRAM_PID 2>/dev/null
python - "$OUT" "$START" "$DUR" "$FRAMES" "$BODY_S" "$HAND_S" "$HANDS" "$CAMERA_MODE" "$(( $(date +%s) - T0 ))" "$DET_DEVICE" <<'PY'
import json, subprocess, sys
out, start, dur, frames, body_s, hand_s, hands, cam, total, detector = sys.argv[1:]
try:
    vram = max(int(x) for x in open(f"{out}/vram.log").read().split() if x.isdigit())
except Exception:
    vram = None
gpu = subprocess.run(["nvidia-smi", "--query-gpu=name,memory.total", "--format=csv,noheader"],
                     capture_output=True, text=True).stdout.strip()
json.dump({
    "source_start_s": float(start), "duration_s": float(dur), "frames_30fps": int(frames),
    "camera_mode": cam, "hands": hands == "1", "detector_device": detector,
    "seconds_body": int(body_s), "seconds_hands": int(hand_s), "seconds_total": int(total),
    "gpu": gpu, "vram_peak_mib": vram,
}, open(f"{out}/job.json", "w"), indent=2)
print(open(f"{out}/job.json").read())
PY
rm -f "$OUT/vram.log"

step "Fertig"
ls -lh "$OUT"
touch "$OUT/DONE"
