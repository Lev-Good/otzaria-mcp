# Run in PowerShell 7 on the owner's Windows account.
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$dist = Join-Path $root 'dist'
$records = @(Get-ChildItem (Join-Path $dist 'batch-part-*.json') | Sort-Object Name | ForEach-Object { Get-Content $_.FullName -Raw | ConvertFrom-Json })
if ($records.Count -ne 100 -or ($records.id | Select-Object -Unique).Count -ne 100) { throw 'Expected 100 unique allocations.' }
function Get-Hash([string]$value) {
  [Security.Cryptography.SHA256]::HashData([Text.Encoding]::UTF8.GetBytes($value))
}
function Hex([byte[]]$bytes) { [Convert]::ToHexString($bytes).ToLowerInvariant() }
$adminFile = Join-Path $dist 'shared-admin.dpapi'
if (Test-Path $adminFile) { throw 'Admin state exists. Preserve it; do not regenerate codes.' }
$keyBytes = [Security.Cryptography.ProtectedData]::Unprotect([IO.File]::ReadAllBytes((Join-Path $dist 'batch-key.dpapi')),$null,[Security.Cryptography.DataProtectionScope]::CurrentUser)
$rsa = [Security.Cryptography.RSA]::Create()
try {
  $n=0; $rsa.ImportPkcs8PrivateKey($keyBytes,[ref]$n)
  $admin = @(); $routes = @{}
  foreach ($r in $records) {
    $tokenBytes = $rsa.Decrypt([Convert]::FromBase64String($r.encrypted),[Security.Cryptography.RSAEncryptionPadding]::OaepSHA256)
    $code = Hex ([Security.Cryptography.RandomNumberGenerator]::GetBytes(32))
    $mcp = Hex (Get-Hash ('otzaria-mcp:' + $code))
    $key = Get-Hash ('otzaria-activation:' + $code)
    $iv = [Security.Cryptography.RandomNumberGenerator]::GetBytes(12)
    $cipher = [byte[]]::new($tokenBytes.Length); $tag = [byte[]]::new(16)
    $aes = [Security.Cryptography.AesGcm]::new($key,16)
    try { $aes.Encrypt($iv,$tokenBytes,$cipher,$tag) } finally { $aes.Dispose(); [Array]::Clear($tokenBytes,0,$tokenBytes.Length); [Array]::Clear($key,0,$key.Length) }
    $binding = 'F' + $r.id
    $routes[(Hex (Get-Hash $code))] = @{ binding=$binding; iv=[Convert]::ToBase64String($iv); data=[Convert]::ToBase64String([byte[]]($cipher + $tag)); mcpHash=(Hex (Get-Hash $mcp)) }
    $admin += @{ id=$r.id; code=$code; tunnel=$r.tunnel; service=$r.service; binding=$binding }
  }
  $adminBytes = [Text.Encoding]::UTF8.GetBytes(($admin | ConvertTo-Json -Depth 8 -Compress))
  try { [IO.File]::WriteAllBytes($adminFile,[Security.Cryptography.ProtectedData]::Protect($adminBytes,$null,[Security.Cryptography.DataProtectionScope]::CurrentUser)) } finally { [Array]::Clear($adminBytes,0,$adminBytes.Length) }
  [IO.File]::WriteAllText((Join-Path $dist 'shared-routes.json'),($routes | ConvertTo-Json -Depth 8 -Compress))
  Write-Host 'Prepared 100 personal codes. Admin list is protected with Windows DPAPI.'
} finally { $rsa.Dispose(); [Array]::Clear($keyBytes,0,$keyBytes.Length) }
