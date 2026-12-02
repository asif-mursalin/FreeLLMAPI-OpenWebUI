#Requires -Version 5.1
# Windows version of smoke-test.sh: end-to-end checks for the running stack.
# Prints one [ok]/[fail] line per check (same names as smoke-test.sh) and exits
# 0 only if every check passes. Reads the unified key from .env and never
# prints it. Needs only Docker: JSON and HTTP use built-in PowerShell.
#
# Usage:  scripts\smoke-test.cmd
#         PowerShell: $env:SMOKE_SKIP_IMAGE = "1"; scripts\smoke-test.cmd
#         cmd:        set "SMOKE_SKIP_IMAGE=1" && scripts\smoke-test.cmd
#
# The image check uses a short prompt (Pollinations, the free image provider,
# refuses long prompts when busy) and waits 46 s before its one retry
# (Pollinations allows 1 image every 45 s per IP).
Set-StrictMode -Version Latest
# 'Continue', not 'Stop': in Windows PowerShell 5.1 a native command writing to
# stderr would otherwise throw. Every failure is checked explicitly instead.
$ErrorActionPreference = 'Continue'
$ProgressPreference = 'SilentlyContinue'   # makes Invoke-WebRequest much faster on 5.1

$Root = Split-Path -Parent $PSScriptRoot
Push-Location -LiteralPath $Root   # docker compose finds the project from here
$Api = 'http://127.0.0.1:3001'
$WebUi = 'http://127.0.0.1:3000'
$script:Failures = 0
function Pass([string]$m) { Write-Host "[ok]   $m" }
function Fail([string]$m) { Write-Host "[fail] $m"; $script:Failures++ }
function Skip([string]$m) { Write-Host "[skip] $m" }
function Exit-Smoke([int]$Code) { Pop-Location; exit $Code }   # back to the caller's folder

# Any unexpected error counts as a failed check, so the script can never
# report success after silently skipping one. The key is hidden.
trap {
    $msg = [string]$_.Exception.Message
    $k = Get-Variable -Name Key -Scope Script -ValueOnly -ErrorAction SilentlyContinue
    if ($k) { $msg = $msg.Replace($k, 'freellmapi-***') }
    Write-Host "[fail] unexpected error: $msg"
    $script:Failures++
    continue
}

if (-not (Get-Command docker -ErrorAction SilentlyContinue)) { Write-Host "[fail] 'docker' is not installed"; Exit-Smoke 1 }

function Get-EnvValue([string]$Name) {
    $path = Join-Path $Root '.env'
    if (-not (Test-Path -LiteralPath $path)) { return '' }
    foreach ($line in [IO.File]::ReadAllText($path).Split("`n")) {
        $line = $line.TrimEnd("`r")
        if ($line.StartsWith("$Name=")) { return $line.Substring($Name.Length + 1) }
    }
    return ''
}
$Key = Get-EnvValue 'FREELLMAPI_API_KEY'

# Hide the key in anything we echo from a response.
function Hide-Key([string]$Text) {
    if ($Key) { return $Text.Replace($Key, 'freellmapi-***') }
    return $Text
}

# Property lookup that returns $null instead of throwing under StrictMode.
function Get-Prop($Object, [string]$Name) {
    if ($null -eq $Object) { return $null }
    $p = $Object.PSObject.Properties[$Name]
    if ($null -eq $p) { return $null }
    return $p.Value
}

# Array lookup: a missing or null property gives an empty array, not @($null).
function Get-Array($Object, [string]$Name) {
    $v = Get-Prop $Object $Name
    if ($null -eq $v) { return , @() }
    return , @($v)
}

# Runs a native command; returns @{ Code; Out } without throwing.
function Invoke-Native([string]$Exe, [string[]]$Arguments) {
    $out = & $Exe @Arguments 2>$null
    return @{ Code = $LASTEXITCODE; Out = (($out | Out-String).Trim()) }
}

