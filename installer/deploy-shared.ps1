# Owner only. Revokes access to the shared endpoint and optionally deploys code changes.
[CmdletBinding(SupportsShouldProcess)]
param([ValidatePattern('^\d{3}$')][string]$RevokeId)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$dist = Join-Path $root 'dist'
$routeFile = Join-Path $dist 'shared-routes.json'
$routes = Get-Content $routeFile -Raw | ConvertFrom-Json -AsHashtable
if ($RevokeId) {
  $binding = 'F' + $RevokeId
  $keys = @($routes.Keys | Where-Object { $routes[$_].binding -eq $binding })
  if ($keys.Count -ne 1) { throw 'Active user not found.' }
  $routes.Remove($keys[0])
}
if (!$routes.Count) { throw 'No active routes remain.' }
$records = @(Get-ChildItem (Join-Path $dist 'batch-part-*.json') | Sort-Object Name | ForEach-Object { Get-Content $_.FullName -Raw | ConvertFrom-Json })
$bindings = @($records | Where-Object { $routes.Values.binding -contains ('F' + $_.id) } | ForEach-Object { @{type='vpc_service';name=('F' + $_.id);service_id=$_.service} })
$activeNames=@($routes.Values.binding | Sort-Object -Unique)
if($bindings.Count -ne $activeNames.Count -or
   @($bindings.name | Sort-Object -Unique).Count -ne $activeNames.Count -or
   @($bindings | Where-Object { !$_.service_id }).Count -gt 0) {
  throw 'Incomplete or duplicate VPC bindings. Deployment cancelled.'
}
$template = [IO.File]::ReadAllText((Join-Path $PSScriptRoot 'shared-worker.js'))
$routeJson = $routes | ConvertTo-Json -Depth 8 -Compress
$guidance = [IO.File]::ReadAllText((Join-Path $PSScriptRoot 'chat-guidance.json'))
$adapter = [IO.File]::ReadAllText((Join-Path $PSScriptRoot 'skills-adapter.js'))
$skillText = [IO.File]::ReadAllText((Join-Path $root 'skills/otzaria-research/SKILL.md'))
$skillJson = ConvertTo-Json -InputObject $skillText -Compress
$source = $template.Replace('__ROUTES__',$routeJson).Replace('__CHAT_GUIDANCE__',$guidance).Replace('__SKILLS_ADAPTER__',$adapter).Replace('__SKILL_TEXT__',$skillJson)
$metadata = @{main_module='main.js';compatibility_date='2025-03-26';observability=@{enabled=$false};bindings=$bindings} | ConvertTo-Json -Depth 12 -Compress
if(!$PSCmdlet.ShouldProcess('otzaria-shared Worker in the central Cloudflare account',"Deploy code with $($bindings.Count) bindings")) { return }
$tokenFile = Join-Path $dist 'admin-api.dpapi'
if (Test-Path $tokenFile) {
  $bytes = [Security.Cryptography.ProtectedData]::Unprotect([IO.File]::ReadAllBytes($tokenFile),$null,[Security.Cryptography.DataProtectionScope]::CurrentUser)
  try { $api = [Text.Encoding]::UTF8.GetString($bytes) } finally { [Array]::Clear($bytes,0,$bytes.Length) }
} else {
  $secure = Read-Host 'Cloudflare API token with Workers Scripts Write for the central account' -AsSecureString
  $ptr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secure)
  try { $api = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($ptr) } finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($ptr) }
}
if (!$api) { throw 'Missing API token.' }
Add-Type -AssemblyName System.Net.Http
$client = [Net.Http.HttpClient]::new()
$client.DefaultRequestHeaders.Authorization = [Net.Http.Headers.AuthenticationHeaderValue]::new('Bearer',$api)
$form = [Net.Http.MultipartFormDataContent]::new()
try {
  $form.Add([Net.Http.StringContent]::new($metadata,[Text.Encoding]::UTF8,'application/json'),'metadata')
  $form.Add([Net.Http.StringContent]::new($source,[Text.Encoding]::UTF8,'application/javascript+module'),'main.js','main.js')
  $res = $client.PutAsync('https://api.cloudflare.com/client/v4/accounts/35f35dbba7f8f5fcb90e2a18ba8d14d7/workers/scripts/otzaria-shared',$form).GetAwaiter().GetResult()
  if (!$res.IsSuccessStatusCode) { throw "Deployment failed: HTTP $([int]$res.StatusCode). Local routes unchanged." }
  $result=$res.Content.ReadAsStringAsync().GetAwaiter().GetResult() | ConvertFrom-Json
  if($result.success -ne $true) { throw 'Cloudflare did not confirm deployment. Check the Worker before retrying. Local routes unchanged.' }
  [IO.File]::WriteAllText($routeFile,$routeJson)
  Write-Host 'Shared Worker deployed. Any revoked tunnel resources remain in Cloudflare.'
} finally { $form.Dispose(); $client.Dispose(); $api=$null }
