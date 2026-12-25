# Run with PowerShell 7. The bundle is DPAPI-protected for the current Windows user.
param(
  [Parameter(Mandatory)][string]$BundleFile,
  [Parameter(Mandatory)][string]$OutputFile
)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$dist = Join-Path $root 'dist'
$null = New-Item -ItemType Directory -Force -Path $dist
$tmp = Join-Path $dist ('build-' + [Guid]::NewGuid().ToString('N'))
$null = New-Item -ItemType Directory -Path $tmp
$plain = $null
try {
  $plain = [Security.Cryptography.ProtectedData]::Unprotect([IO.File]::ReadAllBytes((Resolve-Path $BundleFile)), $null, [Security.Cryptography.DataProtectionScope]::CurrentUser)
  $bundle = [Text.Encoding]::UTF8.GetString($plain) | ConvertFrom-Json
  if ($bundle.mcp -notmatch '^[a-f0-9]{64}$' -or !$bundle.tunnel -or $bundle.url -ne 'https://otzaria-mcp.otzaria-mcp-f43054.workers.dev') {
    throw 'Invalid personal bundle.'
  }
  [IO.File]::WriteAllBytes((Join-Path $tmp 'bundle.json'), $plain)
  foreach ($item in @(@('kit/otzaria-mcp.exe','server.gz'), @('cloudflared.exe','cloudflared.gz'))) {
    $inputStream = [IO.File]::OpenRead((Join-Path $root $item[0]))
    $outputStream = [IO.File]::Create((Join-Path $tmp $item[1]))
    $zip = [IO.Compression.GZipStream]::new($outputStream, [IO.Compression.CompressionMode]::Compress)
    try { $inputStream.CopyTo($zip) } finally { $zip.Dispose(); $outputStream.Dispose(); $inputStream.Dispose() }
  }
  $run = [IO.File]::ReadAllText((Join-Path $PSScriptRoot 'friend-run.ps1'), [Text.Encoding]::UTF8)
  [IO.File]::WriteAllText((Join-Path $tmp 'run.ps1'), $run, [Text.UTF8Encoding]::new($true))
  $csc = 'C:\Windows\Microsoft.NET\Framework64\v4.0.30319\csc.exe'
  $output = [IO.Path]::GetFullPath($OutputFile)
  $sourceFile = Join-Path $PSScriptRoot 'FriendBootstrap.cs'
  $helpFile = Join-Path $PSScriptRoot 'friend-help.html'
  $manifestFile = Join-Path $PSScriptRoot 'friend-manifest.json'
  $guideFile = Join-Path $PSScriptRoot 'friend-guide.js'
  $argsList = @('/nologo','/codepage:65001','/target:exe','/optimize+',"/out:$output",
    "/resource:$(Join-Path $tmp 'server.gz'),server", "/resource:$(Join-Path $tmp 'cloudflared.gz'),cloudflared",
    "/resource:$(Join-Path $tmp 'run.ps1'),script", "/resource:$helpFile,help",
    "/resource:$manifestFile,manifest", "/resource:$guideFile,guide",
    "/resource:$(Join-Path $tmp 'bundle.json'),bundle", $sourceFile)
  & $csc @argsList
  if ($LASTEXITCODE -ne 0) { throw "Compilation failed: $LASTEXITCODE" }
  & $output --verify
  if ($LASTEXITCODE -ne 0) { throw 'Installer verification failed.' }
  Get-Item $output | Select-Object FullName, Length
} finally {
  if ($plain) { [Array]::Clear($plain,0,$plain.Length) }
  foreach ($name in @('bundle.json','server.gz','cloudflared.gz','run.ps1')) {
    $p = Join-Path $tmp $name
    if ([IO.File]::Exists($p)) { [IO.File]::Delete($p) }
  }
  [IO.Directory]::Delete($tmp, $false)
}
