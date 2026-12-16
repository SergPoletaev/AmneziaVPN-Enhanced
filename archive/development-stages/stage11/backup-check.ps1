param(
    [Parameter(Mandatory)][string]$Backup,
    [string]$CompareWith,
    [string]$Output
)
$ErrorActionPreference = 'Stop'
function Read-Backup([string]$file) {
    $item = Get-Item -LiteralPath $file
    if ($item.PSIsContainer -or $item.Length -gt 32MB -or $item.Length -eq 0) { throw 'Invalid backup size' }
    try { $o = Get-Content -LiteralPath $file -Raw -Encoding UTF8 | ConvertFrom-Json -ErrorAction Stop }
    catch { throw 'Invalid backup JSON (contents not included in diagnostic)' }
    if ($null -eq $o -or $o -isnot [pscustomobject]) { throw 'Expected backup JSON object' }
    if (!@($o.PSObject.Properties | Where-Object { $_.Name -match '^(Conf|Servers)/' }).Count) { throw 'No recognized Amnezia backup settings' }
    return $o
}
function Get-Value($o,[string]$key) {
    $v=$o.PSObject.Properties[$key]
    if ($v) { return ,$v.Value }
    return $null
}
function Count-Map($obj) {
    if ($obj -is [pscustomobject]) { return @($obj.PSObject.Properties).Count }
    return 0
}
function Canonical($v) {
    if ($null -eq $v) { return 'null' }
    if ($v -is [pscustomobject]) {
        $entries=@(foreach($prop in ($v.PSObject.Properties | Sort-Object Name)) {
            (ConvertTo-Json -InputObject $prop.Name -Compress) + ':' + (Canonical $prop.Value)
        })
        return '{'+($entries -join ',')+'}'
    }
    if ($v -is [System.Array]) {
        $entries=@(foreach($child in $v) { Canonical $child })
        return '['+($entries -join ',')+']'
    }
    return (ConvertTo-Json -InputObject $v -Compress -Depth 100)
}
function Summary($o) {
    $layer=Get-Value $o 'Conf/enhancedRuManaged'
    $server=Get-Value $o 'Servers/serversList'
    $profile=$null
    if ($layer -is [pscustomobject] -and $layer.profile -in @(0,1,2)) { $profile=[int]$layer.profile }
    return [ordered]@{
        recognized=$true
        config_key_count=@($o.PSObject.Properties | Where-Object Name -like 'Conf/*').Count
        server_key_count=@($o.PSObject.Properties | Where-Object Name -like 'Servers/*').Count
        server_list_present=($null -ne $server)
        forward_manual_count=(Count-Map (Get-Value $o 'Conf/ForwardSites'))
        except_manual_count=(Count-Map (Get-Value $o 'Conf/ExceptSites'))
        managed_profile=$profile
        managed_rule_count=if($layer -and $layer.rules){@($layer.rules).Count}else{0}
        managed_suppression_count=if($layer -and $layer.blocked){@($layer.blocked).Count}else{0}
        managed_auto=if($layer){$layer.automatic -eq $true}else{$false}
    }
}
$first=Read-Backup $Backup
$report=[ordered]@{schema=1; first=(Summary $first); comparison=$null; actual_restore_verified=$false; premium_verified=$false}
if($CompareWith) {
    $second=Read-Backup $CompareWith
    $report.second=Summary $second
    $groups=[ordered]@{
        server_list='Servers/serversList'
        forward_manual='Conf/ForwardSites'
        except_manual='Conf/ExceptSites'
        managed='Conf/enhancedRuManaged'
        route_mode='Conf/routeMode'
        site_split_enabled='Conf/sitesSplitTunnelingEnabled'
    }
    $result=[ordered]@{}
    foreach($g in $groups.Keys) {
        $key=$groups[$g]; $a=$first.PSObject.Properties[$key]; $b=$second.PSObject.Properties[$key]
        $result[$g]=if(!$a -and !$b){'absent_both'}elseif(!$a -or !$b){'missing_one'}elseif((Canonical $a.Value) -ceq (Canonical $b.Value)){'equal'}else{'different'}
    }
    $report.comparison=$result
}
$json=$report | ConvertTo-Json -Depth 8
if($Output) {
    $full=[IO.Path]::GetFullPath($Output)
    if($full -eq [IO.Path]::GetFullPath($Backup) -or ($CompareWith -and $full -eq [IO.Path]::GetFullPath($CompareWith))) { throw 'Output must not overwrite source backup' }
    if(Test-Path -LiteralPath $full) { throw 'Output exists; choose a new report filename' }
    $json | Set-Content -LiteralPath $full -Encoding UTF8
}
$json
