$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
$work=Join-Path $root ('dist/fault-test-'+[Guid]::NewGuid().ToString('N'))
$null=New-Item -ItemType Directory $work
$p=$null
try {
  $csc='C:\Windows\Microsoft.NET\Framework64\v4.0.30319\csc.exe'
  $fake=Join-Path $work 'fake.exe'
  & $csc /nologo /target:exe /reference:System.Web.Extensions.dll "/out:$fake" (Join-Path $root 'tests/FakeOfficial.cs')
  if($LASTEXITCODE -ne 0) { throw 'Fixture compilation failed' }
  $listener=[Net.Sockets.TcpListener]::new([Net.IPAddress]::Loopback,0)
  $listener.Start(); $port=([Net.IPEndPoint]$listener.LocalEndpoint).Port; $listener.Stop()
  $token=[Convert]::ToHexString([Security.Cryptography.RandomNumberGenerator]::GetBytes(32)).ToLowerInvariant()
  $signal=Join-Path $work 'signal'
  $si=[Diagnostics.ProcessStartInfo]::new((Join-Path $root 'dist/official-release/gateway.exe'))
  $si.UseShellExecute=$false; $si.CreateNoWindow=$true
  $si.Environment['PORT']=[string]$port; $si.Environment['MCP_AUTH_TOKEN']=$token
  $si.Environment['OTZARIA_OFFICIAL_EXE']=$fake; $si.Environment['FAKE_SIGNAL']=$signal
  $p=[Diagnostics.Process]::new(); $p.StartInfo=$si; $null=$p.Start()
  $base="http://127.0.0.1:$port"
  $headers=@{Authorization="Bearer $token"}
  function Rpc {
    Invoke-RestMethod "$base/mcp" -Method Post -Headers $headers -ContentType application/json -Body '{"jsonrpc":"2.0","id":1,"method":"tools/list","params":{}}' -TimeoutSec 30
  }
  $ready=$false
  for($i=0;$i -lt 100;$i++) {
    if($p.HasExited) { throw "Gateway exited $($p.ExitCode)" }
    try { $null=Invoke-RestMethod "$base/health" -TimeoutSec 1; $ready=$true; break } catch {}
    Start-Sleep -Milliseconds 200
  }
  if(!$ready) { throw 'Fake backend not ready' }
  foreach($mode in @('crash','invalid','wrong-id')) {
    [IO.File]::WriteAllText($signal,$mode)
    $failed=Rpc
    if($failed.error.code -ne -32000) { throw "Expected backend error for $mode" }
    $recovered=Rpc
    if($recovered.error -or $null -eq $recovered.result.tools) { throw "Recovery failed for $mode" }
    Write-Host "Recovered from $mode"
  }
  [IO.File]::WriteAllText($signal,'slow')
  $client=[Net.Http.HttpClient]::new()
  $client.DefaultRequestHeaders.Authorization=[Net.Http.Headers.AuthenticationHeaderValue]::new('Bearer',$token)
  $content=[Net.Http.StringContent]::new('{"jsonrpc":"2.0","id":2,"method":"tools/list","params":{}}',[Text.Encoding]::UTF8,'application/json')
  try {
    $pending=$client.PostAsync("$base/mcp",$content)
    for($i=0;$i -lt 100 -and !(Test-Path "$signal.entered");$i++) { Start-Sleep -Milliseconds 100 }
    if(!(Test-Path "$signal.entered")) { throw 'Slow request did not start' }
    $busy=Rpc
    if($busy.error.code -ne -32001) { throw 'Expected busy response' }
    $response=$pending.GetAwaiter().GetResult()
    $slow=$response.Content.ReadAsStringAsync().GetAwaiter().GetResult() | ConvertFrom-Json
    if($slow.error -or $slow.id -ne 2) { throw 'Slow request failed' }
    Write-Host 'Concurrent request rejected safely'
  } finally { $content.Dispose(); $client.Dispose() }
  try {
    $null=Invoke-WebRequest "$base/mcp" -Method Post -Headers $headers -ContentType application/json -Body '{'
    throw 'Invalid JSON accepted'
  } catch { if([int]$_.Exception.Response.StatusCode -ne 400) { throw } }
  Write-Host 'Fault tests passed'
} finally {
  if($p) { if(!$p.HasExited) { $p.Kill(); $p.WaitForExit(5000) | Out-Null }; $p.Dispose() }
  # Only remove the unique directory created for this test.
  $resolved=[IO.Path]::GetFullPath($work)
  if($resolved.StartsWith([IO.Path]::GetFullPath((Join-Path $root 'dist/fault-test-')),[StringComparison]::OrdinalIgnoreCase) -and (Test-Path $resolved)) {
    Remove-Item -LiteralPath $resolved -Recurse -Force
  }
}
