# Local pilot only. Requires PowerShell 7 and the DPAPI files in dist.
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$dist = Join-Path $root 'dist'
$work = Join-Path $dist 'smoke-test'
function Read-ProtectedText([string]$file) {
  $bytes = [Security.Cryptography.ProtectedData]::Unprotect([IO.File]::ReadAllBytes($file), $null, [Security.Cryptography.DataProtectionScope]::CurrentUser)
  try { [Text.Encoding]::UTF8.GetString($bytes) }
  finally { [Array]::Clear($bytes, 0, $bytes.Length) }
}
$env:MCP_AUTH_TOKEN = Read-ProtectedText (Join-Path $dist 'pilot-mcp.dpapi')
$env:TUNNEL_TOKEN = Read-ProtectedText (Join-Path $dist 'pilot-token.dpapi')
$env:PORT = '8787'
$serverProc = $null
$tunnelProc = $null
try {
  if (Get-NetTCPConnection -LocalPort 8787 -State Listen -ErrorAction SilentlyContinue) {
    throw 'Port 8787 is already in use. Close the previous MCP instance first.'
  }
  while ($true) {
    if (!$serverProc -or $serverProc.HasExited) {
      $serverProc = Start-Process (Join-Path $root 'kit/otzaria-mcp.exe') -WorkingDirectory $work -WindowStyle Hidden -PassThru
      Start-Sleep -Seconds 3
      if ($serverProc.HasExited) { throw 'Local MCP server failed to start.' }
    }
    if (!$tunnelProc -or $tunnelProc.HasExited) {
      $tunnelProc = Start-Process (Join-Path $root 'cloudflared.exe') -ArgumentList @('tunnel','--protocol','http2','--no-autoupdate','run') -WorkingDirectory $work -WindowStyle Hidden -PassThru -RedirectStandardOutput (Join-Path $dist 'pilot-run.out') -RedirectStandardError (Join-Path $dist 'pilot-run.err')
    }
    if ($i -eq 0 -or $null -eq $i) {
      Write-Host 'כתובת החיבור הסודית להדבקה בקלוד או ב-GPT'
      Write-Host ("https://otzaria-mcp.otzaria-mcp-f43054.workers.dev/mcp/" + $env:MCP_AUTH_TOKEN)
      Write-Host 'השאירו חלון זה פתוח. Ctrl+C לסיום.'
      $i = 1
    }
    Start-Sleep -Seconds 5
  }
} finally {
  foreach ($p in @($tunnelProc, $serverProc)) {
    if ($p -and !$p.HasExited) { Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue }
  }
  Remove-Item Env:TUNNEL_TOKEN,Env:MCP_AUTH_TOKEN -ErrorAction SilentlyContinue
}
