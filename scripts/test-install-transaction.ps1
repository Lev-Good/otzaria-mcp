$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
$work=Join-Path $root ('dist/install-test-'+[Guid]::NewGuid().ToString('N'))
$null=New-Item -ItemType Directory $work
try {
  $csc='C:\Windows\Microsoft.NET\Framework64\v4.0.30319\csc.exe'
  $exe=Join-Path $work 'test.exe'
  & $csc /nologo /target:exe /main:InstallTransactionTests /reference:System.Security.dll /reference:System.Windows.Forms.dll /reference:System.Drawing.dll /reference:System.Web.Extensions.dll "/out:$exe" (Join-Path $root 'installer/GuiBootstrap.cs') (Join-Path $root 'tests/InstallTransactionTests.cs')
  if($LASTEXITCODE -ne 0) { throw 'Test compilation failed' }
  & $exe $work
  if($LASTEXITCODE -ne 0) { throw 'Transaction test failed' }
  Write-Host 'Install success and rollback passed'
} finally {
  $resolved=[IO.Path]::GetFullPath($work)
  if($resolved.StartsWith([IO.Path]::GetFullPath((Join-Path $root 'dist/install-test-')),[StringComparison]::OrdinalIgnoreCase) -and (Test-Path $resolved)) {
    Remove-Item -LiteralPath $resolved -Recurse -Force
  }
}
