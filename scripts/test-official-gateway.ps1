param([string]$ReleaseDir=(Join-Path (Split-Path -Parent $PSScriptRoot) 'dist/official-release'))
$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
$official=Join-Path $root 'dist/official-bin/otzaria-mcp-windows-x86_64.exe'
$listener=[Net.Sockets.TcpListener]::new([Net.IPAddress]::Loopback,0)
$listener.Start(); $port=([Net.IPEndPoint]$listener.LocalEndpoint).Port; $listener.Stop()
$token=[Convert]::ToHexString([Security.Cryptography.RandomNumberGenerator]::GetBytes(32)).ToLowerInvariant()
$si=[Diagnostics.ProcessStartInfo]::new((Join-Path $ReleaseDir 'gateway.exe'))
$si.UseShellExecute=$false; $si.CreateNoWindow=$true
$si.Environment['PORT']=[string]$port
$si.Environment['MCP_AUTH_TOKEN']=$token
$si.Environment['OTZARIA_OFFICIAL_EXE']=$official
$p=[Diagnostics.Process]::new(); $p.StartInfo=$si
$base="http://127.0.0.1:$port"
$headers=@{Authorization="Bearer $token"}
function Rpc([string]$method,$parameters) {
  $body=@{jsonrpc='2.0';id=1;method=$method;params=$parameters} | ConvertTo-Json -Depth 20 -Compress
  Invoke-RestMethod "$base/mcp" -Method Post -Headers $headers -ContentType 'application/json; charset=utf-8' -Body ([Text.Encoding]::UTF8.GetBytes($body)) -TimeoutSec 200
}
try {
  $null=$p.Start()
  $ready=$false
  for($i=0;$i -lt 180;$i++) {
    if($p.HasExited) { throw "Gateway exited $($p.ExitCode)" }
    try { $health=Invoke-RestMethod "$base/health" -TimeoutSec 2; if($health.status -eq 'ok') { $ready=$true; break } } catch {}
    Start-Sleep -Seconds 1
  }
  if(!$ready) { throw 'Official backend not ready.' }
  try { $null=Invoke-WebRequest "$base/mcp" -Method Post -ContentType application/json -Body '{}'; throw 'Unauthorized request accepted.' }
  catch { if([int]$_.Exception.Response.StatusCode -ne 401) { throw } }
  $init=Rpc 'initialize' @{protocolVersion='2025-03-26';capabilities=@{};clientInfo=@{name='test';version='1'}}
  $list=Rpc 'tools/list' @{}
  if($list.result.tools.Count -ne 18) { throw 'Unexpected tool count.' }
  $search=Rpc 'tools/call' @{name='full_text_search';arguments=@{query='שבת';limit=3;mode='advanced'}}
  if($search.error -or $search.result.isError) { throw 'Search failed.' }
  $data=$search.result.content[0].text | ConvertFrom-Json
  $ref=Rpc 'tools/call' @{name='resolve_ref';arguments=@{reference='בראשית א א';limit=3;heref_fallback=$false}}
  if($ref.error -or $ref.result.isError) { throw 'Reference lookup failed.' }
  $candidate=($ref.result.content[0].text | ConvertFrom-Json).candidates[0]
  $read=Rpc 'tools/call' @{name='get_text';arguments=@{book_id=$candidate.book_id;line_index=$candidate.line_index;limit=3}}
  if($read.error -or $read.result.isError) { throw 'Text read failed.' }
  $bookId=$candidate.book_id
  $line=$candidate.line_index
  $cases=@(
    @{name='library_info';arguments=@{}},
    @{name='browse_categories';arguments=@{limit=1}},
    @{name='search_books';arguments=@{query='בראשית';limit=2}},
    @{name='lookup_title';arguments=@{name='בראשית';limit=2}},
    @{name='get_book_info';arguments=@{book_id=$bookId}},
    @{name='get_book_toc';arguments=@{book_id=$bookId;limit=2}},
    @{name='get_links';arguments=@{book_id=$bookId;line_index=$line;limit=2}},
    @{name='get_line_anchors';arguments=@{book_id=$bookId;line_index=$line}},
    @{name='get_commentaries';arguments=@{book_id=$bookId;line_index=$line;limit=2}},
    @{name='list_commentators';arguments=@{book_id=$bookId;line_index=$line}},
    @{name='resolve_refs';arguments=@{references=@('בראשית א א');limit=1;heref_fallback=$false}},
    @{name='search_facet_counts';arguments=@{query='מונחבדיקהנדירמאוד';limit=1}},
    @{name='full_text_search';arguments=@{query='שבת';mode='exact';limit=1}},
    @{name='full_text_search';arguments=@{query='שבת';mode='fuzzy';distance=1;limit=1}}
  )
  foreach($case in $cases) {
    $r=Rpc 'tools/call' $case
    if($r.error -or $r.result.isError -or !$r.result.content) { throw "Official tool failed: $($case.name)" }
  }
  $invalid=Rpc 'tools/call' @{name='get_text';arguments=@{book='בראשית';book_id=$bookId}}
  if($invalid.error.code -ne -32602) { throw 'Conflicting book selectors were accepted.' }
  $unsupported=Rpc 'tools/call' @{name='search_otzaria';arguments=@{query='שבת';bold_only=$true}}
  if($unsupported.error.code -ne -32602) { throw 'Unsupported search option was ignored.' }
  $legacySearch=Rpc 'tools/call' @{name='search_otzaria';arguments=@{query='שבת';limit=3}}
  $legacyRead=Rpc 'tools/call' @{name='get_text';arguments=@{book=[string]$candidate.book_id;start_line=$candidate.line_index;count=3}}
  $legacyTitle=Rpc 'tools/call' @{name='get_book_toc';arguments=@{book='בראשית';limit=3}}
  $legacyStatus=Rpc 'tools/call' @{name='get_library_status';arguments=@{}}
  foreach($r in @($legacySearch,$legacyRead,$legacyTitle,$legacyStatus)) {
    if($r.error -or $r.result.isError) { throw 'Legacy compatibility call failed.' }
  }
  if($legacySearch.result.structuredContent.count -ne 3 -or !$legacyRead.result.structuredContent.lines[0].text -or
     $null -eq $legacyTitle.result.structuredContent.toc -or !$legacyStatus.result.structuredContent.tantivy_ready) {
    throw 'Legacy structured result missing expected fields.'
  }
  $backend=Get-CimInstance Win32_Process -Filter "ParentProcessId=$($p.Id)" |
    Where-Object { $_.Name -eq 'otzaria-mcp-windows-x86_64.exe' } | Select-Object -First 1
  if(!$backend) { throw 'Owned backend process not found.' }
  Stop-Process -Id $backend.ProcessId -Force
  $recovered=Rpc 'tools/list' @{}
  if($recovered.error -or $recovered.result.tools.Count -ne 18) { throw 'Backend did not recover.' }
  $node=[Diagnostics.ProcessStartInfo]::new('node')
  $node.UseShellExecute=$false
  $node.ArgumentList.Add((Join-Path $root 'tests/worker-gateway.mjs'))
  $node.Environment['TEST_GATEWAY_TOKEN']=$token
  $node.Environment['TEST_GATEWAY_PORT']=[string]$port
  $integration=[Diagnostics.Process]::Start($node)
  try {
    if(!$integration.WaitForExit(120000)) { $integration.Kill(); throw 'Worker integration timed out' }
    if($integration.ExitCode -ne 0) { throw 'Worker integration failed' }
  } finally { $integration.Dispose() }
  [pscustomobject]@{Ready=$ready;Protocol=$init.result.protocolVersion;Tools=$list.result.tools.Count
    SearchReturned=$data.returned;ReferenceFound=$null -ne $candidate;TextRead=$true;OfficialCases=$cases.Count
    UnauthorizedRejected=$true;CrashRecovery=$true} | Format-List
} finally {
  if(!$p.HasExited) { $p.Kill(); $p.WaitForExit(5000) | Out-Null }
  $p.Dispose()
}
