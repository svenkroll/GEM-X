#!/usr/bin/env bash
# Mietet die billigste passende GPU auf vast.ai, startet das Image und wartet auf SSH.
# Ab dem Erfolg dieses Skripts kostet die Instanz Geld, bis vast_down.sh laeuft.
# Aufruf: ./vast_up.sh
. "$(dirname "$0")/common.sh"

[ -f "$SSH_KEY" ] || die "SSH-Schluessel nicht gefunden: $SSH_KEY"
OLD="$(instance_id)"
[ -z "$OLD" ] || die "Es ist schon Instanz $OLD vermerkt. Erst ./vast_down.sh, oder .state/instance_id loeschen, falls sie nicht mehr existiert."

info "Suche Angebot: $VAST_QUERY dph<=$MAX_DPH"
OFFERS="$(vastai search offers "$VAST_QUERY dph<=$MAX_DPH" --order 'dph_total' --limit 5 --raw)"
OFFER_ID="$(printf '%s' "$OFFERS" | json "(lambda o: o[0]['id'] if o else '')(d.get('offers', []) if isinstance(d, dict) else d)")"
[ -n "$OFFER_ID" ] || die "Kein Angebot gefunden. MAX_DPH erhoehen oder VAST_QUERY lockern (config.env)."
printf '%s' "$OFFERS" | python3 -c "
import json,sys
d = json.load(sys.stdin)
for o in (d.get('offers', []) if isinstance(d, dict) else d):
    print('   %-10s %-14s %5.0f GB VRAM  %.3f \$/h  %s' % (o['id'], o.get('gpu_name'), o.get('gpu_ram',0)/1024, o.get('dph_total',0), o.get('geolocation','')))"
info "Nehme Angebot $OFFER_ID"

CREATED="$(vastai create instance "$OFFER_ID" --image "$IMAGE" --disk "$DISK_GB" --ssh --direct --onstart-cmd 'touch /root/.no_auto_tmux' --label gemx --raw)"
ID="$(printf '%s' "$CREATED" | json "d.get('new_contract','')")"
[ -n "$ID" ] || die "Instanz nicht erstellt: $CREATED"
echo "$ID" > "$STATE/instance_id"
info "Instanz $ID erstellt. Warte auf Start (Image wird gezogen, bis zu $((BOOT_TIMEOUT/60)) Minuten)."

abort() { info "Abbruch, zerstoere Instanz $ID"; "$HERE/vast_down.sh" || true; exit 1; }
trap abort INT TERM

T0=$(date +%s)
LAST=""
while true; do
  STATUS="$(vastai show instance "$ID" --raw 2>/dev/null | json "(d.get('actual_status') or 'unbekannt') + '|' + str(d.get('status_msg') or '')[:80]" || echo "unbekannt|")"
  [ "$STATUS" = "$LAST" ] || info "Status: $STATUS"
  LAST="$STATUS"
  case "${STATUS%%|*}" in
    running) break ;;
    exited|offline) info "Instanz ist ${STATUS%%|*}."; abort ;;
  esac
  [ $(( $(date +%s) - T0 )) -lt "$BOOT_TIMEOUT" ] || { info "Start dauert zu lange."; abort; }
  sleep 10
done

info "Laeuft. Warte auf SSH."
for _ in $(seq 1 30); do
  if load_ssh 2>/dev/null && rsh true 2>/dev/null; then OK=1; break; fi
  sleep 6
done
[ "${OK:-0}" = "1" ] || { info "SSH nicht erreichbar. Ist der oeffentliche Schluessel im vast.ai-Konto hinterlegt?"; abort; }
trap - INT TERM

rsh 'nvidia-smi --query-gpu=name,memory.total,driver_version --format=csv,noheader; gem-infer --help >/dev/null && echo "gem-infer ok"'
info "Bereit: ssh -i $SSH_KEY -p $SSH_PORT root@$SSH_HOST"
info "Nicht vergessen: ./vast_down.sh beendet die Abrechnung."
