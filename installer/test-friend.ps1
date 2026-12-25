param([Parameter(Mandatory)][string]$BundleFile, [switch]$CheckGuidance, [switch]$CheckSkills)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$bytes = [Security.Cryptography.ProtectedData]::Unprotect([IO.File]::ReadAllBytes((Resolve-Path $BundleFile)),$null,[Security.Cryptography.DataProtectionScope]::CurrentUser)
try { $bundle = [Text.Encoding]::UTF8.GetString($bytes) | ConvertFrom-Json }
finally { [Array]::Clear($bytes,0,$bytes.Length) }
$env:MCP_AUTH_TOKEN = $bundle.mcp
$env:TUNNEL_TOKEN = $bundle.tunnel
$env:PORT = '8787'
$work = Join-Path $root 'dist/smoke-test'
$sp = $null
$tp = $null
try {
  if (Get-NetTCPConnection -LocalPort 8787 -State Listen -ErrorAction SilentlyContinue) { throw 'Port 8787 is in use.' }
  $sp = Start-Process (Join-Path $root 'kit/otzaria-mcp.exe') -WorkingDirectory $work -WindowStyle Hidden -PassThru
  Start-Sleep -Seconds 3
  if ($sp.HasExited) { throw 'Local server failed.' }
  $log = Join-Path $root 'dist/friend-test-tunnel.err'
  $tp = Start-Process (Join-Path $root 'cloudflared.exe') -ArgumentList @('tunnel','--protocol','http2','--no-autoupdate','run') -WorkingDirectory $work -WindowStyle Hidden -PassThru -RedirectStandardError $log
  $headers = @{ Authorization = 'Bearer ' + $bundle.mcp; Accept='application/json, text/event-stream' }
  $ok = $false
  for ($i=0; $i -lt 20; $i++) {
    Start-Sleep -Seconds 2
    if ($tp.HasExited) { break }
    try {
      $r = Invoke-RestMethod ($bundle.url + '/mcp') -Method Post -Headers $headers -ContentType application/json -Body '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-03-26","capabilities":{},"clientInfo":{"name":"test","version":"1"}}}' -TimeoutSec 10
      if ($r.result) { $ok=$true; break }
    } catch {}
  }
  if (!$ok) { throw 'Public initialize failed. Check tunnel log.' }
  $list = Invoke-RestMethod ($bundle.url + '/mcp') -Method Post -Headers $headers -ContentType application/json -Body '{"jsonrpc":"2.0","id":2,"method":"tools/list"}'
  if ($CheckGuidance) {
    $guidance = Get-Content (Join-Path $PSScriptRoot 'chat-guidance.json') -Raw | ConvertFrom-Json
    if ($r.result.instructions -ne $guidance.instructions) { throw 'Initialize guidance missing or different.' }
    foreach ($tool in $list.result.tools) {
      if ($tool.description -ne $guidance.descriptions.($tool.name)) { throw 'Tool guidance missing or different.' }
    }
    Write-Host 'Live MCP instructions and all tool descriptions verified.'
  }
  if ($CheckSkills) {
    function ModernCall([string]$method, [hashtable]$parameters, [string]$name) {
      $parameters['_meta'] = @{
        'io.modelcontextprotocol/protocolVersion'='2026-07-28'
        'io.modelcontextprotocol/clientInfo'=@{name='otzaria-test';version='1'}
        'io.modelcontextprotocol/clientCapabilities'=@{}
      }
      $modernHeaders = @{ Authorization='Bearer ' + $bundle.mcp; Accept='application/json, text/event-stream'
        'MCP-Protocol-Version'='2026-07-28'; 'Mcp-Method'=$method }
      if ($name) { $modernHeaders['Mcp-Name']=$name }
      $body = @{jsonrpc='2.0';id=9;method=$method;params=$parameters} | ConvertTo-Json -Depth 12 -Compress
      Invoke-RestMethod ($bundle.url + '/mcp') -Method Post -Headers $modernHeaders -ContentType application/json -Body $body
    }
    $discover = ModernCall 'server/discover' @{} ''
    if ($null -eq $discover.result.capabilities.extensions.'io.modelcontextprotocol/skills') { throw 'Skills capability missing.' }
    $skills = ModernCall 'skills/list' @{} ''
    $entry = $skills.result.skills[0]
    if ($entry.uri -ne 'skill://otzaria-research/SKILL.md') { throw 'Unexpected skill URI.' }
    $get = ModernCall 'skills/get' @{uri=$entry.uri} ''
    if ($get.result.skill.resources[0].digest -ne $entry.resources[0].digest) { throw 'Skill manifest mismatch.' }
    $read = ModernCall 'resources/read' @{uri=$entry.uri} $entry.uri
    $expectedText = [IO.File]::ReadAllText((Join-Path (Split-Path -Parent $PSScriptRoot) 'skills/otzaria-research/SKILL.md'))
    if ($read.result.contents[0].text.Replace("`r`n","`n") -ne $expectedText.Replace("`r`n","`n")) { throw 'Published skill differs from local source.' }
    $raw = [Text.Encoding]::UTF8.GetBytes($read.result.contents[0].text)
    $digest = 'sha256:' + [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($raw)).ToLowerInvariant()
    if ($digest -ne $entry.resources[0].digest -or $raw.Length -ne $entry.resources[0].size) { throw 'Skill integrity mismatch.' }
    $modernTools = ModernCall 'tools/list' @{} ''
    if ($modernTools.result.tools.Count -ne 5 -or $modernTools.result.resultType -ne 'complete') { throw 'Modern tools listing failed.' }
    Write-Host 'Live Skills discovery, list, get, read, digest and modern tools/list verified.'
  }
  Write-Host "Personal route initialize succeeded; tools: $($list.result.tools.Count)"
  try {
    $pathResult = Invoke-RestMethod ($bundle.url + '/mcp/' + $bundle.mcp) -Method Post -ContentType application/json -Body '{"jsonrpc":"2.0","id":4,"method":"ping"}'
    if (!$pathResult.result) { throw 'Empty result' }
    Write-Host 'Personal URL authentication succeeded.'
  } catch { throw 'Personal URL authentication failed.' }
  try {
    $null = Invoke-WebRequest ($bundle.url + '/mcp') -Method Post -ContentType application/json -Body '{"jsonrpc":"2.0","id":3,"method":"ping"}'
    throw 'Unauthenticated request unexpectedly succeeded.'
  } catch {
    if ([int]$_.Exception.Response.StatusCode -ne 401) { throw }
    Write-Host 'Unauthenticated request rejected with 401.'
  }
} finally {
  foreach ($p in @($tp,$sp)) { if ($p -and !$p.HasExited) { Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue } }
  Remove-Item Env:MCP_AUTH_TOKEN,Env:TUNNEL_TOKEN -ErrorAction SilentlyContinue
}
