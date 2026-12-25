param([string]$ReleaseDir=(Join-Path (Split-Path -Parent $PSScriptRoot) 'dist/official-release'))
$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
$assembly=[Reflection.Assembly]::LoadFile((Resolve-Path (Join-Path $ReleaseDir 'Otzaria-Official-Setup.exe')).Path)
function Get-StreamHash([IO.Stream]$Stream) {
  $sha=[Security.Cryptography.SHA256]::Create()
  try { [Convert]::ToHexString($sha.ComputeHash($Stream)) } finally { $sha.Dispose() }
}
$expected=@{
  server=(Join-Path $ReleaseDir 'gateway.exe')
  official=(Join-Path $root 'dist/official-bin/otzaria-mcp-windows-x86_64.exe')
  cloudflared=(Join-Path $root 'cloudflared.exe')
  help=(Join-Path $root 'installer/official-help.html')
  manifest=(Join-Path $root 'installer/friend-manifest.json')
  guide=(Join-Path $root 'installer/friend-guide.js')
  'personal-worker'=(Join-Path $ReleaseDir 'personal-worker.template.js')
}
foreach($name in $expected.Keys) {
  $stream=$assembly.GetManifestResourceStream($name)
  if(!$stream) { throw "Missing resource: $name" }
  try {
    if($name -in @('server','official','cloudflared')) {
      $zip=[IO.Compression.GZipStream]::new($stream,[IO.Compression.CompressionMode]::Decompress)
      try { $actual=Get-StreamHash $zip } finally { $zip.Dispose() }
    } else { $actual=Get-StreamHash $stream }
    $wanted=(Get-FileHash -LiteralPath $expected[$name] -Algorithm SHA256).Hash
    if($actual -ne $wanted) { throw "Resource hash mismatch: $name" }
    Write-Host "Verified $name"
  } finally { $stream.Dispose() }
}