# HTTP request that never throws; returns @{ Status; Body } (Status 0 = no response).
function Invoke-Api([string]$Method, [string]$Url, [string]$Body, [int]$TimeoutSec) {
    $params = @{ Uri = $Url; Method = $Method; UseBasicParsing = $true; TimeoutSec = $TimeoutSec }
    if ($Key) { $params.Headers = @{ Authorization = "Bearer $Key" } }
    if ($Body) { $params.Body = [Text.Encoding]::UTF8.GetBytes($Body); $params.ContentType = 'application/json' }
    try {
        $r = Invoke-WebRequest @params
        return @{ Status = [int]$r.StatusCode; Body = [string]$r.Content }
    }
    catch {
        $resp = Get-Prop $_.Exception 'Response'
        if ($null -eq $resp) { return @{ Status = 0; Body = '' } }
        $text = ''
        if ($_.ErrorDetails -and $_.ErrorDetails.Message) { $text = $_.ErrorDetails.Message }
        elseif ($resp -is [System.Net.HttpWebResponse]) {
            try { $text = (New-Object IO.StreamReader($resp.GetResponseStream())).ReadToEnd() } catch { $text = '' }
        }
        return @{ Status = [int]$resp.StatusCode; Body = $text }
    }
}
function Test-Retryable([int]$Status) { return ($Status -eq 0) -or ($Status -eq 402) -or ($Status -eq 429) -or ($Status -ge 500) }
function ConvertFrom-JsonSafe([string]$Text) {
    if ([string]::IsNullOrWhiteSpace($Text)) { return $null }
    try { return ($Text | ConvertFrom-Json) } catch { return $null }
}
function Get-ErrorSnippet([string]$Body) {
    $j = ConvertFrom-JsonSafe $Body
    $err = Get-Prop $j 'error'
    $msg = Get-Prop $err 'message'
    if ($null -eq $msg) { $msg = $err }
    if ($null -eq $msg) { return '' }
    $msg = Hide-Key ([string]$msg)   # hide first, so a cut can't leave part of the key
    if ($msg.Length -gt 200) { $msg = $msg.Substring(0, 200) }
    return $msg
}

# --- static ------------------------------------------------------------------
$cfgRun = Invoke-Native 'docker' @('compose', 'config', '--format', 'json')
$cfg = $null
if ($cfgRun.Code -eq 0) { $cfg = ConvertFrom-JsonSafe $cfgRun.Out }
if ($null -ne $cfg) {
    Pass "docker compose config is valid"
    $services = @((Get-Prop $cfg 'services').PSObject.Properties | ForEach-Object { $_.Value })
    $pinned = $true; $local = $true
    foreach ($svc in $services) {
        $img = [string](Get-Prop $svc 'image')
        if (($img -notmatch ':[^/]+$') -or ($img -match ':latest$')) { $pinned = $false }
    }
    foreach ($port in (Get-Array (Get-Prop (Get-Prop $cfg 'services') 'freellmapi') 'ports')) {
        if ((Get-Prop $port 'host_ip') -ne '127.0.0.1') { $local = $false }
    }
    if ($pinned) { Pass "every image has a pinned tag (no :latest)" } else { Fail "every image has a pinned tag (no :latest)" }
    if ($local) { Pass "compose publishes freellmapi on 127.0.0.1 only" } else { Fail "compose publishes freellmapi on 127.0.0.1 only" }
}
else {
    Fail "docker compose config is valid (is .env present? run scripts\init.cmd)"
}

# --- exposure ----------------------------------------------------------------
if (Get-Command Get-NetTCPConnection -ErrorAction SilentlyContinue) {
    $listeners = @(Get-NetTCPConnection -State Listen -LocalPort 3001 -ErrorAction SilentlyContinue |
        ForEach-Object { "$($_.LocalAddress):$($_.LocalPort)" } | Sort-Object -Unique)
    if ($listeners.Count -eq 0) {
        Fail "port 3001 (freellmapi) listens on 127.0.0.1 only (found: none visible to Get-NetTCPConnection)"
    }
    elseif (@($listeners | Where-Object { $_ -notmatch '^127\.0\.0\.1:' }).Count -eq 0) {
        Pass "port 3001 (freellmapi) listens on 127.0.0.1 only"
    }
    else { Fail "port 3001 (freellmapi) listens on 127.0.0.1 only (found: $($listeners -join ' '))" }
}
else { Skip "listening-port check (Get-NetTCPConnection not available)" }

