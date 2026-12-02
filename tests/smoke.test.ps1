#Requires -Version 5.1
# Tests for scripts\smoke-test.ps1 (Windows version of tests/smoke.test.sh).
# Needs the stack running (docker compose up -d). Stops open-webui briefly for
# the negative test and always starts it again.
# On Windows the missing-key and healthy-stack cases also run with pwsh
# (PowerShell 7) when it's installed; that healthy run skips the image call to
# stay within the image provider's 1-per-45-s limit.
# Usage: tests\smoke.test.cmd   (from cmd or PowerShell)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Continue'   # native stderr must not throw on 5.1

$Root = Split-Path -Parent $PSScriptRoot
Push-Location -LiteralPath $Root
$Smoke = Join-Path $Root 'scripts\smoke-test.ps1'
$OnWindows = [Environment]::OSVersion.Platform -eq [PlatformID]::Win32NT
$script:Failures = 0
function Pass([string]$m) { Write-Host "[ok]   $m" }
function Fail([string]$m) { Write-Host "[fail] $m"; $script:Failures++ }
function Check([string]$name, [bool]$ok) { if ($ok) { Pass $name } else { Fail $name } }

$Runners = @()
if ($OnWindows) {
    $Runners += 'cmd launcher (PowerShell 5.1)'
    if (Get-Command pwsh -ErrorAction SilentlyContinue) { $Runners += 'pwsh (PowerShell 7)' }
    else { Write-Host "[skip] PowerShell 7 runs (pwsh not installed)" }
}
else { $Runners += 'current PowerShell' }
$Primary = $Runners[0]

$Key = ''
$envPath = Join-Path $Root '.env'
if (Test-Path -LiteralPath $envPath) {
    foreach ($line in [IO.File]::ReadAllText($envPath).Split("`n")) {
        if ($line.StartsWith('FREELLMAPI_API_KEY=')) { $Key = $line.Substring(19).TrimEnd("`r"); break }   # first match
    }
}
function Test-NoKey([string]$Text) { return (-not $Key) -or (-not $Text.Contains($Key)) }

# Runs a smoke-test copy with the given runner. Returns @{ Code; Output }.
function Invoke-Smoke([string]$Ps1, [bool]$SkipImage, [string]$Runner) {
    if ($SkipImage) { $env:SMOKE_SKIP_IMAGE = '1' } else { Remove-Item Env:SMOKE_SKIP_IMAGE -ErrorAction SilentlyContinue }
    try {
        switch -Wildcard ($Runner) {
            'cmd launcher*' { $out = & ([IO.Path]::ChangeExtension($Ps1, '.cmd')) 2>&1 }
            'pwsh*'         { $out = & pwsh -NoProfile -ExecutionPolicy Bypass -File $Ps1 2>&1 }
            default         { $out = & (Get-Process -Id $PID).Path -NoProfile -File $Ps1 2>&1 }
        }
        return @{ Code = $LASTEXITCODE; Output = ($out | Out-String) }
    }
    finally { Remove-Item Env:SMOKE_SKIP_IMAGE -ErrorAction SilentlyContinue }
}

function Get-Health([string]$Service) {
    $id = (& docker compose ps -aq $Service 2>$null | Out-String).Trim()
    if (-not $id) { return '' }
    return (& docker inspect -f '{{if .State.Health}}{{.State.Health.Status}}{{end}}' $id 2>$null | Out-String).Trim()
}

# 1. Syntax ------------------------------------------------------------------
$tokens = $null; $errors = $null
if (Test-Path -LiteralPath $Smoke) {
    [void][System.Management.Automation.Language.Parser]::ParseFile($Smoke, [ref]$tokens, [ref]$errors)
}
Check "smoke-test.ps1 exists and parses" ((Test-Path -LiteralPath $Smoke) -and (@($errors).Count -eq 0))
Check "smoke-test.cmd launcher exists" (Test-Path -LiteralPath (Join-Path $Root 'scripts\smoke-test.cmd'))

