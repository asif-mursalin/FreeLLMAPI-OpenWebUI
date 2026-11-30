#!/usr/bin/env bash
# Static checks for the Windows support files, runnable on Linux/macOS/Git Bash.
# The behaviour tests (tests/*.test.ps1) must be run on Windows.
# Usage: ./tests/windows.test.sh
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"
failures=0
pass() { echo "[ok]   $1"; }
fail() { echo "[fail] $1"; failures=$((failures + 1)); }

# --- line endings (.gitattributes) -----------------------------------------
# `git check-attr` works for paths that don't exist yet, so these pin the rules.
eol_is() {  # eol_is <path> <lf|crlf>
  local got; got="$(git check-attr eol -- "$1" 2>/dev/null | awk -F': ' '{print $3}')"
  local text; text="$(git check-attr text -- "$1" 2>/dev/null | awk -F': ' '{print $3}')"
  if [ "$got" = "$2" ] && [ "$text" = set ]; then pass "$1 is text with eol=$2"
  else fail "$1 is text with eol=$2 (got text=$text eol=$got)"; fi
}
[ -f .gitattributes ] && pass ".gitattributes exists" || fail ".gitattributes exists"
for p in scripts/init.sh scripts/smoke-test.sh tests/init.test.sh docker-compose.yml .env.example README.md SPEC.md; do
  eol_is "$p" lf
done
for p in scripts/init.ps1 scripts/smoke-test.ps1 tests/init.test.ps1 scripts/init.cmd scripts/smoke-test.cmd tests/init.test.cmd; do
  eol_is "$p" crlf
done

# Adding .gitattributes must not rewrite anything already committed.
if [ -z "$(git ls-files --eol | awk '$1 ~ /crlf/ && $NF !~ /\.(ps1|cmd)$/')" ]; then
  pass "no committed non-Windows file contains CRLF"
else fail "no committed non-Windows file contains CRLF"; fi

echo
[ "$failures" -eq 0 ] && echo "All Windows static tests passed." || echo "$failures Windows static test(s) failed."
exit $(( failures > 0 ))
