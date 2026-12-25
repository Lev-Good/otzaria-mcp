# Windows PowerShell 5.1
param([switch]$Run)
$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = New-Object System.Text.UTF8Encoding
$homeDir = Split-Path -Parent $MyInvocation.MyCommand.Path
Set-Location $homeDir
$configPath = Join-Path $homeDir 'settings.json'
$server = Join-Path $homeDir 'otzaria-mcp.exe'
$cf = Join-Path $homeDir 'cloudflared.exe'
$mutex = New-Object System.Threading.Mutex($false, 'Local\OtzariaMcpSupervisor')
if (-not $mutex.WaitOne(0)) { Write-Host 'אוצריא MCP כבר פועל. סגרו את החלון הקודם לפני הגדרה מחדש.'; if (!$Run) { Read-Host 'Enter לסגירה' }; exit 1 }
function Protect-Text([string]$s) {
  ConvertTo-SecureString $s -AsPlainText -Force | ConvertFrom-SecureString
}
function Unprotect-Text([string]$s) {
  $secure = ConvertTo-SecureString $s
  $ptr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secure)
  try { [Runtime.InteropServices.Marshal]::PtrToStringBSTR($ptr) }
  finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($ptr) }
}
function New-Secret {
  $bytes = New-Object byte[] 32
  $rng = [Security.Cryptography.RandomNumberGenerator]::Create()
  try { $rng.GetBytes($bytes) } finally { $rng.Dispose() }
  ([BitConverter]::ToString($bytes)).Replace('-','').ToLowerInvariant()
}
function Open-Link([string]$url) { Start-Process $url }
function Cf-Api([string]$method, [string]$path, [string]$body) {
  $headers = @{ Authorization = "Bearer $apiToken" }
  $params = @{ Uri = "https://api.cloudflare.com/client/v4/$path"; Method = $method; Headers = $headers; TimeoutSec = 60; UseBasicParsing = $true }
  if ($body) { $params.Body = $body; $params.ContentType = 'application/json' }
  $response = Invoke-RestMethod @params
  if (!$response.success) { throw 'Cloudflare API returned an error. Check account ID and token permissions.' }
  $response.result
}
function Publish-Worker([string]$target) {
  if ($target -notmatch '^https://[a-z0-9-]+\.trycloudflare\.com$') { throw 'Invalid tunnel address' }
  Add-Type -AssemblyName System.Net.Http
  $code = @'
const origin = __ORIGIN__;
export default {
  async fetch(request) {
    const url = new URL(request.url);
    if (url.pathname === "/health" && request.method === "GET")
      return new Response("ok", {headers: {"Cache-Control":"no-store"}});
    if (!/^\/mcp(?:\/[a-f0-9]{64})?$/.test(url.pathname) || !["GET","POST","DELETE"].includes(request.method))
      return new Response("Not found", {status:404});
    const headers = new Headers(request.headers);
    headers.delete("host");
    const upstream = new Request(origin + url.pathname + url.search, {
      method: request.method, headers,
      body: ["GET","HEAD"].includes(request.method) ? undefined : request.body,
      redirect: "manual"
    });
    try {
      const response = await fetch(upstream);
      if (response.status >= 300 && response.status < 400)
        return new Response("Upstream redirect rejected", {status:502});
      const h = new Headers(response.headers);
      h.set("Cache-Control","no-store");
      return new Response(response.body, {status:response.status, headers:h});
    } catch (_) { return new Response("Tunnel unavailable", {status:503}); }
  }
};
'@
  $code = $code.Replace('__ORIGIN__', ('"' + $target + '"'))
  $client = New-Object System.Net.Http.HttpClient
  $client.Timeout = [TimeSpan]::FromSeconds(90)
  $client.DefaultRequestHeaders.Authorization = New-Object System.Net.Http.Headers.AuthenticationHeaderValue('Bearer', $apiToken)
  $form = New-Object System.Net.Http.MultipartFormDataContent
  try {
    $meta = '{"main_module":"main.js","compatibility_date":"2025-03-26","observability":{"enabled":false}}'
    $m = New-Object System.Net.Http.StringContent($meta, [Text.Encoding]::UTF8, 'application/json')
    $form.Add($m, 'metadata')
    $js = New-Object System.Net.Http.StringContent($code, [Text.Encoding]::UTF8, 'application/javascript+module')
    $form.Add($js, 'main.js', 'main.js')
    $uri = "https://api.cloudflare.com/client/v4/accounts/$account/workers/scripts/$worker"
    $r = $client.PutAsync($uri, $form).GetAwaiter().GetResult()
    if (!$r.IsSuccessStatusCode) { throw "Worker upload failed: HTTP $([int]$r.StatusCode). Check token permissions." }
  } finally { $form.Dispose(); $client.Dispose() }
  $null = Cf-Api 'POST' "accounts/$account/workers/scripts/$worker/subdomain" '{"enabled":true,"previews_enabled":false}'
}
function Stop-Child($process) {
  if ($process -and !$process.HasExited) { Stop-Process -Id $process.Id -Force -ErrorAction SilentlyContinue }
}
try {
  if (!$Run -or !(Test-Path $configPath)) {
    Start-Process (Join-Path $homeDir 'מדריך.html')
    Write-Host 'הגדרת אוצריא MCP ב-Cloudflare' -ForegroundColor Cyan
    if (Test-Path $configPath) {
      Write-Host 'כבר קיימת הגדרה. להפעלה רגילה השתמשו בקובץ המותקן. הגדרה מחדש תשנה את כתובת החיבור.'
      $answer = Read-Host 'להמשיך בהגדרה מחדש? הקלידו YES'
      if ($answer -ne 'YES') { exit 0 }
    }
    Write-Host '1. פתחו חשבון חינמי ב-Cloudflare והיכנסו אליו.'
    Write-Host 'https://dash.cloudflare.com/sign-up'
    Write-Host '2. בלוח הבקרה בחרו Workers & Pages. הגדירו workers.dev subdomain אם תתבקשו.'
    Write-Host '3. בדף החשבון העתיקו Account ID (32 תווי hex).'
    Write-Host '4. ב-My Profile > API Tokens בחרו Create Token > Custom token.'
    Write-Host 'בחרו הרשאת Account > Workers Scripts > Edit לחשבון שלכם בלבד.'
    Write-Host 'אם שם ההרשאה השתנה, חפשו Workers Admin/Editor עם הרשאת יצירה ופריסה.'
    Write-Host 'https://dash.cloudflare.com/profile/api-tokens'
    Write-Host 'הטוקן מאפשר פריסת Workers בחשבון. אל תשלחו אותו בצאט.'
    Open-Link 'https://dash.cloudflare.com/'
    $account = (Read-Host 'הדביקו Account ID').Trim().ToLowerInvariant()
    if ($account -notmatch '^[a-f0-9]{32}$') { throw 'Account ID must contain 32 hexadecimal characters.' }
    $secureToken = Read-Host 'הדביקו API Token (הקלט מוסתר)' -AsSecureString
    $ptr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secureToken)
    try { $apiToken = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($ptr) }
    finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($ptr) }
    $sub = Cf-Api 'GET' "accounts/$account/workers/subdomain" ''
    if (!$sub.subdomain) { throw 'Set up your workers.dev subdomain in the Cloudflare dashboard first.' }
    $worker = 'otzaria-' + (New-Secret).Substring(0,16)
    $mcpToken = New-Secret
    $cfg = @{ account=$account; subdomain=$sub.subdomain; worker=$worker; api=(Protect-Text $apiToken); mcp=(Protect-Text $mcpToken) }
    $cfg | ConvertTo-Json | Set-Content $configPath -Encoding UTF8
    $startup = Read-Host 'להפעיל אוטומטית בכניסה ל-Windows? הקלידו YES לאישור'
    if ($startup -eq 'YES') {
      $shortcut = (New-Object -ComObject WScript.Shell).CreateShortcut((Join-Path ([Environment]::GetFolderPath('Startup')) 'Otzaria MCP.lnk'))
      $shortcut.TargetPath = Join-Path $homeDir 'OtzariaSetup.exe'
      $shortcut.Arguments = '--run'
      $shortcut.WindowStyle = 7
      $shortcut.Save()
    }
  } else {
    $cfg = Get-Content $configPath -Raw | ConvertFrom-Json
    $account = $cfg.account
    $worker = $cfg.worker
    $apiToken = Unprotect-Text $cfg.api
    $mcpToken = Unprotect-Text $cfg.mcp
  }
  $public = "https://$worker.$($cfg.subdomain).workers.dev"
  $env:MCP_AUTH_TOKEN = $mcpToken
  $env:PORT = '8787'
  $serverProc = $null
  $tunnelProc = $null
  $protocol = 'http2'
  while ($true) {
    try {
      if (!$serverProc -or $serverProc.HasExited) {
        $serverProc = Start-Process $server -WorkingDirectory $homeDir -PassThru -WindowStyle Hidden
        $ready = $false
        for ($i=0; $i -lt 40; $i++) {
          Start-Sleep -Milliseconds 500
          if ($serverProc.HasExited) { throw 'Local server exited. Check Otzaria installation and port 8787.' }
          try { $health = Invoke-RestMethod 'http://127.0.0.1:8787/health' -TimeoutSec 2; if ($health.status -eq 'ok') { $ready=$true; break } } catch {}
        }
        if (!$ready) { Stop-Child $serverProc; throw 'Local server did not start.' }
      }
      if (!$tunnelProc -or $tunnelProc.HasExited) {
        $log = Join-Path $homeDir ('tunnel-' + [Guid]::NewGuid().ToString('N') + '.log')
        $empty = Join-Path $homeDir 'empty.yml'
        if (!(Test-Path $empty)) { '{}' | Set-Content $empty -Encoding ASCII }
        $arguments = 'tunnel --config "' + $empty + '" --protocol ' + $protocol + ' --no-autoupdate --edge-ip-version 4 --url http://127.0.0.1:8787'
        $tunnelProc = Start-Process $cf -ArgumentList $arguments -WorkingDirectory $homeDir -RedirectStandardError $log -RedirectStandardOutput ($log + '.out') -PassThru -WindowStyle Hidden
        $target = ''
        for ($i=0; $i -lt 80; $i++) {
          Start-Sleep -Milliseconds 750
          if (Test-Path $log) {
            $content = Get-Content $log -Raw -ErrorAction SilentlyContinue
            if ($content -match 'https://[a-z0-9-]+\.trycloudflare\.com') { $target=$Matches[0]; break }
          }
          if ($tunnelProc.HasExited) { break }
        }
        if (!$target) { Stop-Child $tunnelProc; $protocol = if ($protocol -eq 'http2') { 'auto' } else { 'http2' }; throw 'Cloudflare tunnel did not start. Check network and tunnel log.' }
        $script:lastTarget = $target
      } else { $target = $script:lastTarget }
      if ($target -ne $script:lastPublished) {
        Publish-Worker $target
        $script:lastPublished = $target
        $script:lastTarget = $target
        Write-Host ''
        Write-Host 'כתובת MCP קבועה' -ForegroundColor Green
        Write-Host "$public/mcp/$mcpToken"
        Write-Host 'כתובת זו כוללת סוד. הדביקו אותה רק בהגדרות החיבור.'
        Write-Host 'מפתח API ל-Claude ול-GPT (שמרו בסוד)' -ForegroundColor Yellow
        Write-Host $mcpToken
        Write-Host 'Claude: Settings > Connectors > Add custom connector. הדביקו כתובת סודית ובחרו ללא אימות נוסף.'
        Write-Host 'ChatGPT: Plugins > + > Add custom MCP server. הדביקו את הכתובת הסודית ובחרו No auth אם זמין.'
        Write-Host 'מדריך מקומי לכרום נמצא בתיקיית guide. להוראות מלאות ראו README בעברית בחבילת המקור.'
      }
      Start-Sleep -Seconds 5
    } catch {
      Write-Host ("תקלה: " + $_.Exception.Message) -ForegroundColor Yellow
      if (!$script:lastPublished) { Write-Host 'ודאו שהחשבון וההרשאות תקינים. לסיום לחצו Ctrl+C.' }
      Start-Sleep -Seconds 20
      if ($tunnelProc -and !$tunnelProc.HasExited -and !$script:lastTarget) { Stop-Child $tunnelProc }
    }
  }
} catch {
  Write-Host $_.Exception.Message -ForegroundColor Red
  if (!$Run) { Read-Host 'Enter לסגירה' }
  exit 1
} finally {
  Stop-Child $tunnelProc
  Stop-Child $serverProc
  $mutex.ReleaseMutex()
  $mutex.Dispose()
}
