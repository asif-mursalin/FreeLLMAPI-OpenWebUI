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
for p in scripts/init.ps1 scripts/smoke-test.ps1 tests/init.test.ps1 tests/smoke.test.ps1 scripts/init.cmd scripts/smoke-test.cmd tests/init.test.cmd tests/smoke.test.cmd; do
  eol_is "$p" crlf
done

# Adding .gitattributes must not rewrite anything already committed.
if [ -z "$(git ls-files --eol | awk '$1 ~ /crlf/ && $NF !~ /\.(ps1|cmd)$/')" ]; then
  pass "no committed non-Windows file contains CRLF"
else fail "no committed non-Windows file contains CRLF"; fi

# --- Windows scripts: expected files ----------------------------------------
EXPECTED_PS1=(scripts/init.ps1 tests/init.test.ps1 scripts/smoke-test.ps1 tests/smoke.test.ps1)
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
  bad="$(grep -nE '&&|\|\||\?\?|\?\.[A-Za-z]|-Parallel|\$Is(Windows|Linux|MacOS)\b|-AsHashtable|-SkipHttpErrorCheck|-StatusCodeVariable|-NoEnumerate|ConvertFrom-Json[^|]*-Depth' "$f" | grep -vE '^[0-9]+:\s*#' || true)"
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
  grep -qF 'ContainerInherit' scripts/init.ps1 \
    && pass "init.ps1 writes the secrets inside a user-only temp folder (no unrestricted moment)" \
    || fail "init.ps1 writes the secrets inside a user-only temp folder (no unrestricted moment)"
  grep -qF 'NTFS' scripts/init.ps1 \
    && pass "init.ps1 explains a permission failure (non-NTFS / WSL folder)" \
    || fail "init.ps1 explains a permission failure (non-NTFS / WSL folder)"
  grep -qF 'RandomNumberGenerator' scripts/init.ps1 \
    && pass "init.ps1 uses a cryptographic RNG" || fail "init.ps1 uses a cryptographic RNG"
  grep -qF 'SetAccessRuleProtection' scripts/init.ps1 \
    && pass "init.ps1 restricts .env to the current user" || fail "init.ps1 restricts .env to the current user"
fi

# --- smoke-test.ps1 mirrors smoke-test.sh -------------------------------------
# Same [ok] check names (variables normalised to *), so the two can't drift.
check_names() {  # check_names <file>
  grep -oiE '\b(pass|skip) "[^"]*"' "$1" | sed -E 's/^[A-Za-z]+ "//; s/"$//' \
    | sed -E 's/\$\{[^}]*\}|\$\([^)]*\)|\$[A-Za-z_:]+/*/g' | sort -u
}
if [ -f scripts/smoke-test.ps1 ]; then
  sh_names="$(check_names scripts/smoke-test.sh | grep -v "not installed")"
  ps_names="$(check_names scripts/smoke-test.ps1 | grep -v "not installed\|^listening-port check (")"
  only_sh="$(comm -23 <(echo "$sh_names") <(echo "$ps_names"))"
  only_ps="$(comm -13 <(echo "$sh_names") <(echo "$ps_names"))"
  if [ -z "$only_sh$only_ps" ]; then pass "smoke-test.ps1 reports the same $(echo "$sh_names" | wc -l) checks as smoke-test.sh"
  else fail "smoke-test.ps1 reports the same checks as smoke-test.sh (only in .sh: [$(echo $only_sh)] only in .ps1: [$(echo $only_ps)])"; fi

  grep -qF 'UseBasicParsing' scripts/smoke-test.ps1 && ! grep -qF 'Invoke-RestMethod' scripts/smoke-test.ps1 \
    && pass "smoke-test.ps1 uses Invoke-WebRequest -UseBasicParsing (5.1-safe)" \
    || fail "smoke-test.ps1 uses Invoke-WebRequest -UseBasicParsing (5.1-safe)"
  grep -qF 'ConvertFrom-Json' scripts/smoke-test.ps1 && ! grep -qwE '^\s*(&\s*)?jq' scripts/smoke-test.ps1 \
    && pass "smoke-test.ps1 parses JSON with ConvertFrom-Json (no jq)" \
    || fail "smoke-test.ps1 parses JSON with ConvertFrom-Json (no jq)"
  grep -qE 'catch' scripts/smoke-test.ps1 && grep -qE 'Response' scripts/smoke-test.ps1 \
    && pass "smoke-test.ps1 catches HTTP errors to read their status" \
    || fail "smoke-test.ps1 catches HTTP errors to read their status"
  grep -qF "'a red apple'" scripts/smoke-test.ps1 || grep -qF '"a red apple"' scripts/smoke-test.ps1 \
    && grep -qF 'Start-Sleep -Seconds 46' scripts/smoke-test.ps1 \
    && pass "smoke-test.ps1 uses the short image prompt and the 46 s retry" \
    || fail "smoke-test.ps1 uses the short image prompt and the 46 s retry"

  # Review fixes (Checkpoint D).
  grep -qE '^trap \{' scripts/smoke-test.ps1 && grep -A8 -E '^trap \{' scripts/smoke-test.ps1 | grep -qF 'Failures++' \
    && pass "smoke-test.ps1 counts any unexpected error as a failure (script-level trap)" \
    || fail "smoke-test.ps1 counts any unexpected error as a failure (script-level trap)"
  grep -qF 'Skip "listening-port check (no listener' scripts/smoke-test.ps1 \
    && fail "smoke-test.ps1 fails (not skips) when no listener is visible, like smoke-test.sh" \
    || pass "smoke-test.ps1 fails (not skips) when no listener is visible, like smoke-test.sh"
  hide="$(grep -nE 'Hide-Key \(?(\[string\])?\$msg' scripts/smoke-test.ps1 | head -1 | cut -d: -f1)"
  cut="$(grep -n 'Substring(0, 200)' scripts/smoke-test.ps1 | head -1 | cut -d: -f1)"
  [ -n "$hide" ] && [ -n "$cut" ] && [ "$hide" -lt "$cut" ] \
    && pass "smoke-test.ps1 hides the key before shortening error text" \
    || fail "smoke-test.ps1 hides the key before shortening error text"
  grep -qF 'redact | head -c 200' scripts/smoke-test.sh \
    && pass "smoke-test.sh hides the key before shortening error text" \
    || fail "smoke-test.sh hides the key before shortening error text"
  grep -qF 'Push-Location' scripts/smoke-test.ps1 && ! grep -qF 'Set-Location' scripts/smoke-test.ps1 \
    && pass "smoke-test.ps1 returns to the caller's folder" \
    || fail "smoke-test.ps1 returns to the caller's folder"
  grep -qF 'IsNullOrWhiteSpace' scripts/smoke-test.ps1 \
    && pass "smoke-test.ps1 doesn't parse an empty body as JSON" \
    || fail "smoke-test.ps1 doesn't parse an empty body as JSON"
fi
for t in tests/init.test.ps1 tests/smoke.test.ps1; do
  [ -f "$t" ] || continue
  grep -qF 'Get-Command pwsh' "$t" \
    && pass "$t also runs under PowerShell 7 (pwsh) when installed" \
    || fail "$t also runs under PowerShell 7 (pwsh) when installed"
done
if [ -f tests/smoke.test.ps1 ]; then
  grep -qF '$r = $null' tests/smoke.test.ps1 \
    && pass "smoke.test.ps1 resets the result before each run" \
    || fail "smoke.test.ps1 resets the result before each run"
fi

echo
[ "$failures" -eq 0 ] && echo "All Windows static tests passed." || echo "$failures Windows static test(s) failed."
exit $(( failures > 0 ))
