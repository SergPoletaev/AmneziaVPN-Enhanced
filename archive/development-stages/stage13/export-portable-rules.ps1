param(
    [Parameter(Mandatory)][string]$Backup,
    [Parameter(Mandatory)][ValidateSet('direct','vpn_only')][string]$Mode,
    [Parameter(Mandatory)][string]$Output
)
$ErrorActionPreference='Stop'
function Is-IPv4Rule([string]$s) {
    if($s -notmatch '^([0-9]{1,3}\.){3}[0-9]{1,3}(/(0|[1-9]|[12][0-9]|3[012]))?$'){return $false}
    $hostPart=$s.Split('/')[0]
    foreach($part in $hostPart.Split('.')){if([int]$part -gt 255 -or ($part.Length -gt 1 -and $part[0] -eq '0')){return $false}}
    return $true
}
function Is-ExactDomain([string]$s) {
    if($s.Length -gt 253 -or $s -notmatch '\.'){return $false}
    if($s -match '^[0-9.]+$'){return $false}
    foreach($label in $s.Split('.')){if($label -notmatch '^[a-zA-Z0-9](?:[a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?$'){return $false}}
    return $true
}
function Get-Entry($obj,[string]$key) {
    $prop=$obj.PSObject.Properties[$key]
    if($prop){return ,$prop.Value}
    return $null
}
$item=Get-Item -LiteralPath $Backup
if($item.PSIsContainer -or $item.Length -eq 0 -or $item.Length -gt 32MB){throw 'Invalid backup size'}
try{$cfg=Get-Content -LiteralPath $Backup -Raw -Encoding UTF8|ConvertFrom-Json -ErrorAction Stop}catch{throw 'Invalid backup JSON'}
if($cfg -isnot [pscustomobject] -or !@($cfg.PSObject.Properties|Where-Object Name -like 'Conf/*').Count){throw 'Expected Amnezia backup'}
$full=[IO.Path]::GetFullPath($Output)
if([IO.Path]::GetExtension($full) -ne '.json' -or (Test-Path -LiteralPath $full)){throw 'Choose a new JSON output file'}
$key=if($Mode -eq 'direct'){'Conf/ExceptSites'}else{'Conf/ForwardSites'}
$manual=Get-Entry $cfg $key
if($null -ne $manual -and $manual -isnot [pscustomobject]){throw 'Invalid manual rule map'}
$rows=[Collections.Generic.List[object]]::new()
$seen=[Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
$stats=[ordered]@{schema=1;mode=$Mode;manual_exported=0;managed_exported=0;manual_skipped=0;managed_skipped=0;unresolved_domains=0;wildcards=0;invalid_or_unsupported=0;manual_precedence=0;suppressed=0;managed_domain_layer_not_portable=$false;portable_complete=$false;runtime_verified=$false}
if($manual){
    foreach($p in $manual.PSObject.Properties){
        $name=$p.Name
        if($name.StartsWith('*.')){$stats.wildcards++;$stats.manual_skipped++;continue}
        $isIp=Is-IPv4Rule $name
        if(!$isIp -and !(Is-ExactDomain $name)){$stats.invalid_or_unsupported++;$stats.manual_skipped++;continue}
        $ips=@()
        if($null -ne $p.Value){
            if($p.Value -is [string]){$ips=@($p.Value)}elseif($p.Value -is [array]){$ips=@($p.Value)}else{$stats.invalid_or_unsupported++;$stats.manual_skipped++;continue}
        }
        if(@($ips|Where-Object {$_ -isnot [string] -or !($_ -eq '' -or (Is-IPv4Rule $_))}).Count){$stats.invalid_or_unsupported++;$stats.manual_skipped++;continue}
        $ips=@($ips|Where-Object {$_ -ne ''}|Select-Object -Unique)
        if(!$isIp -and !$ips.Count){$stats.unresolved_domains++;$stats.manual_skipped++;continue}
        if(!$seen.Add($name)){$stats.invalid_or_unsupported++;$stats.manual_skipped++;continue}
        $rows.Add([ordered]@{hostname=$name;ips=$ips;ip=if($ips.Count){$ips[0]}else{''}})
        $stats.manual_exported++
    }
}
if($Mode -eq 'direct'){
    $layer=Get-Entry $cfg 'Conf/enhancedRuManaged'
    if($layer -and @($layer.PSObject.Properties).Count){
        if($layer -isnot [pscustomobject] -or $layer.profile -notin @(0,1,2) -or $layer.rules -isnot [array] -or $layer.rules.Count -gt 60000 -or $layer.blocked -isnot [array] -or $layer.blocked.Count -gt 60000){throw 'Invalid managed layer'}
        $blocked=[Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
        foreach($rule in $layer.blocked){if($rule -isnot [string]){throw 'Invalid suppressed rule'};[void]$blocked.Add($rule)}
        $unique=[Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
        foreach($rule in $layer.rules){
            if($rule -isnot [string]){throw 'Invalid managed rule'}
            if(!$unique.Add($rule)){continue}
            if($blocked.Contains($rule)){$stats.suppressed++;continue}
            if($manual -and $manual.PSObject.Properties[$rule]){$stats.manual_precedence++;continue}
            if($layer.profile -eq 0){$stats.managed_domain_layer_not_portable=$true;$stats.managed_skipped++;continue}
            if(!(Is-IPv4Rule $rule) -or !$seen.Add($rule)){$stats.invalid_or_unsupported++;$stats.managed_skipped++;continue}
            $rows.Add([ordered]@{hostname=$rule;ips=@();ip=''})
            $stats.managed_exported++
        }
    }
}
$stats.portable_complete=($stats.manual_skipped -eq 0 -and $stats.managed_skipped -eq 0)
if(!$rows.Count){throw 'No portable rules; no output was created'}
# Preserve the upstream list schema, even for one row; never export server settings.
$json=ConvertTo-Json -InputObject ($rows.ToArray()) -Depth 6
$stream=[IO.File]::Open($full,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write)
try{$writer=[IO.StreamWriter]::new($stream,[Text.UTF8Encoding]::new($false));try{$writer.Write($json)}finally{$writer.Dispose()}}finally{$stream.Dispose()}
$stats|ConvertTo-Json -Depth 4
