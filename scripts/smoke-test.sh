#!/usr/bin/env bash
# End-to-end checks for the running stack. Prints one [ok]/[fail] line per
# check and exits 0 only if every check passes. Reads the unified key from
# .env and never prints it.
#
# Usage:  ./scripts/smoke-test.sh
#         SMOKE_SKIP_IMAGE=1 ./scripts/smoke-test.sh   # skip the image call
#
# The image check uses a short prompt (Pollinations, the free image provider,
# refuses long prompts when busy) and waits 46 s before its one retry
# (Pollinations allows 1 image every 45 s per IP).
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"
API="http://127.0.0.1:3001"
WEBUI="http://127.0.0.1:3000"
failures=0
pass() { echo "[ok]   $1"; }
fail() { echo "[fail] $1"; failures=$((failures + 1)); }
skip() { echo "[skip] $1"; }
need() { command -v "$1" >/dev/null 2>&1 || { echo "[fail] '$1' is not installed"; exit 1; }; }
need docker; need curl; need jq

env_value() { grep -E "^$1=" .env 2>/dev/null | head -1 | cut -d= -f2-; }
KEY="$(env_value FREELLMAPI_API_KEY)"
# Hide the key in anything we echo from a response.
redact() { if [ -n "$KEY" ]; then sed "s|${KEY}|freellmapi-***|g"; else cat; fi; }

# POST JSON to FreeLLMAPI. Sets HTTP_CODE; body goes to $BODY_FILE.
BODY_FILE="$(mktemp)"
trap 'rm -f "$BODY_FILE"' EXIT
post() {  # post <path> <json> <max-seconds>
  HTTP_CODE="$(curl -sS -o "$BODY_FILE" -w '%{http_code}' --max-time "$3" \
    -X POST "$API$1" -H "Authorization: Bearer $KEY" \
    -H 'Content-Type: application/json' -d "$2" 2>/dev/null)" || HTTP_CODE="000"
}
retryable() { [ "$HTTP_CODE" = 000 ] || [ "$HTTP_CODE" = 402 ] || [ "$HTTP_CODE" = 429 ] || [ "${HTTP_CODE:0:1}" = 5 ]; }
error_snippet() { jq -r '.error.message? // .error? // empty' "$BODY_FILE" 2>/dev/null | redact | head -c 200; }

# --- static ------------------------------------------------------------------
if cfg="$(docker compose config --format json 2>/dev/null)"; then
  pass "docker compose config is valid"
  if jq -e '[.services[].image] | all(test(":[^/]+$") and (test(":latest$") | not))' <<<"$cfg" >/dev/null; then
    pass "every image has a pinned tag (no :latest)"; else fail "every image has a pinned tag (no :latest)"; fi
  if jq -e '[.services.freellmapi.ports[]?] | all(.host_ip == "127.0.0.1")' <<<"$cfg" >/dev/null; then
    pass "compose publishes freellmapi on 127.0.0.1 only"; else fail "compose publishes freellmapi on 127.0.0.1 only"; fi
else
  fail "docker compose config is valid (is .env present? run ./scripts/init.sh)"
fi

# --- exposure ----------------------------------------------------------------
if command -v ss >/dev/null 2>&1; then
  listeners="$(ss -tlnH 2>/dev/null | awk '{print $4}' | grep -E ':3001$' || true)"
  if [ -n "$listeners" ] && ! grep -vqE '^127\.0\.0\.1:' <<<"$listeners"; then
    pass "port 3001 (freellmapi) listens on 127.0.0.1 only"
  else fail "port 3001 (freellmapi) listens on 127.0.0.1 only (found: $(echo $listeners))"; fi
else skip "listening-port check ('ss' not installed)"; fi

# --- containers --------------------------------------------------------------
for svc in freellmapi open-webui; do
  id="$(docker compose ps -aq "$svc" 2>/dev/null)"
  state="$( [ -n "$id" ] && docker inspect -f '{{.State.Status}}/{{if .State.Health}}{{.State.Health.Status}}{{else}}none{{end}}' "$id" 2>/dev/null || echo "not created")"
  if [ "$state" = "running/healthy" ]; then pass "$svc container is running and healthy"
  else fail "$svc container is running and healthy (state: $state; try: docker compose up -d)"; fi
done

if docker compose exec -T open-webui curl -fsS --max-time 5 http://freellmapi:3001/api/ping >/dev/null 2>&1; then
  pass "open-webui reaches freellmapi over the compose network"
else fail "open-webui reaches freellmapi over the compose network"; fi

if curl -fsS --max-time 5 "$WEBUI/health" >/dev/null 2>&1; then pass "open-webui answers on $WEBUI"
else fail "open-webui answers on $WEBUI"; fi
if curl -fsS --max-time 5 "$API/api/ping" >/dev/null 2>&1; then pass "freellmapi answers on $API"
else fail "freellmapi answers on $API"; fi

# --- API (needs the unified key) --------------------------------------------
if [ -z "$KEY" ]; then
  fail "FREELLMAPI_API_KEY is set in .env (copy the unified key from the dashboard at $API)"
  echo; echo "$failures check(s) failed."; exit 1
fi
pass "FREELLMAPI_API_KEY is set in .env"

code="$(curl -sS -o "$BODY_FILE" -w '%{http_code}' --max-time 15 -H "Authorization: Bearer $KEY" "$API/v1/models" 2>/dev/null)" || code=000
count="$(jq -r '.data | length' "$BODY_FILE" 2>/dev/null || echo 0)"
if [ "$code" = 200 ] && [ "${count:-0}" -ge 1 ] 2>/dev/null; then pass "GET /v1/models lists $count models"
else fail "GET /v1/models lists at least 1 model (HTTP $code; wrong key?)"; fi

chat='{"model":"auto","messages":[{"role":"user","content":"Reply with the single word: pong"}],"max_tokens":200}'
post /v1/chat/completions "$chat" 90
if retryable; then sleep 3; post /v1/chat/completions "$chat" 90; fi
if [ "$HTTP_CODE" = 200 ] && jq -e '.choices[0].message.content | type == "string" and length > 0' "$BODY_FILE" >/dev/null 2>&1; then
  pass "POST /v1/chat/completions (auto) returns a reply"
else fail "POST /v1/chat/completions (auto) returns a reply (HTTP $HTTP_CODE: $(error_snippet))"; fi

if [ "${SMOKE_SKIP_IMAGE:-0}" = 1 ]; then
  skip "image generation (SMOKE_SKIP_IMAGE=1)"
else
  img='{"model":"auto","prompt":"a red apple","n":1,"size":"512x512","response_format":"b64_json"}'
  post /v1/images/generations "$img" 120
  if retryable; then
    echo "       image provider busy or rate-limited (HTTP $HTTP_CODE); retrying in 46 s..."
    sleep 46; post /v1/images/generations "$img" 120
  fi
  if [ "$HTTP_CODE" = 200 ] && jq -e '.data[0] | (.b64_json // .url) | type == "string" and length > 0' "$BODY_FILE" >/dev/null 2>&1; then
    pass "POST /v1/images/generations returns an image"
  else fail "POST /v1/images/generations returns an image (HTTP $HTTP_CODE: $(error_snippet))"; fi
fi

echo
if [ "$failures" -eq 0 ]; then echo "All smoke checks passed."; else echo "$failures check(s) failed."; fi
exit $(( failures > 0 ))
