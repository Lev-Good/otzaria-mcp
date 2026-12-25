$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$dist = Join-Path $root 'dist'
$csc = 'C:\Windows\Microsoft.NET\Framework64\v4.0.30319\csc.exe'
$output = Join-Path $dist 'Otzaria-Desktop-Setup-v2.exe'
$argsList = @('/nologo','/codepage:65001','/target:winexe','/optimize+','/reference:System.Security.dll','/reference:System.Windows.Forms.dll','/reference:System.Drawing.dll','/reference:System.Web.Extensions.dll',"/out:$output",
  "/resource:$(Join-Path $dist 'server.gz'),server", "/resource:$(Join-Path $dist 'cloudflared.gz'),cloudflared",
  "/resource:$(Join-Path $PSScriptRoot 'shared-help.html'),help",
  "/resource:$(Join-Path $PSScriptRoot 'friend-manifest.json'),manifest", "/resource:$(Join-Path $PSScriptRoot 'friend-guide.js'),guide",
  (Join-Path $PSScriptRoot 'GuiBootstrap.cs'))
& $csc @argsList
if ($LASTEXITCODE -ne 0) { throw 'Compilation failed.' }
$verify = Start-Process -FilePath $output -ArgumentList '--verify' -Wait -PassThru
if ($verify.ExitCode -ne 0) { throw 'Resource verification failed.' }
Get-Item $output | Select-Object FullName,Length
