#Requires -Version 5.1
# Windows version of init.sh: creates .env from .env.example with freshly
# generated secrets. Refuses to overwrite an existing .env (regenerating
# ENCRYPTION_KEY would make FreeLLMAPI's stored provider keys unreadable).
# Never prints secret values. Run it with scripts\init.cmd (cmd or PowerShell).
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$Root = Split-Path -Parent $PSScriptRoot
$Example = Join-Path $Root '.env.example'
$EnvFile = Join-Path $Root '.env'
$OnWindows = [Environment]::OSVersion.Platform -eq [PlatformID]::Win32NT

if (Test-Path -LiteralPath $EnvFile) {
    Write-Host "[fail] $EnvFile already exists; not overwriting it."
    Write-Host "       Delete it yourself only if this is a brand-new install."
    exit 1
}
if (-not (Test-Path -LiteralPath $Example -PathType Leaf)) {
    Write-Host "[fail] $Example not found."
    exit 1
}

function New-RandomHex {
    $bytes = New-Object byte[] 32
    $rng = [System.Security.Cryptography.RandomNumberGenerator]::Create()
    try { $rng.GetBytes($bytes) } finally { $rng.Dispose() }
    return -join ($bytes | ForEach-Object { $_.ToString('x2') })
}

# Only the current user can read the file (the Windows equivalent of chmod 600).
function Set-UserOnlyAccess([string]$Path) {
    if (-not $OnWindows) { & chmod 600 $Path; return }
    $me = [System.Security.Principal.WindowsIdentity]::GetCurrent().User
    $acl = Get-Acl -LiteralPath $Path
    $acl.SetAccessRuleProtection($true, $false)   # drop inherited rules
    foreach ($rule in @($acl.Access)) { [void]$acl.RemoveAccessRule($rule) }
    $acl.AddAccessRule((New-Object System.Security.AccessControl.FileSystemAccessRule($me, 'FullControl', 'Allow')))
    Set-Acl -LiteralPath $Path -AclObject $acl
}

$EncryptionKey = New-RandomHex
$WebuiSecretKey = New-RandomHex

# Read the example, normalise to LF, fill in the two secrets.
$lines = [IO.File]::ReadAllText($Example).Replace("`r`n", "`n").Split("`n")
for ($i = 0; $i -lt $lines.Length; $i++) {
    if ($lines[$i] -match '^ENCRYPTION_KEY=') { $lines[$i] = "ENCRYPTION_KEY=$EncryptionKey" }
    elseif ($lines[$i] -match '^WEBUI_SECRET_KEY=') { $lines[$i] = "WEBUI_SECRET_KEY=$WebuiSecretKey" }
}
$text = $lines -join "`n"

# Write to a temp file (UTF-8 without BOM, LF), lock it down, then move it into place.
$tmp = Join-Path $Root ('.env.' + [guid]::NewGuid().ToString('N'))
try {
    [IO.File]::WriteAllText($tmp, '', (New-Object System.Text.UTF8Encoding $false))
    Set-UserOnlyAccess $tmp
    [IO.File]::WriteAllText($tmp, $text, (New-Object System.Text.UTF8Encoding $false))
    Move-Item -LiteralPath $tmp -Destination $EnvFile
}
finally {
    if (Test-Path -LiteralPath $tmp) { Remove-Item -LiteralPath $tmp -Force }
}

Write-Host "[ok]   Created $EnvFile with new ENCRYPTION_KEY and WEBUI_SECRET_KEY."
Write-Host "       Next: docker compose up -d freellmapi, then follow the README bootstrap steps."
exit 0
