#!/usr/bin/env bash
# Gemeinsame Funktionen. Wird von den anderen Skripten per "source" geladen.
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
STATE="$HERE/.state"
RUNS="$(cd "$HERE/.." && pwd)/runs"
mkdir -p "$STATE"

die()  { echo "FEHLER: $*" >&2; exit 1; }
info() { echo "[$(date +%H:%M:%S)] $*"; }
need() { command -v "$1" >/dev/null 2>&1 || die "$1 fehlt. $2"; }

[ -f "$HERE/config.env" ] || die "config.env fehlt. Vorlage kopieren: cp $HERE/config.env.example $HERE/config.env"
# shellcheck disable=SC1091
. "$HERE/config.env"

: "${IMAGE:?IMAGE in config.env setzen}"
: "${VAST_QUERY:?}" "${MAX_DPH:?}" "${DISK_GB:?}" "${SSH_KEY:?}"
BOOT_TIMEOUT="${BOOT_TIMEOUT:-1200}"
JOB_TIMEOUT="${JOB_TIMEOUT:-3600}"

need vastai  "Installieren: pip install vastai, dann: vastai set api-key <KEY>"
need python3 ""
need ssh ""
need scp ""

json() { python3 -c "import json,sys; d=json.load(sys.stdin); print($1)"; }

instance_id() { [ -s "$STATE/instance_id" ] && cat "$STATE/instance_id" || true; }

# Setzt SSH_HOST und SSH_PORT aus "vastai ssh-url" (ssh://root@host:port)
load_ssh() {
  local id url
  id="$(instance_id)"; [ -n "$id" ] || die "Keine laufende Instanz vermerkt. Erst vast_up.sh."
  url="$(vastai ssh-url "$id" 2>/dev/null | tr -d '[:space:]')"
  case "$url" in ssh://*) ;; *) die "Keine SSH-Adresse fuer Instanz $id (noch nicht bereit?): $url" ;; esac
  url="${url#ssh://}"; url="${url#root@}"
  SSH_HOST="${url%%:*}"; SSH_PORT="${url##*:}"
  SSH_OPTS=(-i "$SSH_KEY" -p "$SSH_PORT" -o StrictHostKeyChecking=accept-new
            -o UserKnownHostsFile="$STATE/known_hosts" -o ConnectTimeout=15
            -o ServerAliveInterval=30 -o LogLevel=ERROR)
  SCP_OPTS=(-i "$SSH_KEY" -P "$SSH_PORT" -o StrictHostKeyChecking=accept-new
            -o UserKnownHostsFile="$STATE/known_hosts" -o ConnectTimeout=15 -o LogLevel=ERROR)
}
rsh() { ssh "${SSH_OPTS[@]}" "root@$SSH_HOST" "$@"; }
