#Requires -Version 5.1
$ErrorActionPreference = "Stop"
$ProjectRoot = Split-Path -Parent $PSScriptRoot
Set-Location $ProjectRoot

# Load .env variables into process
$envFile = Join-Path $ProjectRoot ".env"
if (-not (Test-Path $envFile)) {
  throw ".env file missing in C:\otzaria-mcp"
}
Get-Content $envFile | ForEach-Object {
  $line = $_.Trim()
  if ($line -and -not $line.StartsWith("#") -and $line.Contains("=")) {
    $parts = $line.Split("=", 2)
    [System.Environment]::SetEnvironmentVariable($parts[0].Trim(), $parts[1].Trim(), "Process")
  }
}

# Apply NetFree / Etrog CA bundle
$bundlePath = Join-Path $ProjectRoot "certs\ca-bundle.pem"
if (-not (Test-Path $bundlePath)) {
  & (Join-Path $PSScriptRoot "setup-certs.ps1")
}
if (Test-Path $bundlePath) {
  $env:SSL_CERT_FILE = $bundlePath
  $env:CARGO_HTTP_CAINFO = $bundlePath
  $env:CURL_CA_BUNDLE = $bundlePath
  $env:REQUESTS_CA_BUNDLE = $bundlePath
  $env:NODE_EXTRA_CA_CERTS = $bundlePath
  $env:CARGO_HTTP_CHECK_REVOKE = "false"
}

$port = if ($env:PORT) { $env:PORT } else { "8787" }
$token = $env:MCP_AUTH_TOKEN
$exe = Join-Path $ProjectRoot "target\release\otzaria-mcp-server.exe"
if (-not (Test-Path $exe)) {
  Write-Host "[Start] Binary not built yet. Running installer first..." -ForegroundColor Yellow
  & (Join-Path $PSScriptRoot "build-gnu.ps1")
}

$cfCmd = if (Test-Path (Join-Path $ProjectRoot "cloudflared.exe")) {
  Join-Path $ProjectRoot "cloudflared.exe"
} elseif (Get-Command cloudflared -ErrorAction SilentlyContinue) {
  "cloudflared"
} else {
  throw "cloudflared.exe not found in C:\otzaria-mcp"
}

Write-Host "[Server] Starting Rust MCP server on http://127.0.0.1:$port ..." -ForegroundColor Cyan
$serverProc = Start-Process -FilePath $exe -WorkingDirectory $ProjectRoot -NoNewWindow -PassThru

# Wait for /health
$ready = $false
for ($i = 0; $i -lt 30; $i++) {
  Start-Sleep -Milliseconds 500
  try {
    $r = Invoke-RestMethod -Uri "http://127.0.0.1:$port/health" -TimeoutSec 2
    if ($r.status -eq "ok") { $ready = $true; break }
  } catch {}
}
if (-not $ready) {
  Stop-Process -Id $serverProc.Id -Force -ErrorAction SilentlyContinue
  throw "MCP server did not become healthy on port $port."
}
Write-Host "[Server] Ready!" -ForegroundColor Green

$tunnelLog = Join-Path $ProjectRoot "tunnel.log"
if (Test-Path $tunnelLog) { Remove-Item $tunnelLog -Force }

$protocol = if ($env:TUNNEL_PROTOCOL) { $env:TUNNEL_PROTOCOL } else { "http2" }
$cfArgs = if ($env:CLOUDFLARE_TUNNEL_TOKEN) {
  @("tunnel", "--protocol", $protocol, "--no-autoupdate", "run", "--token", $env:CLOUDFLARE_TUNNEL_TOKEN)
} else {
  @("tunnel", "--protocol", $protocol, "--no-autoupdate", "--url", "http://127.0.0.1:$port", "--logfile", $tunnelLog)
}

Write-Host "[Tunnel] Launching Cloudflare Tunnel ($protocol)..." -ForegroundColor Cyan
$tunnelProc = Start-Process -FilePath $cfCmd -ArgumentList $cfArgs -WorkingDirectory $ProjectRoot -NoNewWindow -PassThru

$publicUrl = $env:PUBLIC_URL
if (-not $publicUrl) {
  for ($i = 0; $i -lt 40; $i++) {
    Start-Sleep -Milliseconds 750
    if (Test-Path $tunnelLog) {
      $logText = Get-Content $tunnelLog -Raw -ErrorAction SilentlyContinue
      if ($logText -match "https://[a-z0-9-]+\.trycloudflare\.com") {
        $publicUrl = $Matches[0]
        break
      }
    }
  }
}

Write-Host ""
Write-Host "==========================================================" -ForegroundColor Green
if ($publicUrl) {
  $mcpBearer = "$publicUrl/mcp"
  $mcpSecret = "$publicUrl/mcp/$token"
  $sseSecret = "$publicUrl/sse/$token"
  $openApi = "$publicUrl/openapi.json"
  Set-Content -Path (Join-Path $ProjectRoot "ACTIVE_URL.txt") -Value @"
PUBLIC_URL=$publicUrl
CLAUDE_MCP_URL=$mcpBearer
CLAUDE_SECRET_PATH_URL=$mcpSecret
SSE_SECRET_URL=$sseSecret
CHATGPT_OPENAPI_URL=$openApi
MCP_AUTH_TOKEN=$token
"@ -Encoding UTF8

  Write-Host "  ACTIVE TUNNEL URL: $publicUrl" -ForegroundColor White
  Write-Host "  Claude / ChatGPT MCP URL: $mcpBearer" -ForegroundColor Cyan
  Write-Host "  Secret Path URL (backup): $mcpSecret" -ForegroundColor Cyan
  Write-Host "  OpenAPI for GPT Actions : $openApi" -ForegroundColor Cyan
  Write-Host "  Bearer Token            : $token" -ForegroundColor Yellow
  Write-Host "  (Saved to ACTIVE_URL.txt)" -ForegroundColor DarkGray
} else {
  Write-Host "  Tunnel is running. Check tunnel.log for the active HTTPS URL." -ForegroundColor Yellow
}
Write-Host "==========================================================" -ForegroundColor Green
Write-Host "Keep this window open while using Claude or ChatGPT. Press Ctrl+C to stop." -ForegroundColor Gray

try {
  while (-not $serverProc.HasExited -and -not $tunnelProc.HasExited) {
    Start-Sleep -Seconds 2
  }
} finally {
  if ($tunnelProc -and -not $tunnelProc.HasExited) { Stop-Process -Id $tunnelProc.Id -Force -ErrorAction SilentlyContinue }
  if ($serverProc -and -not $serverProc.HasExited) { Stop-Process -Id $serverProc.Id -Force -ErrorAction SilentlyContinue }
  Write-Host "[Shutdown] Stopped MCP server and Cloudflare tunnel." -ForegroundColor Gray
}
