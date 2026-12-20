#!/bin/sh
# Turns on NAFAR's free, self-hosted video (MediaMTX + FFmpeg + Caddy + local disk) in .env.
# Safe to run again. Secrets are generated here, written to .env only, never printed.
#
#   ./install-video.sh live.<domain> <server public IP> [--shared-proxy]
#
# --shared-proxy: the HTTPS proxy is a Caddy shared with another project (see deploy/README.md).
set -eu
cd "$(dirname "$0")"

LIVE_HOST="${1:-}"; PUBLIC_IP="${2:-}"; SHARED="${3:-}"
if [ -z "$LIVE_HOST" ] || [ -z "$PUBLIC_IP" ]; then
  echo "Usage: $0 live.<domain> <server public IP> [--shared-proxy]"; exit 1
fi
[ -f .env ] || { echo "No .env here: copy .env.example to .env first."; exit 1; }

cp .env ".env.avant-video.$(date +%Y%m%d%H%M%S)"
chmod 600 .env .env.avant-video.* 2>/dev/null || true

secret() { python3 -c "import secrets; print(secrets.token_urlsafe(36))"; }

# set KEY VALUE: replace the line if present, add it otherwise
set_var() {
  if grep -q "^$1=" .env; then
    python3 - "$1" "$2" <<'PY'
import sys
key, value = sys.argv[1], sys.argv[2]
lines = open(".env").read().splitlines()
lines = [f"{key}={value}" if l.startswith(key + "=") else l for l in lines]
open(".env", "w").write("\n".join(lines) + "\n")
PY
  else
    printf '%s=%s\n' "$1" "$2" >> .env
  fi
}

# keep a secret that is already set
keep_or_new() {
  current="$(grep "^$1=" .env | head -1 | cut -d= -f2- || true)"
  if [ -z "$current" ]; then set_var "$1" "$(secret)"; fi
}

grep -q "^# --- Video (self-hosted" .env || printf '\n# --- Video (self-hosted: MediaMTX + FFmpeg + Caddy + local disk) ---\n' >> .env
set_var NAFAR_STREAMING_SIMULATED false
set_var NAFAR_LIVE_PUBLIC_HOST "$LIVE_HOST"
set_var NAFAR_LIVE_INGEST_HOST "$PUBLIC_IP"
set_var NAFAR_PUBLIC_IP "$PUBLIC_IP"
set_var NAFAR_RECORDINGS_DIR /recordings
set_var NAFAR_STORAGE_BACKEND local
keep_or_new NAFAR_LIVE_STREAM_SECRET
keep_or_new NAFAR_MEDIAMTX_API_PASSWORD

# Cloudflare Stream / R2 are gone: comment out their old lines.
sed -i 's/^\(NAFAR_CLOUDFLARE_[A-Z_]*=.*\)$/# no longer used: \1/; s/^\(NAFAR_S3_[A-Z_]*=.*\)$/# not used while storage is local: \1/' .env

if [ "$SHARED" = "--shared-proxy" ]; then
  files="compose.yml"
  [ -f compose.override.yml ] && files="$files:compose.override.yml"
  set_var COMPOSE_FILE "$files:compose.shared-proxy.yml"
fi

if command -v ufw >/dev/null 2>&1 && ufw status 2>/dev/null | grep -q "Status: active"; then
  ufw allow 1935/tcp >/dev/null; ufw allow 8890/udp >/dev/null; ufw allow 8189/udp >/dev/null; ufw allow 8189/tcp >/dev/null
  echo "Firewall: ports 1935/tcp, 8890/udp and 8189 (udp and tcp) opened."
fi

echo "Done. .env updated (copy kept as .env.avant-video.*)."
echo "Next: docker compose up -d --build"
