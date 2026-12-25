param(
  [ValidateSet('List','Show','Test','Export')][string]$Action = 'List',
  [ValidatePattern('^\d{3}$')][string]$Id = '001'
)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$bytes = [Security.Cryptography.ProtectedData]::Unprotect([IO.File]::ReadAllBytes((Join-Path $root 'dist/shared-admin.dpapi')),$null,[Security.Cryptography.DataProtectionScope]::CurrentUser)
try { $users = [Text.Encoding]::UTF8.GetString($bytes) | ConvertFrom-Json }
finally { [Array]::Clear($bytes,0,$bytes.Length) }
if ($Action -eq 'List') {
  $users | Select-Object id | Format-Table
  Write-Host 'להצגת קוד אישי הפעילו עם -Action Show -Id 001. לייצוא הרשימה עם הקודים הפעילו -Action Export.'
  return
}
if ($Action -eq 'Export') {
  $path = Join-Path $root 'dist/shared-codes-private.csv'
  if (Test-Path $path) { throw 'Export already exists. Move it securely before exporting again.' }
  $users | Select-Object id,code | Export-Csv -LiteralPath $path -NoTypeInformation -Encoding UTF8
  Write-Host "הרשימה נשמרה בקובץ גלוי ורגיש: $path"
  return
}
$user = $users | Where-Object id -eq $Id
if (!$user) { throw 'Unknown ID.' }
if ($Action -eq 'Show') {
  Write-Host ("משתמש " + $Id + " קוד אישי")
  Write-Host $user.code
  return
}
$base = 'https://otzaria-shared.otzaria-mcp-f43054.workers.dev'
$result = Invoke-RestMethod ($base + '/activate') -Method Post -Headers @{Authorization='Bearer ' + $user.code}
$expected = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData([Text.Encoding]::UTF8.GetBytes('otzaria-mcp:' + $user.code))).ToLowerInvariant()
if (!$result.tunnel -or $result.mcp -ne $expected) { throw 'Activation response invalid.' }
try {
  $null = Invoke-WebRequest ($base + '/activate') -Method Post -Headers @{Authorization='Bearer ' + ('0' * 64)}
  throw 'Unexpected acceptance.'
} catch {
  if ([int]$_.Exception.Response.StatusCode -ne 401) { throw }
}
$bundle = @{mcp=$result.mcp;tunnel=$result.tunnel;url=$base} | ConvertTo-Json -Compress
$plain = [Text.Encoding]::UTF8.GetBytes($bundle)
$path = Join-Path $root ("dist/shared-test-" + $Id + '.dpapi')
try { [IO.File]::WriteAllBytes($path,[Security.Cryptography.ProtectedData]::Protect($plain,$null,[Security.Cryptography.DataProtectionScope]::CurrentUser)) }
finally { [Array]::Clear($plain,0,$plain.Length) }
Write-Host ("Activation and rejection verified for " + $Id + ". Protected test bundle saved.")