# 2. Missing key: clear failure, non-zero exit (sandbox copy, key blanked) ---
foreach ($runner in $Runners) {
    $name = "[$runner] missing key -> non-zero exit and a [fail] line naming FREELLMAPI_API_KEY"
    $sb = Join-Path ([IO.Path]::GetTempPath()) ('smoke-test-' + [guid]::NewGuid().ToString('N'))
    try {
        New-Item -ItemType Directory -Path (Join-Path $sb 'scripts') -ErrorAction Stop | Out-Null
        foreach ($f in 'smoke-test.ps1', 'smoke-test.cmd') {
            Copy-Item -LiteralPath (Join-Path $Root "scripts\$f") -Destination (Join-Path $sb 'scripts') -ErrorAction Stop
        }
        Copy-Item -LiteralPath (Join-Path $Root 'docker-compose.yml') -Destination $sb -ErrorAction Stop
        $blanked = ([IO.File]::ReadAllText($envPath) -replace '(?m)^FREELLMAPI_API_KEY=.*$', 'FREELLMAPI_API_KEY=')
        [IO.File]::WriteAllText((Join-Path $sb '.env'), $blanked, (New-Object System.Text.UTF8Encoding $false))
        $r = $null
        $r = Invoke-Smoke (Join-Path $sb 'scripts\smoke-test.ps1') $true $runner
        Check $name (($r.Code -ne 0) -and ($r.Output -match '(?m)^\[fail\].*FREELLMAPI_API_KEY'))
    }
    catch { Fail "$name (setup failed: $($_.Exception.Message); is .env present?)" }
    finally { Remove-Item -LiteralPath $sb -Recurse -Force -ErrorAction SilentlyContinue }
}

# 3. Negative: open-webui stopped -> non-zero with a [fail] line (once) -------
$r = $null
& docker compose stop open-webui 2>$null | Out-Null
try { $r = Invoke-Smoke $Smoke $true $Primary }
finally { & docker compose start open-webui 2>$null | Out-Null }
Check "open-webui stopped -> non-zero exit and a [fail] line for open-webui" (
    ($null -ne $r) -and ($r.Code -ne 0) -and ($r.Output -match '(?m)^\[fail\].*open-webui'))
Check "negative run never prints the key" (($null -ne $r) -and (Test-NoKey $r.Output))

# Wait for open-webui to be healthy again (up to 3 minutes).
for ($i = 0; $i -lt 36; $i++) {
    if ((Get-Health 'open-webui') -eq 'healthy') { break }
    Start-Sleep -Seconds 5
}

# 4. Positive: full run on the healthy stack -> exit 0, no [fail] -----------
foreach ($runner in $Runners) {
    $withImage = ($runner -eq $Primary)
    $r = $null
    $r = Invoke-Smoke $Smoke (-not $withImage) $runner
    ($r.Output.TrimEnd() -split "`r?`n") | ForEach-Object { Write-Host "       | $(if ($Key) { $_.Replace($Key, 'freellmapi-***') } else { $_ })" }
    $ok = ($r.Code -eq 0) -and ($r.Output -notmatch '(?m)^\[fail\]')
    if ($withImage) {
        Check "[$runner] healthy stack -> exit 0, every check [ok] (including image generation)" (
            $ok -and ($r.Output -match '(?m)^\[ok\].*images/generations'))
    }
    else {
        Check "[$runner] healthy stack -> exit 0, every check [ok] (image call skipped)" $ok
    }
    Check "[$runner] full run never prints the key" (Test-NoKey $r.Output)
}

Write-Host ''
if ($script:Failures -eq 0) { Write-Host 'All smoke-test tests passed.' } else { Write-Host "$($script:Failures) smoke-test test(s) failed." }
Pop-Location
exit ([int]($script:Failures -gt 0))
