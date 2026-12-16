$ErrorActionPreference='Stop'
$folder=Join-Path ([IO.Path]::GetTempPath()) ('enhanced-fixture-'+[Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $folder | Out-Null
try {
    $a=Join-Path $folder 'a.backup'; $b=Join-Path $folder 'b.backup'; $c=Join-Path $folder 'c.backup'
    '{"Conf/ExceptSites":{"a.example":[]},"Conf/routeMode":2,"Servers/serversList":"synthetic-secret-not-real","Conf/enhancedRuManaged":{"profile":0,"rules":["one.ru","two.ru"],"blocked":["two.ru"],"automatic":true}}' | Set-Content -LiteralPath $a
    '{"Conf/enhancedRuManaged":{"blocked":["two.ru"],"automatic":true,"rules":["one.ru","two.ru"],"profile":0},"Servers/serversList":"synthetic-secret-not-real","Conf/routeMode":2,"Conf/ExceptSites":{"a.example":[]}}' | Set-Content -LiteralPath $b
    '{"Conf/ExceptSites":{"b.example":[]},"Conf/routeMode":1,"Servers/serversList":"different-synthetic-value"}' | Set-Content -LiteralPath $c
    $tool=Join-Path $PSScriptRoot 'backup-check.ps1'
    $raw=& $tool -Backup $a -CompareWith $b
    $same=$raw | ConvertFrom-Json
    if($same.comparison.managed -ne 'equal' -or $same.comparison.server_list -ne 'equal' -or $same.first.managed_rule_count -ne 2 -or $same.first.except_manual_count -ne 1) { throw 'Equal backup comparison failed' }
    if($raw -match 'synthetic-secret|one\.ru|a\.example') {throw 'Report leaked fixture data'}
    $diff=(& $tool -Backup $a -CompareWith $c) | ConvertFrom-Json
    if($diff.comparison.managed -ne 'missing_one' -or $diff.comparison.server_list -ne 'different' -or $diff.comparison.except_manual -ne 'different' -or $diff.comparison.route_mode -ne 'different') {throw 'Difference test failed'}
    $failed=$false
    try { & $tool -Backup $a -Output $a | Out-Null } catch { $failed=$true }
    if(!$failed) {throw 'Overwrite guard failed'}
    'Synthetic backup tests passed: equal, different, managed layer missing, redaction, overwrite refusal.'
} finally { Remove-Item -LiteralPath $folder -Recurse -Force }
