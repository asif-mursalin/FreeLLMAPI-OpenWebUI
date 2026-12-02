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
check "only open-webui port 3000 is published beyond 127.0.0.1" \
  q '[.services | to_entries[] | .key as $k | .value.ports[]? | select(.host_ip != "127.0.0.1") | "\($k):\(.published)"] == ["open-webui:3000"]'
check "no Watchtower / autoupdate service" \
  q '[.services | keys[] | test("watchtower")] | any | not'

# --- freellmapi -----------------------------------------------------------
FREELLMAPI_TAG="$(env_value FREELLMAPI_TAG)"
check "freellmapi image is pinned to FREELLMAPI_TAG from .env ($FREELLMAPI_TAG)" \
  q --arg img "ghcr.io/tashfeenahmed/freellmapi:$FREELLMAPI_TAG" '.services.freellmapi.image == $img'
check "freellmapi publishes 127.0.0.1:3001 -> 3001" \
  q '.services.freellmapi.ports | any(.host_ip == "127.0.0.1" and .published == "3001" and .target == 3001)'
check "freellmapi (dashboard + API) is never published beyond 127.0.0.1" \
  q '.services.freellmapi.ports | all(.host_ip == "127.0.0.1")'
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

# --- open-webui -----------------------------------------------------------
OPENWEBUI_TAG="$(env_value OPENWEBUI_TAG)"
check "open-webui image is pinned to OPENWEBUI_TAG from .env ($OPENWEBUI_TAG)" \
  q --arg img "ghcr.io/open-webui/open-webui:$OPENWEBUI_TAG" '.services["open-webui"].image == $img'
check "open-webui publishes 3000 -> 8080 on all interfaces (for the router forward)" \
  q '.services["open-webui"].ports | any((.host_ip // "") == "" and .published == "3000" and .target == 8080)'
check "open-webui stores data in ./data/open-webui (bind mount in this folder)" \
  q --arg src "$ROOT/data/open-webui" '.services["open-webui"].volumes | any(.type == "bind" and .target == "/app/backend/data" and .source == $src)'
check "open-webui waits for freellmapi to be healthy" \
  q '.services["open-webui"].depends_on.freellmapi.condition == "service_healthy"'
check "open-webui talks to freellmapi over the compose network" \
  q '.services["open-webui"].environment.OPENAI_API_BASE_URL == "http://freellmapi:3001/v1"'
check "open-webui uses the unified key from .env (non-empty)" \
  q --arg k "$(env_value FREELLMAPI_API_KEY)" '($k | length > 0) and .services["open-webui"].environment.OPENAI_API_KEY == $k'
check "open-webui uses WEBUI_SECRET_KEY from .env" \
  q --arg k "$(env_value WEBUI_SECRET_KEY)" '($k | length > 0) and .services["open-webui"].environment.WEBUI_SECRET_KEY == $k'
check "open-webui has Ollama turned off" \
  q '.services["open-webui"].environment.ENABLE_OLLAMA_API == "false"'
check "open-webui has signup turned off (first admin still allowed)" \
  q '.services["open-webui"].environment.ENABLE_SIGNUP == "false"'
check "open-webui has Direct Connections (browser -> API, CORS) turned off" \
  q '.services["open-webui"].environment.ENABLE_DIRECT_CONNECTIONS == "false"'
check "open-webui keeps login turned on (WEBUI_AUTH not false)" \
  q '(.services["open-webui"].environment.WEBUI_AUTH // "true") | ascii_downcase != "false"'
check "open-webui does not inherit FreeLLMAPI's PORT=3001 (it must listen on 8080)" \
  q '(.services["open-webui"].environment.PORT // "8080") == "8080"'
check "open-webui has image generation turned on" \
  q '.services["open-webui"].environment.ENABLE_IMAGE_GENERATION == "true"'
check "open-webui image engine is openai (OpenAI-compatible API)" \
  q '.services["open-webui"].environment.IMAGE_GENERATION_ENGINE == "openai"'
check "open-webui sends image requests to freellmapi" \
  q '.services["open-webui"].environment.IMAGES_OPENAI_API_BASE_URL == "http://freellmapi:3001/v1"'
check "open-webui image requests use the unified key from .env (non-empty)" \
  q --arg k "$(env_value FREELLMAPI_API_KEY)" '($k | length > 0) and .services["open-webui"].environment.IMAGES_OPENAI_API_KEY == $k'
check "open-webui image model comes from IMAGE_MODEL in .env ($(env_value IMAGE_MODEL))" \
  q --arg m "$(env_value IMAGE_MODEL)" '($m | length > 0) and .services["open-webui"].environment.IMAGE_GENERATION_MODEL == $m'
check "open-webui restarts unless stopped" \
  q '.services["open-webui"].restart == "unless-stopped"'

echo
[ "$failures" -eq 0 ] && echo "All compose tests passed." || echo "$failures compose test(s) failed."
exit $(( failures > 0 ))
