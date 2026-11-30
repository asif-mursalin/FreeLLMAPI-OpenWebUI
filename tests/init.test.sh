#!/usr/bin/env bash
# Tests for scripts/init.sh. Runs it in a throwaway copy of the project so the
# real .env is never touched.  Usage: ./tests/init.test.sh
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
failures=0
pass() { echo "[ok]   $1"; }
fail() { echo "[fail] $1"; failures=$((failures + 1)); }

new_sandbox() {
  local dir
  dir="$(mktemp -d)"
  mkdir -p "$dir/scripts"
  cp "$ROOT/.env.example" "$dir/"
  cp "$ROOT/scripts/init.sh" "$dir/scripts/" 2>/dev/null || true
  echo "$dir"
}
env_value() { grep -E "^$1=" "$2" | head -1 | cut -d= -f2-; }

# --- first run creates a valid .env ----------------------------------------
sb="$(new_sandbox)"
out="$(bash "$sb/scripts/init.sh" 2>&1)"; code=$?

[ "$code" -eq 0 ] && pass "first run exits 0" || fail "first run exits 0 (got $code)"
[ -f "$sb/.env" ] && pass ".env is created" || fail ".env is created"

enc="$(env_value ENCRYPTION_KEY "$sb/.env" 2>/dev/null)"
web="$(env_value WEBUI_SECRET_KEY "$sb/.env" 2>/dev/null)"
[[ "$enc" =~ ^[0-9a-f]{64}$ ]] && pass "ENCRYPTION_KEY is 64 hex chars" || fail "ENCRYPTION_KEY is 64 hex chars"
[[ "$web" =~ ^[0-9a-f]{64}$ ]] && pass "WEBUI_SECRET_KEY is 64 hex chars" || fail "WEBUI_SECRET_KEY is 64 hex chars"
[ -n "$enc" ] && [ "$enc" != "$web" ] && pass "the two secrets differ" || fail "the two secrets differ"

for kv in FREELLMAPI_TAG=v0.16.55 OPENWEBUI_TAG=v0.13.5 IMAGE_MODEL=auto PORT=3001; do
  grep -qx "$kv" "$sb/.env" 2>/dev/null && pass ".env has $kv" || fail ".env has $kv"
done
grep -qx "FREELLMAPI_API_KEY=" "$sb/.env" 2>/dev/null \
  && pass "FREELLMAPI_API_KEY is left empty for the bootstrap step" \
  || fail "FREELLMAPI_API_KEY is left empty for the bootstrap step"

perm="$(stat -c %a "$sb/.env" 2>/dev/null)"
[ "$perm" = "600" ] && pass ".env is mode 600" || fail ".env is mode 600 (got ${perm:-none})"

if [ -n "$enc" ] && ! grep -qF -e "$enc" -e "$web" <<<"$out"; then
  pass "secrets are not printed"
else
  fail "secrets are not printed"
fi

# --- second run refuses to overwrite ----------------------------------------
before="$(sha256sum "$sb/.env" 2>/dev/null)"
bash "$sb/scripts/init.sh" >/dev/null 2>&1; code=$?
after="$(sha256sum "$sb/.env" 2>/dev/null)"
[ "$code" -ne 0 ] && pass "second run exits non-zero" || fail "second run exits non-zero"
[ -n "$before" ] && [ "$before" = "$after" ] && pass "second run leaves .env unchanged" || fail "second run leaves .env unchanged"
rm -rf "$sb"

# --- works when called from another directory -------------------------------
sb="$(new_sandbox)"
(cd / && bash "$sb/scripts/init.sh" >/dev/null 2>&1)
[ -f "$sb/.env" ] && pass "writes .env next to .env.example when run from elsewhere" \
                  || fail "writes .env next to .env.example when run from elsewhere"
rm -rf "$sb"

# --- example file and gitignore ---------------------------------------------
if grep -qE '^(ENCRYPTION_KEY|WEBUI_SECRET_KEY|FREELLMAPI_API_KEY)=.+' "$ROOT/.env.example"; then
  fail ".env.example contains no secret values"
else
  pass ".env.example contains no secret values"
fi
if git -C "$ROOT" check-ignore -q .env && ! git -C "$ROOT" check-ignore -q .env.example; then
  pass ".env is gitignored, .env.example is not"
else
  fail ".env is gitignored, .env.example is not"
fi

echo
[ "$failures" -eq 0 ] && echo "All init.sh tests passed." || echo "$failures init.sh test(s) failed."
exit $(( failures > 0 ))
