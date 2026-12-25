param([switch]$First)
$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = New-Object Text.UTF8Encoding
$homeDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$bytes = [Security.Cryptography.ProtectedData]::Unprotect([IO.File]::ReadAllBytes((Join-Path $homeDir 'credentials.dpapi')), $null, [Security.Cryptography.DataProtectionScope]::CurrentUser)
try { $bundle = [Text.Encoding]::UTF8.GetString($bytes) | ConvertFrom-Json }
finally { [Array]::Clear($bytes,0,$bytes.Length) }
if ($bundle.mcp -notmatch '^[a-f0-9]{64}$' -or !$bundle.tunnel) { throw 'Invalid personal bundle.' }
$bundle | Add-Member -NotePropertyName url -NotePropertyValue 'https://otzaria-shared.otzaria-mcp-f43054.workers.dev'
$env:MCP_AUTH_TOKEN = $bundle.mcp
$env:TUNNEL_TOKEN = $bundle.tunnel
$env:PORT = '8787'
$server = Join-Path $homeDir 'otzaria-mcp.exe'
$cf = Join-Path $homeDir 'cloudflared.exe'
$sp = $null
$tp = $null
try {
  if (Get-NetTCPConnection -LocalPort 8787 -State Listen -ErrorAction SilentlyContinue) {
    throw 'פורט 8787 כבר בשימוש. סגרו את ההפעלה הקודמת של אוצריא MCP.'
  }
  if ($First) {
    Start-Process (Join-Path $homeDir 'help.html')
    Write-Host 'אוצריא MCP הותקן במחשב.' -ForegroundColor Green
    $answer = Read-Host 'להפעיל אוטומטית בכניסה ל-Windows? הקלידו YES לאישור'
    if ($answer -eq 'YES') {
      $shortcut = (New-Object -ComObject WScript.Shell).CreateShortcut((Join-Path ([Environment]::GetFolderPath('Startup')) 'Otzaria MCP.lnk'))
      $shortcut.TargetPath = Join-Path $homeDir 'OtzariaSetup.exe'
      $shortcut.WindowStyle = 7
      $shortcut.Save()
    }
    Set-Content (Join-Path $homeDir 'installed.flag') '1'
  }
  $shown = $false
  while ($true) {
    if (!$sp -or $sp.HasExited) {
      $sp = Start-Process $server -WorkingDirectory $homeDir -WindowStyle Hidden -PassThru
      $ready = $false
      for ($i=0; $i -lt 30; $i++) {
        Start-Sleep -Milliseconds 500
        if ($sp.HasExited) { break }
        try {
          $health = Invoke-RestMethod 'http://127.0.0.1:8787/health' -TimeoutSec 2
          if ($health.status -eq 'ok') { $ready = $true; break }
        } catch {}
      }
      if (!$ready) {
        if (!$sp.HasExited) { Stop-Process -Id $sp.Id -Force -ErrorAction SilentlyContinue }
        Write-Host 'השרת המקומי לא הופעל. ודאו שאוצריא מותקן. מנסה שוב בעוד 20 שניות.' -ForegroundColor Yellow
        Start-Sleep -Seconds 20
        continue
      }
    }
    if (!$tp -or $tp.HasExited) {
      $log = Join-Path $homeDir ('tunnel-' + [Guid]::NewGuid().ToString('N') + '.log')
      $tp = Start-Process $cf -ArgumentList @('tunnel','--protocol','http2','--no-autoupdate','run') -WorkingDirectory $homeDir -WindowStyle Hidden -PassThru -RedirectStandardError $log -RedirectStandardOutput ($log + '.out')
    }
    if (!$shown) {
      Write-Host ''
      Write-Host 'כתובת החיבור האישית הסודית' -ForegroundColor Cyan
      Write-Host ($bundle.url + '/mcp/' + $bundle.mcp) -ForegroundColor Green
      Write-Host 'הדביקו אותה בהגדרות Claude או ChatGPT לפי המדריך שנפתח.'
      Write-Host 'החיבור למנהרה עשוי להימשך מספר שניות. השאירו את החלון פתוח.'
      $shown = $true
    }
    Start-Sleep -Seconds 5
  }
} catch {
  Write-Host $_.Exception.Message -ForegroundColor Red
  Read-Host 'Enter לסגירה'
} finally {
  foreach ($p in @($tp,$sp)) {
    if ($p -and !$p.HasExited) { Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue }
  }
  Remove-Item Env:TUNNEL_TOKEN,Env:MCP_AUTH_TOKEN -ErrorAction SilentlyContinue
}
