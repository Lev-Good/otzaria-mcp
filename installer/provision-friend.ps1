# Administrative tool. Run with PowerShell 7 on the owner's Windows account.
param(
  [Parameter(Mandatory)][ValidatePattern('^[a-z0-9][a-z0-9-]{0,23}$')][string]$Name,
  [switch]$Revoke
)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$dist = Join-Path $root 'dist'
$account = '35f35dbba7f8f5fcb90e2a18ba8d14d7'
$worker = 'otzaria-mcp'
$url = 'https://otzaria-mcp.otzaria-mcp-f43054.workers.dev'
$tokenFile = Join-Path $dist 'admin-api.dpapi'
$stateFile = Join-Path $dist 'admin-state.json'
$null = New-Item -ItemType Directory -Force -Path $dist
function Protect-Bytes([byte[]]$bytes) {
  [Security.Cryptography.ProtectedData]::Protect($bytes,$null,[Security.Cryptography.DataProtectionScope]::CurrentUser)
}
function Read-SecretFile([string]$path) {
  $b = [Security.Cryptography.ProtectedData]::Unprotect([IO.File]::ReadAllBytes($path),$null,[Security.Cryptography.DataProtectionScope]::CurrentUser)
  try { [Text.Encoding]::UTF8.GetString($b) } finally { [Array]::Clear($b,0,$b.Length) }
}
function Save-SecretFile([string]$path,[string]$value) {
  $b = [Text.Encoding]::UTF8.GetBytes($value)
  try { [IO.File]::WriteAllBytes($path,(Protect-Bytes $b)) } finally { [Array]::Clear($b,0,$b.Length) }
}
function New-McpSecret {
  [Convert]::ToHexString([Security.Cryptography.RandomNumberGenerator]::GetBytes(32)).ToLowerInvariant()
}
function Hash-Secret([string]$s) {
  $sha = [Security.Cryptography.SHA256]::Create()
  try { [Convert]::ToHexString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($s))).ToLowerInvariant() }
  finally { $sha.Dispose() }
}
if (!(Test-Path $tokenFile)) {
  Write-Host 'נדרש API Token מנהל לחשבון המרכזי עם הרשאות Workers Admin, Cloudflare Tunnel Write ו-Connectivity Directory Admin.'
  Write-Host 'צרו אותו ב-https://dash.cloudflare.com/profile/api-tokens והגבילו לחשבון המרכזי בלבד.'
  $secure = Read-Host 'הדביקו כאן את הטוקן (מוסתר)' -AsSecureString
  $ptr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secure)
  try { $api = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($ptr) }
  finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($ptr) }
  if (!$api) { throw 'Missing API token.' }
  Save-SecretFile $tokenFile $api
} else { $api = Read-SecretFile $tokenFile }
function Api([string]$method,[string]$path,$body) {
  $p = @{ Uri="https://api.cloudflare.com/client/v4/accounts/$account/$path"; Method=$method; Headers=@{Authorization="Bearer $api"}; TimeoutSec=90 }
  if ($null -ne $body) { $p.Body=($body | ConvertTo-Json -Depth 15 -Compress); $p.ContentType='application/json' }
  $r = Invoke-RestMethod @p
  if (!$r.success) { throw "Cloudflare $method $path failed." }
  $r.result
}
function Save-State {
  $state | ConvertTo-Json -Depth 15 | Set-Content $stateFile -Encoding utf8
}
if (Test-Path $stateFile) {
  $state = Get-Content $stateFile -Raw | ConvertFrom-Json -AsHashtable
} else {
  $state = @{
    pilot = @{ service='01a29cea-aebf-70e3-a01a-5aacc74c6056'; tunnel='a22c4eaa-ad53-49d8-b494-422721d51239'; hash='0598ad1b6cf35eccc5f0a74624d3e32f8be921f64eb0b3b8a5c406d5e3b892b1'; binding='PILOT'; active=$true }
    '001' = @{ service='01a29cf4-31d2-7960-bff1-97380b9d392a'; tunnel='49c1a751-013d-4814-937a-d7338da6ddd2'; hash='5dbc6eb3e0e1eb8272a362245b7374a94a5560f95a7d74d07a4404edb12e0665'; binding='FRIEND001'; active=$true }
  }
  Save-State
}
if ($Revoke) {
  if (!$state.Contains($Name)) { throw 'Unknown user.' }
  $state[$Name].active = $false
  Save-State
} elseif (!$state.Contains($Name)) {
  if ($Name -eq 'pilot') { throw 'Reserved name.' }
  $binding = 'F' + ([Convert]::ToHexString([Security.Cryptography.SHA256]::HashData([Text.Encoding]::UTF8.GetBytes($Name)))).Substring(0,12)
  $state[$Name] = @{ binding=$binding; active=$false }
  Save-State
}
if (!$Revoke) {
  $entry = $state[$Name]
  if (!$entry.tunnel) {
    $t = Api 'POST' 'cfd_tunnel' @{name="otzaria-mcp-$Name";config_src='cloudflare'}
    $entry.tunnel = $t.id
    Save-State
  }
  if (!$entry.service) {
    $s = Api 'POST' 'connectivity/directory/services' @{name="otzaria-mcp-$Name";type='http';host=@{hostname='localhost';resolver_network=@{tunnel_id=$entry.tunnel}};http_port=8787}
    $entry.service = $s.service_id
    Save-State
  }
  $bundlePath = Join-Path $dist ("friend-" + $Name + '.dpapi')
  if (!(Test-Path $bundlePath)) {
    if ($entry.hash) { throw 'Existing bundle is missing. Restore it from your secure backup.' }
    $tunnelToken = Api 'GET' ("cfd_tunnel/" + $entry.tunnel + '/token') $null
    $mcpToken = New-McpSecret
    $bundle = @{mcp=$mcpToken;tunnel=$tunnelToken;url=$url} | ConvertTo-Json -Compress
    Save-SecretFile $bundlePath $bundle
    $entry.hash = Hash-Secret $mcpToken
    Save-State
  } elseif (!$entry.hash) {
    $entry.hash = Hash-Secret ((Read-SecretFile $bundlePath | ConvertFrom-Json).mcp)
  }
  $entry.active = $true
  Save-State
}
$routes = @{}
$bindings = @()
foreach ($key in $state.Keys) {
  $entry = $state[$key]
  if ($entry.active -and $entry.hash -and $entry.service) {
    $routes[$entry.hash] = $entry.binding
    $bindings += @{type='vpc_service';name=$entry.binding;service_id=$entry.service}
  }
}
$bindings += @{type='plain_text';name='ROUTES';text=($routes | ConvertTo-Json -Compress)}
$metadata = @{main_module='main.js';compatibility_date='2025-03-26';observability=@{enabled=$false};bindings=$bindings} | ConvertTo-Json -Depth 15 -Compress
Add-Type -AssemblyName System.Net.Http
$client = [Net.Http.HttpClient]::new()
$client.Timeout = [TimeSpan]::FromSeconds(90)
$client.DefaultRequestHeaders.Authorization = [Net.Http.Headers.AuthenticationHeaderValue]::new('Bearer',$api)
$form = [Net.Http.MultipartFormDataContent]::new()
try {
  $form.Add([Net.Http.StringContent]::new($metadata,[Text.Encoding]::UTF8,'application/json'),'metadata')
  $source = [IO.File]::ReadAllText((Join-Path $PSScriptRoot 'worker.js'),[Text.Encoding]::UTF8)
  $form.Add([Net.Http.StringContent]::new($source,[Text.Encoding]::UTF8,'application/javascript+module'),'main.js','main.js')
  $res = $client.PutAsync("https://api.cloudflare.com/client/v4/accounts/$account/workers/scripts/$worker",$form).GetAwaiter().GetResult()
  if (!$res.IsSuccessStatusCode) { throw "Worker deployment failed: HTTP $([int]$res.StatusCode). State was saved; retry." }
} finally { $form.Dispose(); $client.Dispose() }
if ($Revoke) {
  Write-Host 'הניתוב למשתמש בוטל. משאבי המנהרה נשארו בחשבון לצורך בדיקה והסרה מסודרת.'
} else {
  $output = Join-Path $dist ("Otzaria-Friend-" + $Name + '.exe')
  & (Join-Path $PSScriptRoot 'build-friend.ps1') -BundleFile $bundlePath -OutputFile $output
  if ($LASTEXITCODE -ne 0) { throw 'Installer build failed.' }
}
