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

# Only the current user can access the path (the Windows equivalent of
# chmod 600/700). On a folder, the rule is inherited by files created inside it.
function Set-UserOnlyAccess([string]$Path, [switch]$Folder) {
    if (-not $OnWindows) {
        if ($Folder) { & chmod 700 $Path } else { & chmod 600 $Path }
        return
    }
    $me = [System.Security.Principal.WindowsIdentity]::GetCurrent().User
    $acl = Get-Acl -LiteralPath $Path
    $acl.SetAccessRuleProtection($true, $false)   # drop inherited rules
    foreach ($rule in @($acl.Access)) { [void]$acl.RemoveAccessRule($rule) }
    if ($Folder) {
        $inherit = [System.Security.AccessControl.InheritanceFlags]'ContainerInherit, ObjectInherit'
        $rule = New-Object System.Security.AccessControl.FileSystemAccessRule($me, 'FullControl', $inherit, 'None', 'Allow')
    }
    else {
        $rule = New-Object System.Security.AccessControl.FileSystemAccessRule($me, 'FullControl', 'Allow')
    }
    $acl.AddAccessRule($rule)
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

# Write the secrets inside a temp folder that only you can open, so the file is
# never readable by anyone else, not even briefly. Then move it into place.
# (UTF-8 without BOM, LF: a BOM would corrupt the first line for Docker Compose.)
$tmpDir = Join-Path $Root ('.env.tmp-' + [guid]::NewGuid().ToString('N'))
$failure = $null
$created = $false
try {
    New-Item -ItemType Directory -Path $tmpDir | Out-Null
    try { Set-UserOnlyAccess $tmpDir -Folder }
    catch {
        throw ("could not restrict access to your user ($($_.Exception.Message)). " +
               "Is the project on an NTFS drive? If it lives inside WSL, run ./scripts/init.sh from a WSL shell instead.")
    }
    $tmp = Join-Path $tmpDir '.env'
    [IO.File]::WriteAllText($tmp, $text, (New-Object System.Text.UTF8Encoding $false))
    Move-Item -LiteralPath $tmp -Destination $EnvFile
    $created = $true
    Set-UserOnlyAccess $EnvFile   # explicit, protected rule on the final file
}
catch {
    $failure = $_.Exception.Message
    # Don't leave a half-finished .env behind; nothing has used it yet.
    if ($created -and (Test-Path -LiteralPath $EnvFile)) { Remove-Item -LiteralPath $EnvFile -Force }
}
finally {
    if (Test-Path -LiteralPath $tmpDir) { Remove-Item -LiteralPath $tmpDir -Recurse -Force }
}
if ($failure) {
    Write-Host "[fail] $failure"
    exit 1
}

Write-Host "[ok]   Created $EnvFile with new ENCRYPTION_KEY and WEBUI_SECRET_KEY."
Write-Host "       Next: docker compose up -d freellmapi, then follow the README bootstrap steps."
exit 0
