#!/usr/bin/env bash
# Zerstoert die vermerkte Instanz. Danach faellt nichts mehr an, alle Daten dort sind weg.
# Aufruf: ./vast_down.sh
. "$(dirname "$0")/common.sh"

ID="$(instance_id)"
if [ -z "$ID" ]; then
  info "Keine Instanz vermerkt. Laufende Instanzen laut vast.ai:"
  vastai show instances || true
  exit 0
fi

info "Zerstoere Instanz $ID"
vastai destroy instance "$ID" || true
sleep 3
LEFT="$(vastai show instances --raw 2>/dev/null | json "'ja' if any(str(i.get('id')) == '$ID' for i in d) else ''" || echo "?")"
if [ -z "$LEFT" ]; then
  rm -f "$STATE/instance_id" "$STATE/known_hosts"
  info "Instanz $ID ist weg."
else
  die "Instanz $ID steht noch in der Liste. Bitte auf https://cloud.vast.ai/instances/ pruefen und dort loeschen."
fi