# --- containers --------------------------------------------------------------
foreach ($svc in 'freellmapi', 'open-webui') {
    $id = (Invoke-Native 'docker' @('compose', 'ps', '-aq', $svc)).Out
    $state = 'not created'
    if ($id) {
        $state = (Invoke-Native 'docker' @('inspect', '-f', '{{.State.Status}}/{{if .State.Health}}{{.State.Health.Status}}{{else}}none{{end}}', $id)).Out
    }
    if ($state -eq 'running/healthy') { Pass "$svc container is running and healthy" }
    else { Fail "$svc container is running and healthy (state: $state; try: docker compose up -d)" }
}

$ping = Invoke-Native 'docker' @('compose', 'exec', '-T', 'open-webui', 'curl', '-fsS', '--max-time', '5', 'http://freellmapi:3001/api/ping')
if ($ping.Code -eq 0) { Pass "open-webui reaches freellmapi over the compose network" }
else { Fail "open-webui reaches freellmapi over the compose network" }

if ((Invoke-Api 'GET' "$WebUi/health" '' 5).Status -eq 200) { Pass "open-webui answers on $WebUi" }
else { Fail "open-webui answers on $WebUi" }
if ((Invoke-Api 'GET' "$Api/api/ping" '' 5).Status -eq 200) { Pass "freellmapi answers on $Api" }
else { Fail "freellmapi answers on $Api" }

# --- API (needs the unified key) --------------------------------------------
if (-not $Key) {
    Fail "FREELLMAPI_API_KEY is set in .env (copy the unified key from the dashboard at $Api)"
    Write-Host ''
    Write-Host "$($script:Failures) check(s) failed."
    Exit-Smoke 1
}
Pass "FREELLMAPI_API_KEY is set in .env"

$r = Invoke-Api 'GET' "$Api/v1/models" '' 15
$count = (Get-Array (ConvertFrom-JsonSafe $r.Body) 'data').Count
if (($r.Status -eq 200) -and ($count -ge 1)) { Pass "GET /v1/models lists $count models" }
else { Fail "GET /v1/models lists at least 1 model (HTTP $($r.Status); wrong key?)" }

$chat = '{"model":"auto","messages":[{"role":"user","content":"Reply with the single word: pong"}],"max_tokens":200}'
$r = Invoke-Api 'POST' "$Api/v1/chat/completions" $chat 90
if (Test-Retryable $r.Status) { Start-Sleep -Seconds 3; $r = Invoke-Api 'POST' "$Api/v1/chat/completions" $chat 90 }
$content = $null
$choices = Get-Array (ConvertFrom-JsonSafe $r.Body) 'choices'
if ($choices.Count -gt 0) { $content = Get-Prop (Get-Prop $choices[0] 'message') 'content' }
if (($r.Status -eq 200) -and ($content -is [string]) -and ($content.Length -gt 0)) {
    Pass "POST /v1/chat/completions (auto) returns a reply"
}
else { Fail "POST /v1/chat/completions (auto) returns a reply (HTTP $($r.Status): $(Get-ErrorSnippet $r.Body))" }

if ("$env:SMOKE_SKIP_IMAGE".Trim() -eq '1') {
    Skip "image generation (SMOKE_SKIP_IMAGE=1)"
}
else {
    $img = '{"model":"auto","prompt":"a red apple","n":1,"size":"512x512","response_format":"b64_json"}'
    $r = Invoke-Api 'POST' "$Api/v1/images/generations" $img 120
    if (Test-Retryable $r.Status) {
        Write-Host "       image provider busy or rate-limited (HTTP $($r.Status)); retrying in 46 s..."
        Start-Sleep -Seconds 46
        $r = Invoke-Api 'POST' "$Api/v1/images/generations" $img 120
    }
    $image = $null
    $data = Get-Array (ConvertFrom-JsonSafe $r.Body) 'data'
    if ($data.Count -gt 0) {
        $image = Get-Prop $data[0] 'b64_json'
        if (-not $image) { $image = Get-Prop $data[0] 'url' }
    }
    if (($r.Status -eq 200) -and ($image -is [string]) -and ($image.Length -gt 0)) {
        Pass "POST /v1/images/generations returns an image"
    }
    else { Fail "POST /v1/images/generations returns an image (HTTP $($r.Status): $(Get-ErrorSnippet $r.Body))" }
}

Write-Host ''
if ($script:Failures -eq 0) { Write-Host 'All smoke checks passed.' } else { Write-Host "$($script:Failures) check(s) failed." }
Exit-Smoke ([int]($script:Failures -gt 0))
