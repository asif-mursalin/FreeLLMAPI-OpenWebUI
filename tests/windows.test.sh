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

# --- Windows scripts: expected files ----------------------------------------
EXPECTED_PS1=(scripts/init.ps1 tests/init.test.ps1)
for f in "${EXPECTED_PS1[@]}"; do
  [ -f "$f" ] && pass "$f exists" || fail "$f exists"
done

mapfile -t PS1 < <(ls scripts/*.ps1 tests/*.ps1 2>/dev/null)
for f in "${PS1[@]}"; do
  name="$(basename "$f" .ps1)"; cmd="${f%.ps1}.cmd"

  # Launcher: runs from cmd or PowerShell, bypasses execution policy, passes the exit code.
  if [ -f "$cmd" ] \
     && grep -qF -- "powershell.exe -NoProfile -ExecutionPolicy Bypass -File \"%~dp0$name.ps1\" %*" "$cmd" \
     && grep -qiF -- 'exit /b %ERRORLEVEL%' "$cmd"; then
    pass "$cmd launches $name.ps1 (Bypass, passes the exit code)"
  else fail "$cmd launches $name.ps1 (Bypass, passes the exit code)"; fi

  # PowerShell 5.1 compatible.
  head -1 "$f" | tr -d '\r' | grep -qx '#Requires -Version 5.1' \
    && pass "$f starts with #Requires -Version 5.1" || fail "$f starts with #Requires -Version 5.1"
  bad="$(grep -nE '&&|\|\||\?\?|\?\.[A-Za-z]|-Parallel|\$Is(Windows|Linux|MacOS)\b' "$f" | grep -vE '^[0-9]+:\s*#' || true)"
  [ -z "$bad" ] && pass "$f has no PowerShell-7-only syntax" \
                || fail "$f has no PowerShell-7-only syntax: $(echo "$bad" | head -3 | tr '\n' ' ')"
  # 5.1 reads BOM-less .ps1 files as ANSI, so keep them ASCII.
  LC_ALL=C grep -q '[^[:print:][:space:]]' "$f" \
    && fail "$f is ASCII only" || pass "$f is ASCII only"

  # Working-tree line endings (so copying the folder, not just cloning, works).
  for w in "$f" "$cmd"; do
    [ -f "$w" ] || continue
    lines="$(wc -l < "$w")"; crlf="$(grep -c $'\r$' "$w")"
    [ "$lines" -gt 0 ] && [ "$lines" = "$crlf" ] && pass "$w has CRLF line endings" \
                                                 || fail "$w has CRLF line endings ($crlf of $lines)"
  done
done

# Scripts must write .env with an explicit BOM-less encoding, and never print secrets.
for f in scripts/*.ps1; do
  [ -f "$f" ] || continue
  grep -qE 'Set-Content|Out-File|Add-Content' "$f" \
    && fail "$f doesn't use Set-Content/Out-File/Add-Content (5.1 adds a BOM)" \
    || pass "$f doesn't use Set-Content/Out-File/Add-Content (5.1 adds a BOM)"
  grep -nE 'Write-(Host|Output)' "$f" | grep -qE '\$(EncryptionKey|WebuiSecretKey|Key)\b' \
    && fail "$f never prints a secret variable" || pass "$f never prints a secret variable"
done
if [ -f scripts/init.ps1 ]; then
  grep -qF 'UTF8Encoding $false' scripts/init.ps1 && grep -qF 'WriteAllText' scripts/init.ps1 \
    && pass "init.ps1 writes .env as UTF-8 without BOM" || fail "init.ps1 writes .env as UTF-8 without BOM"
  grep -qF 'RandomNumberGenerator' scripts/init.ps1 \
    && pass "init.ps1 uses a cryptographic RNG" || fail "init.ps1 uses a cryptographic RNG"
  grep -qF 'SetAccessRuleProtection' scripts/init.ps1 \
    && pass "init.ps1 restricts .env to the current user" || fail "init.ps1 restricts .env to the current user"
fi

echo
[ "$failures" -eq 0 ] && echo "All Windows static tests passed." || echo "$failures Windows static test(s) failed."
exit $(( failures > 0 ))
