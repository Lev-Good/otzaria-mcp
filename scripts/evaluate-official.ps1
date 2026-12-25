param(
  [string]$Executable = (Join-Path (Split-Path -Parent $PSScriptRoot) 'dist/official-bin/otzaria-mcp-windows-x86_64.exe'),
  [string]$DataDir = 'C:\ProgramData\otzaria'
)
$ErrorActionPreference = 'Stop'
$info = [Diagnostics.ProcessStartInfo]::new((Resolve-Path $Executable).Path)
$info.UseShellExecute = $false
$info.CreateNoWindow = $true
$info.RedirectStandardInput = $true
$info.RedirectStandardOutput = $true
$info.RedirectStandardError = $true
$info.StandardInputEncoding = [Text.UTF8Encoding]::new($false)
$info.StandardOutputEncoding = [Text.UTF8Encoding]::new($false)
$info.ArgumentList.Add('--data-dir')
$info.ArgumentList.Add($DataDir)
$p = [Diagnostics.Process]::new()
$p.StartInfo = $info
$script:rpcId = 0
function Send-Message($message) {
  $p.StandardInput.WriteLine(($message | ConvertTo-Json -Depth 15 -Compress))
  $p.StandardInput.Flush()
}
function Call-Rpc([string]$method, $parameters) {
  $script:rpcId++
  Send-Message @{jsonrpc='2.0'; id=$script:rpcId; method=$method; params=$parameters}
  $task = $p.StandardOutput.ReadLineAsync()
  if (!$task.Wait(120000)) { throw "Timeout: $method" }
  $line = $task.Result
  if (!$line) { throw "Server closed during $method" }
  $response = $line | ConvertFrom-Json
  if ($response.error) { throw "RPC error $($response.error.code) during $method ($($parameters.name)): $($response.error.message)" }
  $response.result
}
try {
  $null = $p.Start()
  $stderr = $p.StandardError.ReadToEndAsync()
  $init = Call-Rpc 'initialize' @{protocolVersion='2025-03-26'; capabilities=@{}; clientInfo=@{name='local-evaluation';version='1'}}
  Send-Message @{jsonrpc='2.0';method='notifications/initialized'}
  $list = Call-Rpc 'tools/list' @{}
  $status = Call-Rpc 'tools/call' @{name='library_info';arguments=@{}}
  if ($status.isError) { throw 'library_info failed' }
  $statusData = $status.content[0].text | ConvertFrom-Json
  $search = Call-Rpc 'tools/call' @{name='full_text_search';arguments=@{query='שבת';limit=3;mode='advanced'}}
  if ($search.isError) { throw 'full_text_search failed' }
  $searchData = $search.content[0].text | ConvertFrom-Json
  $resolved = Call-Rpc 'tools/call' @{name='resolve_ref';arguments=@{reference='בראשית א א';limit=3;heref_fallback=$false}}
  if ($resolved.isError) { throw 'resolve_ref failed' }
  $candidates = $resolved.content[0].text | ConvertFrom-Json
  $readOk = $false
  $commentariesOk = $false
  if ($candidates.candidates.Count -gt 0) {
    $first = $candidates.candidates[0]
    $read = Call-Rpc 'tools/call' @{name='get_text';arguments=@{book_id=$first.book_id;line_index=$first.line_index;limit=3}}
    $readOk = !$read.isError -and $null -ne $read.content
    $commentary = Call-Rpc 'tools/call' @{name='get_commentaries';arguments=@{book_id=$first.book_id;line_index=$first.line_index;limit=3}}
    $commentariesOk = !$commentary.isError -and $null -ne $commentary.content
  }
  [pscustomobject]@{
    Server=$init.serverInfo.name
    Protocol=$init.protocolVersion
    ToolCount=$list.tools.Count
    Tools=($list.tools.name -join ', ')
    LibrarySchema=$statusData.schema_version
    DatabaseSchema=$statusData.db_schema_version
    IndexAvailable=$statusData.index.available
    IndexSchema=$statusData.index.info.found_schema_version
    EngineSchema=$statusData.index.info.engine_schema_version
    EngineVersion=$statusData.index.info.engine_version
    IndexDocuments=$statusData.index.info.documents
    LexicalDictionary=$statusData.index.info.lexical_dictionary
    TranslationDictionary=$statusData.index.info.translation_dictionary
    AcronymsDictionary=$statusData.index.info.acronyms_dictionary
    SearchReturned=$searchData.returned
    ReferenceCandidates=$candidates.count
    TextRead=$readOk
    CommentariesRead=$commentariesOk
    SearchReturnedJson=$null -ne $searchData
    SearchTopLevelFields=($searchData.PSObject.Properties.Name -join ', ')
  } | Format-List
} finally {
  if (!$p.HasExited) { $p.Kill(); $p.WaitForExit(5000) | Out-Null }
  $p.Dispose()
}
