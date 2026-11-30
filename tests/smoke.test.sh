#!/usr/bin/env bash
# Tests for scripts/smoke-test.sh. Needs the stack running (docker compose up -d).
# It stops open-webui briefly for the negative test and always starts it again.
# Usage: ./tests/smoke.test.sh
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"
SMOKE="$ROOT/scripts/smoke-test.sh"
failures=0
pass() { echo "[ok]   $1"; }
fail() { echo "[fail] $1"; failures=$((failures + 1)); }

KEY="$(grep -E '^FREELLMAPI_API_KEY=' .env 2>/dev/null | head -1 | cut -d= -f2-)"
no_key_in() { [ -z "$KEY" ] || ! grep -qF -- "$KEY" <<<"$1"; }

# 1. Syntax ------------------------------------------------------------------
if [ -x "$SMOKE" ] && bash -n "$SMOKE" 2>/dev/null; then pass "smoke-test.sh exists, is executable and parses"
else fail "smoke-test.sh exists, is executable and parses"; fi

# 2. Missing key: clear failure, non-zero exit (sandbox copy, key blanked) ---
SANDBOX="$(mktemp -d)"
trap 'rm -rf "$SANDBOX"' EXIT
mkdir -p "$SANDBOX/scripts"
cp "$SMOKE" "$SANDBOX/scripts/" 2>/dev/null
cp docker-compose.yml "$SANDBOX/"
sed -E 's/^FREELLMAPI_API_KEY=.*/FREELLMAPI_API_KEY=/' .env > "$SANDBOX/.env"
out="$(SMOKE_SKIP_IMAGE=1 bash "$SANDBOX/scripts/smoke-test.sh" 2>&1)"; rc=$?
if [ "$rc" -ne 0 ] && grep -qE '^\[fail\].*FREELLMAPI_API_KEY' <<<"$out"; then
  pass "missing key -> non-zero exit and a [fail] line naming FREELLMAPI_API_KEY"
else fail "missing key -> non-zero exit and a [fail] line naming FREELLMAPI_API_KEY (rc=$rc)"; fi
rm -rf "$SANDBOX"

# 3. Negative: open-webui stopped -> non-zero with a [fail] line --------------
docker compose stop open-webui >/dev/null 2>&1
out="$(SMOKE_SKIP_IMAGE=1 "$SMOKE" 2>&1)"; rc=$?
docker compose start open-webui >/dev/null 2>&1
if [ "$rc" -ne 0 ] && grep -qE '^\[fail\].*open-webui' <<<"$out"; then
  pass "open-webui stopped -> non-zero exit and a [fail] line for open-webui"
else fail "open-webui stopped -> non-zero exit and a [fail] line for open-webui (rc=$rc)"; fi
if no_key_in "$out"; then pass "negative run never prints the key"; else fail "negative run never prints the key"; fi

# Wait for open-webui to be healthy again (up to 3 minutes).
for _ in $(seq 1 36); do
  [ "$(docker inspect -f '{{.State.Health.Status}}' "$(docker compose ps -q open-webui)" 2>/dev/null)" = healthy ] && break
  sleep 5
done

# 4. Positive: full run on the healthy stack -> exit 0, no [fail] -----------
out="$("$SMOKE" 2>&1)"; rc=$?
echo "$out" | sed 's/^/       | /'
if [ "$rc" -eq 0 ] && ! grep -q '^\[fail\]' <<<"$out" && grep -qE '^\[ok\].*images/generations' <<<"$out"; then
  pass "healthy stack -> exit 0, every check [ok] (including image generation)"
else fail "healthy stack -> exit 0, every check [ok] (rc=$rc)"; fi
if no_key_in "$out"; then pass "full run never prints the key"; else fail "full run never prints the key"; fi

echo
[ "$failures" -eq 0 ] && echo "All smoke-test tests passed." || echo "$failures smoke-test test(s) failed."
exit $(( failures > 0 ))
