#!/usr/bin/env bash
# Checks the docs (README.md + docs/SETUP-LINUX.md + docs/SETUP-WINDOWS.md, combined)
# against SPEC.md: every command in the spec's Commands block appears verbatim,
# the required topics are covered, local links resolve, and no secret-looking
# values are present.  Usage: ./tests/readme.test.sh
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"
failures=0
pass() { echo "[ok]   $1"; }
fail() { echo "[fail] $1"; failures=$((failures + 1)); }
DOCS=(README.md docs/SETUP-LINUX.md docs/SETUP-WINDOWS.md)
docs_text() { cat "${DOCS[@]}" 2>/dev/null; }
has() { docs_text | grep -qF -- "$2" && pass "$1" || fail "$1"; }

[ -f README.md ] && pass "README.md exists" || fail "README.md exists"
for d in docs/SETUP-LINUX.md docs/SETUP-WINDOWS.md; do
  [ -f "$d" ] && pass "$d exists" || fail "$d exists"
  grep -qF "]($d)" README.md 2>/dev/null && pass "README.md links to $d" || fail "README.md links to $d"
done

# Every command from SPEC.md's Commands block, verbatim.
mapfile -t cmds < <(sed -n '/^## Commands/,/^## Project Structure/p' SPEC.md \
  | sed -n '/^```bash/,/^```$/p' | grep -vE '^```|^#|^[[:space:]]*$')
[ "${#cmds[@]}" -ge 10 ] && pass "found ${#cmds[@]} commands in SPEC.md" || fail "found commands in SPEC.md"
for c in "${cmds[@]}"; do has "README has command: $c" "$c"; done

# Every Windows command from SPEC.md's Phase 2 Commands block, verbatim.
mapfile -t wcmds < <(sed -n '/^### Commands (Windows)/,/^### New files/p' SPEC.md \
  | sed -n '/^```powershell/,/^```$/p' | grep -vE '^```|^#|^[[:space:]]*$')
[ "${#wcmds[@]}" -ge 5 ] && pass "found ${#wcmds[@]} Windows commands in SPEC.md" || fail "found Windows commands in SPEC.md"
for c in "${wcmds[@]}"; do has "README has Windows command: $c" "$c"; done
has "README shows SMOKE_SKIP_IMAGE in PowerShell" '$env:SMOKE_SKIP_IMAGE = "1"; scripts\smoke-test.cmd'
has "README shows SMOKE_SKIP_IMAGE in cmd (quoted)" 'set "SMOKE_SKIP_IMAGE=1" && scripts\smoke-test.cmd'
has "README has a Windows section"               "## Windows (Docker Desktop)"
has "README: WSL projects use the Linux scripts" "use the Linux scripts from a WSL shell"
has "README: clear SMOKE_SKIP_IMAGE (PowerShell)" "Remove-Item Env:SMOKE_SKIP_IMAGE"
has "README: clear SMOKE_SKIP_IMAGE (cmd)"        'set "SMOKE_SKIP_IMAGE="'
has "README warns about OneDrive"                "OneDrive"
has "README mentions Group Policy"               "Group Policy"
grep -qx '## First-time setup' docs/SETUP-WINDOWS.md && pass "Windows guide has step-by-step First-time setup" \
  || fail "Windows guide has step-by-step First-time setup"
has "README shows how to edit .env on Windows"   "notepad .env"

# Bootstrap order and key topics.
has "starts freellmapi alone first"             "docker compose up -d freellmapi"
has "links the FreeLLMAPI dashboard"            "http://localhost:3001"
has "links Open WebUI"                          "http://localhost:3000"
has "explains where the unified key goes"       "FREELLMAPI_API_KEY"
has "says the setup code is not the unified key" "setup code"
has "asks for an image-capable provider"        "Models → Image"
has "warns never to change ENCRYPTION_KEY"      "ENCRYPTION_KEY"
has "explains Open WebUI first-start settings"  "Admin → Settings"
has "explains the ./data/open-webui reset"      "./data/open-webui"
has "mentions root-owned files need sudo"       "sudo"
has "covers the Pollinations limits"            "Pollinations"
has "documents SMOKE_SKIP_IMAGE"                "SMOKE_SKIP_IMAGE"
has "mentions localhost-only exposure"          "127.0.0.1"

# Local links resolve (in every doc).
bad=""
for doc in "${DOCS[@]}"; do   # links are relative to the file they're in
  [ -f "$doc" ] || continue
  while IFS= read -r link; do
    [ -e "$(dirname "$doc")/$link" ] || bad="$bad $doc:$link"
  done < <(grep -ohE '\]\([^)#]+' "$doc" | sed -E 's/^\]\(//' | grep -vE '^[a-z]+://')
done
[ -z "$bad" ] && pass "all local links resolve" || fail "all local links resolve (missing:$bad)"

# The Windows guide is Windows-only: no Linux mentions or Linux commands,
# except in its "Good to know" section (the optional WSL tip).
win_main="$(sed '/^## Good to know/,/^## /{/^## Good to know/d;/^## /!d}' docs/SETUP-WINDOWS.md 2>/dev/null)"
if grep -qiE 'linux|macos|git bash|\.sh\b|SETUP-LINUX' <<<"$win_main"; then
  fail "docs/SETUP-WINDOWS.md doesn't mention Linux (outside Good to know)"
else pass "docs/SETUP-WINDOWS.md doesn't mention Linux (outside Good to know)"; fi
good="$(sed -n '/^## Good to know/,/^## [^G]/p' docs/SETUP-WINDOWS.md 2>/dev/null)"
grep -qF 'faster disk access' <<<"$good" \
  && pass "docs/SETUP-WINDOWS.md has the WSL tip in a separate Good to know section" \
  || fail "docs/SETUP-WINDOWS.md has the WSL tip in a separate Good to know section"

# README.md is the hub: the setup sections live only in the guides.
dup=""
for h in '## Prerequisites' '## First-time setup' '## Everyday commands' '### Smoke test' '## Windows (Docker Desktop)'; do
  grep -qxF "$h" README.md && dup="$dup [$h]"
done
[ -z "$dup" ] && pass "README.md doesn't repeat the setup guides" || fail "README.md doesn't repeat the setup guides (found:$dup)"

# No test results or task tracking in the docs (that belongs in tasks/).
if grep -qiE 'checkpoint|tasks/todo\.md|tasks/plan\.md|not been run on windows|status:\*\*' "${DOCS[@]}" 2>/dev/null; then
  fail "docs contain no test results or task tracking"; else pass "docs contain no test results or task tracking"; fi

# Images the README shows (src / srcset) exist.
missing=""
for img in $(grep -ohE '(src|srcset)="[^"]+"' README.md | sed -E 's/^[a-z]+="//; s/"$//' | grep -vE '^[a-z]+://'); do
  [ -e "$img" ] || missing="$missing $img"
done
[ -z "$missing" ] && pass "README images exist" || fail "README images exist (missing:$missing)"

# No secrets (in any doc). A unified key isn't followed by '.', so file names
# like freellmapi-open-webui-stack-dark.svg don't count.
if grep -qE '[0-9a-f]{64}|freellmapi-[A-Za-z0-9_-]{20,}([^A-Za-z0-9_.-]|$)' "${DOCS[@]}" 2>/dev/null; then
  fail "no secret-looking values"; else pass "no secret-looking values"; fi

echo
[ "$failures" -eq 0 ] && echo "All README tests passed." || echo "$failures README test(s) failed."
exit $(( failures > 0 ))
