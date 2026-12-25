# Run with PowerShell 7 as the Windows user who created dist/pilot-token.dpapi.
param([ValidateSet('quic','http2')][string]$Protocol = 'quic')
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$dir = Join-Path $root 'dist'
$tokenFile = Join-Path $dir 'pilot-mcp.dpapi'
if (!(Test-Path $tokenFile)) {
  $bytes = [Security.Cryptography.RandomNumberGenerator]::GetBytes(32)
  $secret = [Convert]::ToHexString($bytes).ToLowerInvariant()
  $protected = [Security.Cryptography.ProtectedData]::Protect([Text.Encoding]::UTF8.GetBytes($secret), $null, [Security.Cryptography.DataProtectionScope]::CurrentUser)
  [IO.File]::WriteAllBytes($tokenFile, $protected)
} else {
  $secret = [Text.Encoding]::UTF8.GetString([Security.Cryptography.ProtectedData]::Unprotect([IO.File]::ReadAllBytes($tokenFile), $null, [Security.Cryptography.DataProtectionScope]::CurrentUser))
}
$tunnel = [Text.Encoding]::UTF8.GetString([Security.Cryptography.ProtectedData]::Unprotect([IO.File]::ReadAllBytes((Join-Path $dir 'pilot-token.dpapi')), $null, [Security.Cryptography.DataProtectionScope]::CurrentUser))
$env:MCP_AUTH_TOKEN = $secret
$env:PORT = '8787'
$env:TUNNEL_TOKEN = $tunnel
$env:TUNNEL_TRANSPORT_PROTOCOL = $Protocol
$work = Join-Path $dir 'smoke-test'
$serverProc = $null
$tunnelProc = $null
try {
  $serverProc = Start-Process (Join-Path $root 'kit/otzaria-mcp.exe') -WorkingDirectory $work -WindowStyle Hidden -PassThru -RedirectStandardOutput (Join-Path $dir 'pilot-server.out') -RedirectStandardError (Join-Path $dir 'pilot-server.err')
  Start-Sleep -Seconds 3
  if ($serverProc.HasExited) { throw 'Local MCP server exited; port may be occupied.' }
  $tunnelProc = Start-Process (Join-Path $root 'cloudflared.exe') -ArgumentList @('tunnel','--protocol',$Protocol,'--no-autoupdate','run') -WorkingDirectory $work -WindowStyle Hidden -PassThru -RedirectStandardOutput (Join-Path $dir 'pilot-tunnel.out') -RedirectStandardError (Join-Path $dir 'pilot-tunnel.err')
  $headers = @{ Authorization = "Bearer $secret"; Accept = 'application/json, text/event-stream' }
  $body = '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-03-26","capabilities":{},"clientInfo":{"name":"pilot","version":"1"}}}'
  $connected = $false
  for ($i=0; $i -lt 20; $i++) {
    Start-Sleep -Seconds 2
    if ($tunnelProc.HasExited) { break }
    try {
      $result = Invoke-RestMethod 'https://otzaria-mcp.otzaria-mcp-f43054.workers.dev/mcp' -Method Post -Headers $headers -ContentType 'application/json' -Body $body -TimeoutSec 10
      if ($result.result) { $connected = $true; break }
    } catch {}
  }
  Write-Host "Public VPC initialize succeeded: $connected"
  if ($connected) {
    $list = Invoke-RestMethod 'https://otzaria-mcp.otzaria-mcp-f43054.workers.dev/mcp' -Method Post -Headers $headers -ContentType 'application/json' -Body '{"jsonrpc":"2.0","id":2,"method":"tools/list"}'
    Write-Host "Tools returned: $($list.result.tools.Count)"
    try {
      $null = Invoke-WebRequest 'https://otzaria-mcp.otzaria-mcp-f43054.workers.dev/mcp' -Method Post -ContentType 'application/json' -Body '{"jsonrpc":"2.0","id":1,"method":"ping"}'
      Write-Host 'Unauthenticated request unexpectedly succeeded'
    } catch { Write-Host "Unauthenticated HTTP status: $([int]$_.Exception.Response.StatusCode)" }
  }
} finally {
  foreach ($p in @($tunnelProc, $serverProc)) { if ($p -and !$p.HasExited) { Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue } }
  Remove-Item Env:TUNNEL_TOKEN,Env:MCP_AUTH_TOKEN,Env:TUNNEL_TRANSPORT_PROTOCOL -ErrorAction SilentlyContinue
}
