$ErrorActionPreference='Stop'
$dir=Join-Path ([IO.Path]::GetTempPath()) ('rc6-export-'+[Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $dir|Out-Null
try{
    $backup=Join-Path $dir 'sample.backup'
    $direct=Join-Path $dir 'direct.json'
    $vpn=Join-Path $dir 'vpn.json'
    $tool=Join-Path $PSScriptRoot 'export-portable-rules.ps1'
    '{"Conf/ExceptSites":{"manual.example":["203.0.113.3"],"5.1.0.0/16":[],"*.ru":[],"unresolved.example":[],"999.1.2.3":[]},"Conf/ForwardSites":{"198.51.100.2":[]},"Conf/enhancedRuManaged":{"profile":1,"rules":["5.1.0.0/16","5.2.0.0/16","5.3.0.0/16"],"blocked":["5.2.0.0/16"],"automatic":true},"Servers/serversList":"synthetic-secret"}'|Set-Content -LiteralPath $backup -Encoding UTF8
    $hash=(Get-FileHash -LiteralPath $backup).Hash
    $stats=(& $tool -Backup $backup -Mode direct -Output $direct)|ConvertFrom-Json
    # Windows PowerShell 5.1 emits a JSON array as one pipeline object;
    # PowerShell 7 enumerates it. Assign first, then normalize the array.
    $raw=Get-Content -LiteralPath $direct -Raw
    if(!$raw.Trim().StartsWith('[')){throw 'Direct export must be a JSON array'}
    $decoded=ConvertFrom-Json -InputObject $raw
    $rows=@($decoded)
    Write-Host "PowerShell $($PSVersionTable.PSVersion): direct decoded rows=$($rows.Count)"
    $stats|ConvertTo-Json -Depth 4 -Compress|Out-Host
    if($rows.Count -ne 3 -or $stats.manual_exported -ne 2 -or $stats.managed_exported -ne 1 -or $stats.suppressed -ne 1 -or $stats.manual_precedence -ne 1 -or $stats.portable_complete -or $stats.manual_skipped -ne 3){throw 'Direct export mismatch'}
    if(@($rows|Where-Object hostname -eq '5.3.0.0/16').Count -ne 1 -or @($rows|Where-Object hostname -eq '5.2.0.0/16').Count){throw 'Ownership mismatch'}
    $manualRow=@($rows|Where-Object hostname -eq 'manual.example')
    if($manualRow.Count -ne 1 -or $manualRow[0].ips -isnot [array] -or $manualRow[0].ips.Count -ne 1 -or $manualRow[0].ips[0] -ne '203.0.113.3' -or $manualRow[0].ip -ne '203.0.113.3'){throw 'Manual IP array mismatch'}
    foreach($row in @($rows|Where-Object hostname -ne 'manual.example')){
        if($row.ips -isnot [array] -or $row.ips.Count -ne 0 -or $row.ip -ne ''){throw 'Network IP array mismatch'}
    }
    if((Get-Content -LiteralPath $direct -Raw) -match 'synthetic-secret|unresolved\.example|\*\.ru'){throw 'Unsupported or secret data exported'}
    $stats2=(& $tool -Backup $backup -Mode vpn_only -Output $vpn)|ConvertFrom-Json
    if(!$stats2.portable_complete -or $stats2.manual_exported -ne 1 -or $stats2.managed_exported -ne 0 -or !(Get-Content -LiteralPath $vpn -Raw).Trim().StartsWith('[')){throw 'Single-row VPN-only export mismatch'}
    $single=ConvertFrom-Json -InputObject (Get-Content -LiteralPath $vpn -Raw)
    $singleRows=@($single)
    if($singleRows.Count -ne 1 -or $singleRows[0].hostname -ne '198.51.100.2' -or $singleRows[0].ips -isnot [array] -or $singleRows[0].ips.Count -ne 0){throw 'Single-row export content mismatch'}
    $failed=$false;try{& $tool -Backup $backup -Mode direct -Output $direct|Out-Null}catch{$failed=$true};if(!$failed){throw 'Overwrite allowed'}
    if((Get-FileHash -LiteralPath $backup).Hash -ne $hash){throw 'Source backup modified'}
    $domain=Join-Path $dir 'domain.backup'
    $dest=Join-Path $dir 'domain.json'
    '{"Conf/ExceptSites":{"203.0.113.5":[]},"Conf/enhancedRuManaged":{"profile":0,"rules":["*.ru","example.ru"],"blocked":[],"automatic":false}}'|Set-Content -LiteralPath $domain -Encoding UTF8
    $stats3=(& $tool -Backup $domain -Mode direct -Output $dest)|ConvertFrom-Json
    if(!$stats3.managed_domain_layer_not_portable -or $stats3.managed_skipped -ne 2 -or $stats3.portable_complete){throw 'Domain layer warning missing'}
    'Portable export synthetic tests passed: both modes, precedence, suppression, skipped domains, redaction and source preservation.'
}finally{Remove-Item -LiteralPath $dir -Recurse -Force}
