#!/usr/bin/env bash
# Static checks on docker-compose.yml, using the fully resolved config
# (`docker compose config`). Starts nothing. Never prints the resolved config,
# because it contains the secrets from .env.  Usage: ./tests/compose.test.sh
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"
failures=0
pass() { echo "[ok]   $1"; }
fail() { echo "[fail] $1"; failures=$((failures + 1)); }
check() { local name="$1"; shift; if "$@" >/dev/null 2>&1; then pass "$name"; else fail "$name"; fi; }

env_value() { grep -E "^$1=" .env 2>/dev/null | head -1 | cut -d= -f2-; }

if ! cfg="$(docker compose config --format json 2>/dev/null)"; then
  fail "docker compose config resolves (is .env present? run ./scripts/init.sh)"
  echo; echo "1 compose test(s) failed."; exit 1
fi
pass "docker compose config resolves"
q() { jq -e "$@" <<<"$cfg"; }

# --- every service ---------------------------------------------------------
check "no image uses :latest or an untagged image" \
  q '[.services[].image] | all(test(":[^/]+$") and (test(":latest$") | not))'
check "every published port is bound to 127.0.0.1 only" \
  q '[.services[].ports[]?] | all(.host_ip == "127.0.0.1")'
check "no Watchtower / autoupdate service" \
  q '[.services | keys[] | test("watchtower")] | any | not'

# --- freellmapi -----------------------------------------------------------
FREELLMAPI_TAG="$(env_value FREELLMAPI_TAG)"
check "freellmapi image is pinned to FREELLMAPI_TAG from .env ($FREELLMAPI_TAG)" \
  q --arg img "ghcr.io/tashfeenahmed/freellmapi:$FREELLMAPI_TAG" '.services.freellmapi.image == $img'
check "freellmapi publishes 127.0.0.1:3001 -> 3001" \
  q '.services.freellmapi.ports | any(.host_ip == "127.0.0.1" and .published == "3001" and .target == 3001)'
check "freellmapi stores data in ./data/freellmapi (bind mount in this folder)" \
  q --arg src "$ROOT/data/freellmapi" '.services.freellmapi.volumes | any(.type == "bind" and .target == "/app/server/data" and .source == $src)'
check "no Docker named volumes are used" \
  q '[.services[].volumes[]? | select(.type == "volume")] | length == 0'
check "./data/ is gitignored" git check-ignore -q data/freellmapi
check "freellmapi has a healthcheck" \
  q '.services.freellmapi.healthcheck.test | length > 0'
check "freellmapi maps host.docker.internal" \
  q '.services.freellmapi.extra_hosts | tostring | test("host.docker.internal")'
check "freellmapi restarts unless stopped" \
  q '.services.freellmapi.restart == "unless-stopped"'
check "freellmapi gets ENCRYPTION_KEY from .env" \
  q '.services.freellmapi.environment.ENCRYPTION_KEY | test("^[0-9a-f]{64}$")'

echo
[ "$failures" -eq 0 ] && echo "All compose tests passed." || echo "$failures compose test(s) failed."
exit $(( failures > 0 ))
