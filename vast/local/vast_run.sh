#!/usr/bin/env bash
# Kopiert ein Video auf die laufende Instanz, rechnet Koerper (und Haende), holt die Ergebnisse.
# Aufruf: ./vast_run.sh VIDEO [START_SEK] [DAUER_SEK]
#   Dauer hoechstens 60 s (Grenze von GEM-X). Ohne Angabe: ab START bis Ende, gekappt auf 60 s.
. "$(dirname "$0")/common.sh"

VIDEO="${1:?Aufruf: ./vast_run.sh VIDEO [START_SEK] [DAUER_SEK]}"
START="${2:-0}"
DUR="${3:-}"
[ -f "$VIDEO" ] || die "Video nicht gefunden: $VIDEO"
load_ssh

NAME="$(basename "$VIDEO")"; STEM="${NAME%.*}"
RUN_DIR="$RUNS/${STEM}_$(date +%Y%m%d_%H%M%S)"
mkdir -p "$RUN_DIR"

if [ -n "${HF_TOKEN:-}" ]; then
  printf '%s' "$HF_TOKEN" | rsh 'umask 077; cat > /root/.hf_token'
else
  info "Kein HF_TOKEN gesetzt: Haende werden voraussichtlich uebersprungen."
fi

info "Kopiere $NAME auf die Instanz"
rsh 'rm -rf /workspace/job && mkdir -p /workspace/job/in /workspace/job/out'
scp "${SCP_OPTS[@]}" "$VIDEO" "root@$SSH_HOST:/workspace/job/in/input_video"

info "Starte Lauf (Start ${START}s, Dauer ${DUR:-bis Ende, max. 60}s)"
# Im Hintergrund auf der Instanz, damit ein SSH-Abbruch den Lauf nicht beendet.
rsh "cd /workspace/job && HANDS='${HANDS:-auto}' DETECTOR='${DETECTOR:-auto}' CAMERA_MODE='${CAMERA_MODE:-static}' RENDER='${RENDER:-1}' \
  RENDER_WIDTH='${RENDER_WIDTH:-960}' SMOOTH_HAND='${SMOOTH_HAND:-1}' \
  nohup /opt/gemx/run_clip.sh /workspace/job/in/input_video '$START' '$DUR' > /workspace/job/out/job.log 2>&1 < /dev/null &"

T0=$(date +%s)
SEEN=0
RESULT=""
while true; do
  sleep 10
  # neue Log-Zeilen zeigen
  NEW="$(rsh "tail -n +$((SEEN+1)) /workspace/job/out/job.log 2>/dev/null" || true)"
  if [ -n "$NEW" ]; then
    printf '%s\n' "$NEW"
    SEEN=$(( SEEN + $(printf '%s\n' "$NEW" | wc -l) ))
  fi
  RESULT="$(rsh 'cd /workspace/job/out && { [ -e DONE ] && echo DONE; } || { [ -e FAILED ] && echo FAILED; } || true' || true)"
  [ -z "$RESULT" ] || break
  [ $(( $(date +%s) - T0 )) -lt "$JOB_TIMEOUT" ] || { RESULT="TIMEOUT"; break; }
done

info "Hole Ergebnisse nach $RUN_DIR"
scp -r "${SCP_OPTS[@]}" "root@$SSH_HOST:/workspace/job/out/." "$RUN_DIR/" || info "Kopieren unvollstaendig."
rm -f "$RUN_DIR/DONE"

case "$RESULT" in
  DONE)    info "Fertig. Ergebnisse: $RUN_DIR"; ls -lh "$RUN_DIR" ;;
  FAILED)  die "Lauf fehlgeschlagen: $(cat "$RUN_DIR/FAILED" 2>/dev/null). Log: $RUN_DIR/job.log" ;;
  *)       die "Zeitgrenze erreicht ($JOB_TIMEOUT s). Log: $RUN_DIR/job.log" ;;
esac
