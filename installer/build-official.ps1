param(
  [string]$OfficialExe = (Join-Path (Split-Path -Parent $PSScriptRoot) 'dist/official-bin/otzaria-mcp-windows-x86_64.exe')
)
$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
$out=Join-Path $root 'dist/official-release'
$null=New-Item -ItemType Directory -Force $out
$expected='06FAC1893CEA41BACD2273CBF514FF5B03EF04CE3F75F5E3B946E1BEEADF741E'
if ((Get-FileHash -LiteralPath $OfficialExe -Algorithm SHA256).Hash -ne $expected) { throw 'Official binary hash mismatch.' }
$csc='C:\Windows\Microsoft.NET\Framework64\v4.0.30319\csc.exe'
$gateway=Join-Path $out 'gateway.exe'
& $csc /nologo /codepage:65001 /target:winexe /optimize+ /reference:System.Web.Extensions.dll "/out:$gateway" (Join-Path $PSScriptRoot 'OfficialGateway.cs')
if ($LASTEXITCODE -ne 0) { throw 'Gateway compilation failed.' }
foreach ($pair in @(@($gateway,'server.gz'),@($OfficialExe,'official.gz'),@((Join-Path $root 'cloudflared.exe'),'cloudflared.gz'))) {
  $input=[IO.File]::OpenRead($pair[0])
  $output=[IO.File]::Create((Join-Path $out $pair[1]))
  $zip=[IO.Compression.GZipStream]::new($output,[IO.Compression.CompressionMode]::Compress)
  try { $input.CopyTo($zip) } finally { $zip.Dispose(); $output.Dispose(); $input.Dispose() }
}
$setup=Join-Path $out 'Otzaria-Official-Setup.exe'
$personal=[IO.File]::ReadAllText((Join-Path $PSScriptRoot 'personal-worker.js'))
$personal=$personal.Replace('__GUIDANCE__',[IO.File]::ReadAllText((Join-Path $PSScriptRoot 'chat-guidance.json')))
$personal=$personal.Replace('__SKILLS_ADAPTER__',[IO.File]::ReadAllText((Join-Path $PSScriptRoot 'skills-adapter.js')))
$skill=[IO.File]::ReadAllText((Join-Path $root 'skills/otzaria-research/SKILL.md'))
$personal=$personal.Replace('__SKILL_TEXT__',(ConvertTo-Json -InputObject $skill -Compress))
$personalFile=Join-Path $out 'personal-worker.template.js'
[IO.File]::WriteAllText($personalFile,$personal,[Text.UTF8Encoding]::new($false))
$argsList=@('/nologo','/codepage:65001','/target:winexe','/optimize+','/reference:System.Security.dll',
  '/reference:System.Windows.Forms.dll','/reference:System.Drawing.dll','/reference:System.Web.Extensions.dll',
  "/out:$setup","/resource:$(Join-Path $out 'server.gz'),server",
  "/resource:$(Join-Path $out 'official.gz'),official","/resource:$(Join-Path $out 'cloudflared.gz'),cloudflared",
  "/resource:$(Join-Path $PSScriptRoot 'official-help.html'),help",
  "/resource:$(Join-Path $PSScriptRoot 'friend-manifest.json'),manifest",
  "/resource:$(Join-Path $PSScriptRoot 'friend-guide.js'),guide","/resource:$personalFile,personal-worker",
  '/reference:System.Net.Http.dll','/define:PERSONAL_SETUP',
  (Join-Path $PSScriptRoot 'GuiBootstrap.cs'),(Join-Path $PSScriptRoot 'PersonalSetup.cs'))
& $csc @argsList
if ($LASTEXITCODE -ne 0) { throw 'Setup compilation failed.' }
$verify=Start-Process -FilePath $setup -ArgumentList '--verify-official' -Wait -PassThru
if ($verify.ExitCode -ne 0) { throw 'Setup resource verification failed.' }
Get-Item $setup | Select-Object FullName,Length
