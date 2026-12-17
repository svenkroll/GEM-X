#!/usr/bin/env bash
# Alles in einem: Instanz mieten, Video rechnen, Ergebnisse holen, Instanz zerstoeren.
# Aufruf: ./mocap.sh VIDEO [START_SEK] [DAUER_SEK]
#   KEEP=1 ./mocap.sh ...   laesst die Instanz danach laufen (z.B. fuer weitere Videos mit vast_run.sh)
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
[ -f "${1:-}" ] || { echo "Aufruf: ./mocap.sh VIDEO [START_SEK] [DAUER_SEK]"; exit 2; }

cleanup() {
  if [ "${KEEP:-0}" = "1" ]; then
    echo "KEEP=1: Instanz laeuft weiter und kostet. Beenden mit $HERE/vast_down.sh"
  else
    "$HERE/vast_down.sh" || echo "ACHTUNG: Instanz evtl. nicht zerstoert. Auf https://cloud.vast.ai/instances/ pruefen."
  fi
}
trap cleanup EXIT

"$HERE/vast_up.sh"
"$HERE/vast_run.sh" "$@"
