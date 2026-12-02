#Requires -Version 5.1
# Tests for scripts\init.ps1 (Windows version of tests/init.test.sh). Runs it in
# a throwaway copy of the project, so the real .env is never touched.
# On Windows every case runs twice when PowerShell 7 is installed: through the
# .cmd launcher (Windows PowerShell 5.1) and with pwsh. Elsewhere it uses the
# PowerShell running this test.
# Usage: tests\init.test.cmd   (from cmd or PowerShell)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$Root = Split-Path -Parent $PSScriptRoot
$OnWindows = [Environment]::OSVersion.Platform -eq [PlatformID]::Win32NT
$script:Failures = 0
function Pass([string]$m) { Write-Host "[ok]   $m" }
function Fail([string]$m) { Write-Host "[fail] $m"; $script:Failures++ }
function Check([string]$name, [bool]$ok) { if ($ok) { Pass $name } else { Fail $name } }

# Runners: label -> how to start init in a sandbox.
$Runners = @()
if ($OnWindows) {
    $Runners += 'cmd launcher (PowerShell 5.1)'
    if (Get-Command pwsh -ErrorAction SilentlyContinue) { $Runners += 'pwsh (PowerShell 7)' }
    else { Write-Host "[skip] PowerShell 7 runs (pwsh not installed)" }
}
else { $Runners += 'current PowerShell' }

