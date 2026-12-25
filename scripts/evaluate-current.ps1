$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
$exe=Join-Path $root 'kit/otzaria-mcp.exe'
$listener=[Net.Sockets.TcpListener]::new([Net.IPAddress]::Loopback,0)
$listener.Start()
$port=([Net.IPEndPoint]$listener.LocalEndpoint).Port
$listener.Stop()
$token=[Convert]::ToHexString([Security.Cryptography.RandomNumberGenerator]::GetBytes(32)).ToLowerInvariant()
$info=[Diagnostics.ProcessStartInfo]::new($exe)
$info.UseShellExecute=$false
$info.CreateNoWindow=$true
$info.RedirectStandardError=$true
$info.RedirectStandardOutput=$true
$info.WorkingDirectory=Join-Path $root 'dist'
$info.Environment['PORT']=[string]$port
$info.Environment['MCP_AUTH_TOKEN']=$token
$p=[Diagnostics.Process]::new()
$p.StartInfo=$info
try {
  $null=$p.Start()
  $stderr=$p.StandardError.ReadToEndAsync()
  $stdout=$p.StandardOutput.ReadToEndAsync()
  $base="http://127.0.0.1:$port"
  $ready=$false
  for ($i=0;$i -lt 120;$i++) {
    if ($p.HasExited) { throw 'Current server exited.' }
    try { $health=Invoke-RestMethod "$base/health" -TimeoutSec 2; if ($health.status -eq 'ok') { $ready=$true; break } } catch {}
    Start-Sleep -Milliseconds 500
  }
  if (!$ready) { throw 'Current server did not become ready.' }
  $headers=@{Authorization="Bearer $token";Accept='application/json'}
  function Call-Local([string]$method,$parameters) {
    $body=@{jsonrpc='2.0';id=1;method=$method;params=$parameters} | ConvertTo-Json -Depth 12 -Compress
    Invoke-RestMethod "$base/mcp" -Method Post -Headers $headers -ContentType 'application/json; charset=utf-8' -Body ([Text.Encoding]::UTF8.GetBytes($body)) -TimeoutSec 120
  }
  $list=Call-Local 'tools/list' @{}
  $status=Call-Local 'tools/call' @{name='get_library_status';arguments=@{}}
  $statusData=$status.result.structuredContent
  $timer=[Diagnostics.Stopwatch]::StartNew()
  $search=Call-Local 'tools/call' @{name='search_otzaria';arguments=@{query='שבת';limit=3}}
  $timer.Stop()
  [pscustomobject]@{
    ToolCount=$list.result.tools.Count
    Tools=($list.result.tools.name -join ', ')
    DatabaseConnected=$statusData.db_connected
    IndexReady=$statusData.tantivy_ready
    SearchError=$null -ne $search.error
    SearchReturned=$search.result.structuredContent.count
    SearchMilliseconds=$timer.ElapsedMilliseconds
  } | Format-List
} finally {
  if (!$p.HasExited) { $p.Kill(); $p.WaitForExit(5000) | Out-Null }
  $p.Dispose()
}
