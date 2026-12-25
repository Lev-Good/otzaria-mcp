$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$out = Join-Path $root 'dist'
$null = New-Item -ItemType Directory -Force -Path $out
$bomScript = Join-Path $out 'setup-bom.ps1'
$script = [IO.File]::ReadAllText((Join-Path $PSScriptRoot 'setup.ps1'), [Text.Encoding]::UTF8)
[IO.File]::WriteAllText($bomScript, $script, (New-Object Text.UTF8Encoding($true)))
$csc = 'C:\Windows\Microsoft.NET\Framework64\v4.0.30319\csc.exe'
foreach ($item in @(@('kit\otzaria-mcp.exe','server.gz'), @('cloudflared.exe','cloudflared.gz'))) {
  $inputStream = [IO.File]::OpenRead((Join-Path $root $item[0]))
  $outputStream = [IO.File]::Create((Join-Path $out $item[1]))
  $zip = New-Object IO.Compression.GZipStream($outputStream, [IO.Compression.CompressionMode]::Compress)
  try { $inputStream.CopyTo($zip) } finally { $zip.Dispose(); $outputStream.Dispose(); $inputStream.Dispose() }
}
$argsList = @('/nologo','/codepage:65001','/target:exe','/optimize+',"/out:$out\OtzariaSetup.exe",
  "/resource:$out\server.gz,server",
  "/resource:$out\cloudflared.gz,cloudflared",
  "/resource:$bomScript,script",
  "/resource:$PSScriptRoot\manifest.json,manifest",
  "/resource:$PSScriptRoot\guide.js,guide",
  "/resource:$PSScriptRoot\help.html,help",
  "$PSScriptRoot\Bootstrap.cs")
& $csc @argsList
if ($LASTEXITCODE -ne 0) { throw "Compilation failed: $LASTEXITCODE" }
Get-Item (Join-Path $out 'OtzariaSetup.exe') | Select-Object FullName,Length