function New-Sandbox {
    $dir = Join-Path ([IO.Path]::GetTempPath()) ('init-test-' + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path (Join-Path $dir 'scripts') | Out-Null
    Copy-Item -LiteralPath (Join-Path $Root '.env.example') -Destination $dir
    foreach ($f in 'init.ps1', 'init.cmd') {
        $src = Join-Path $Root "scripts\$f"
        if (Test-Path -LiteralPath $src) { Copy-Item -LiteralPath $src -Destination (Join-Path $dir 'scripts') }
    }
    return $dir
}

# Runs the init script in a sandbox with the given runner. Returns @{ Code; Output }.
function Invoke-Init([string]$Sandbox, [string]$Runner) {
    $old = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
    try {
        $ps1 = Join-Path $Sandbox 'scripts\init.ps1'
        switch -Wildcard ($Runner) {
            'cmd launcher*' { $out = & (Join-Path $Sandbox 'scripts\init.cmd') 2>&1 }
            'pwsh*'         { $out = & pwsh -NoProfile -ExecutionPolicy Bypass -File $ps1 2>&1 }
            default         { $out = & (Get-Process -Id $PID).Path -NoProfile -File (Join-Path $Sandbox 'scripts/init.ps1') 2>&1 }
        }
        return @{ Code = $LASTEXITCODE; Output = (($out | Out-String)) }
    }
    finally { $ErrorActionPreference = $old }
}

function Get-EnvValue([string]$Name, [string]$Path) {
    foreach ($line in [IO.File]::ReadAllText($Path).Split("`n")) {
        if ($line.StartsWith("$Name=")) { return $line.Substring($Name.Length + 1) }   # first match, like grep | head -1
    }
    return $null
}

foreach ($runner in $Runners) {
    Write-Host "--- $runner ---"
    $p = "[$runner] "

    # --- first run creates a valid .env ------------------------------------
    $sb = New-Sandbox
    $envPath = Join-Path $sb '.env'
    $r = Invoke-Init $sb $runner
    Check "${p}first run exits 0" ($r.Code -eq 0)
    Check "${p}.env is created" (Test-Path -LiteralPath $envPath)
    Check "${p}no temp folder is left behind" (@(Get-ChildItem -LiteralPath $sb -Force -Filter '.env.tmp-*').Count -eq 0)

    if (Test-Path -LiteralPath $envPath) {
        $enc = Get-EnvValue 'ENCRYPTION_KEY' $envPath
        $web = Get-EnvValue 'WEBUI_SECRET_KEY' $envPath
        Check "${p}ENCRYPTION_KEY is 64 hex chars" ($enc -cmatch '^[0-9a-f]{64}$')
        Check "${p}WEBUI_SECRET_KEY is 64 hex chars" ($web -cmatch '^[0-9a-f]{64}$')
        Check "${p}the two secrets differ" (($null -ne $enc) -and ($enc -ne $web))

        foreach ($kv in 'FREELLMAPI_TAG=v0.16.55', 'OPENWEBUI_TAG=v0.13.5', 'IMAGE_MODEL=auto', 'PORT=3001') {
            $name, $value = $kv -split '=', 2
            Check "${p}.env has $kv" ((Get-EnvValue $name $envPath) -ceq $value)
        }
        Check "${p}FREELLMAPI_API_KEY is left empty for the bootstrap step" ((Get-EnvValue 'FREELLMAPI_API_KEY' $envPath) -eq '')

        # Docker Compose needs plain UTF-8 and LF: a BOM would corrupt the first line.
        $bytes = [IO.File]::ReadAllBytes($envPath)
        $hasBom = ($bytes.Length -ge 3) -and ($bytes[0] -eq 0xEF) -and ($bytes[1] -eq 0xBB) -and ($bytes[2] -eq 0xBF)
        Check "${p}.env has no UTF-8 BOM" (-not $hasBom)
        Check "${p}.env has LF line endings (no CR)" (-not ($bytes -contains 13))

        if ($OnWindows) {
            $acl = Get-Acl -LiteralPath $envPath
            $me = [System.Security.Principal.WindowsIdentity]::GetCurrent().User
            $rules = @($acl.Access)
            $onlyMe = ($rules.Count -eq 1) -and
                      ($rules[0].IdentityReference.Translate([System.Security.Principal.SecurityIdentifier]) -eq $me) -and
                      ($rules[0].AccessControlType -eq 'Allow')
            Check "${p}.env is readable by the current user only (no inherited access)" ($acl.AreAccessRulesProtected -and $onlyMe)
        }
        else {
            $mode = (& stat -c '%a' $envPath)
            Check "${p}.env is mode 600" ($mode -eq '600')
        }

        $shown = ($enc -and $r.Output.Contains($enc)) -or ($web -and $r.Output.Contains($web))
        Check "${p}secrets are not printed" ([bool]$enc -and (-not $shown))

        # --- second run refuses to overwrite --------------------------------
        $before = (Get-FileHash -LiteralPath $envPath -Algorithm SHA256).Hash
        $r2 = Invoke-Init $sb $runner
        $after = (Get-FileHash -LiteralPath $envPath -Algorithm SHA256).Hash
        Check "${p}second run exits non-zero" ($r2.Code -ne 0)
        Check "${p}second run leaves .env unchanged" ($before -eq $after)
    }
    else {
        Fail "${p}remaining first-run and second-run checks skipped: no .env (output: $($r.Output.Trim()))"
    }
    Remove-Item -LiteralPath $sb -Recurse -Force

    # --- works when called from another directory ---------------------------
    $sb = New-Sandbox
    Push-Location ([IO.Path]::GetPathRoot($sb))
    try { $null = Invoke-Init $sb $runner } finally { Pop-Location }
    Check "${p}writes .env next to .env.example when run from elsewhere" (Test-Path -LiteralPath (Join-Path $sb '.env'))
    Remove-Item -LiteralPath $sb -Recurse -Force
}

# --- example file and gitignore (once) ---------------------------------------
Write-Host "--- repository ---"
$example = [IO.File]::ReadAllText((Join-Path $Root '.env.example'))
Check ".env.example contains no secret values" (-not ($example -match '(?m)^(ENCRYPTION_KEY|WEBUI_SECRET_KEY|FREELLMAPI_API_KEY)=\S'))

if (Get-Command git -ErrorAction SilentlyContinue) {
    $old = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
    & git -C $Root check-ignore -q .env 2>$null; $envIgnored = ($LASTEXITCODE -eq 0)
    & git -C $Root check-ignore -q .env.example 2>$null; $exampleIgnored = ($LASTEXITCODE -eq 0)
    $ErrorActionPreference = $old
    Check ".env is gitignored, .env.example is not" ($envIgnored -and (-not $exampleIgnored))
}
else {
    Write-Host "[skip] gitignore check (git not installed)"
}

Write-Host ''
if ($script:Failures -eq 0) { Write-Host 'All init.ps1 tests passed.' } else { Write-Host "$($script:Failures) init.ps1 test(s) failed." }
exit ([int]($script:Failures -gt 0))
