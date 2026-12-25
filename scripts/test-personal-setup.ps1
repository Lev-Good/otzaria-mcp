$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
$work=Join-Path $root ('dist/personal-test-'+[Guid]::NewGuid().ToString('N'))
$null=New-Item -ItemType Directory $work
try {
  $csc='C:\Windows\Microsoft.NET\Framework64\v4.0.30319\csc.exe'
  $exe=Join-Path $work 'test.exe'
  $template=Join-Path $root 'dist/official-release/personal-worker.template.js'
  & $csc /nologo /target:exe /main:PersonalSetupTests /define:PERSONAL_SETUP /reference:System.Security.dll /reference:System.Windows.Forms.dll /reference:System.Drawing.dll /reference:System.Web.Extensions.dll /reference:System.Net.Http.dll "/resource:$template,personal-worker" "/out:$exe" (Join-Path $root 'installer/GuiBootstrap.cs') (Join-Path $root 'installer/PersonalSetup.cs') (Join-Path $root 'tests/PersonalSetupTests.cs')
  if($LASTEXITCODE -ne 0) { throw 'Test compilation failed' }
  & $exe
  if($LASTEXITCODE -ne 0) { throw 'Personal setup test failed' }
  Write-Host 'Personal provisioning mock tests passed'
} finally {
  $resolved=[IO.Path]::GetFullPath($work)
  if($resolved.StartsWith([IO.Path]::GetFullPath((Join-Path $root 'dist/personal-test-')),[StringComparison]::OrdinalIgnoreCase) -and (Test-Path $resolved)) {
    Remove-Item -LiteralPath $resolved -Recurse -Force
  }
}
