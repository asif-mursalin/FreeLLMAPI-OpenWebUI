#!/usr/bin/env bash
# Creates .env from .env.example with freshly generated secrets.
# Refuses to overwrite an existing .env (regenerating ENCRYPTION_KEY would make
# FreeLLMAPI's stored provider keys unreadable). Never prints secret values.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
EXAMPLE="$ROOT/.env.example"
ENV_FILE="$ROOT/.env"

if [ -e "$ENV_FILE" ]; then
  echo "[fail] $ENV_FILE already exists; not overwriting it." >&2
  echo "       Delete it yourself only if this is a brand-new install." >&2
  exit 1
fi
if [ ! -f "$EXAMPLE" ]; then
  echo "[fail] $EXAMPLE not found." >&2
  exit 1
fi

random_hex() {
  if command -v openssl >/dev/null 2>&1; then
    openssl rand -hex 32
  else
    od -An -N32 -tx1 /dev/urandom | tr -d ' \n'
  fi
}

encryption_key="$(random_hex)"
webui_secret_key="$(random_hex)"

umask 077
tmp="$(mktemp "$ROOT/.env.XXXXXX")"
trap 'rm -f "$tmp"' EXIT

sed -e "s/^ENCRYPTION_KEY=.*/ENCRYPTION_KEY=$encryption_key/" \
    -e "s/^WEBUI_SECRET_KEY=.*/WEBUI_SECRET_KEY=$webui_secret_key/" \
    "$EXAMPLE" > "$tmp"
chmod 600 "$tmp"
mv "$tmp" "$ENV_FILE"
trap - EXIT

echo "[ok]   Created $ENV_FILE with new ENCRYPTION_KEY and WEBUI_SECRET_KEY."
echo "       Next: docker compose up -d freellmapi, then follow the README bootstrap steps."
