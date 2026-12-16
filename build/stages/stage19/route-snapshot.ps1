param([ValidateSet('all','direct_exceptions','vpn_only')][string]$Mode='all',[ValidateSet('baseline','connected','disconnected','reconnected')][string]$Phase='baseline',[ValidateSet('VLESS','AWG','WG','other')][string]$Protocol='VLESS',[ValidateRange(0,1000000)][int]$RuleCount=0)
$ErrorActionPreference='Stop'
# Read-only: no changes to routes, DNS, registry, services, or connection.
# No route destinations, gateways, credentials, interface names or addresses in output.
function Read-RouteCounts([string]$family){
    $rows=@(Get-NetRoute -AddressFamily $family -PolicyStore ActiveStore -ErrorAction Stop)
    return [ordered]@{total=$rows.Count;defaults=@($rows|Where-Object {$_.DestinationPrefix -in @('0.0.0.0/0','::/0')}).Count;host_routes=@($rows|Where-Object {$_.DestinationPrefix -match '/(32|128)$'}).Count;interfaces=@($rows|Group-Object InterfaceIndex|ForEach-Object {@{index=[int]$_.Name;count=$_.Count}}|Sort-Object index)}
}
$sw=[Diagnostics.Stopwatch]::StartNew()
$observations=[ordered]@{schema=1;utc=[DateTime]::UtcNow.ToString('o');mode=$Mode;phase=$Phase;protocol=$Protocol;declared_rule_count=$RuleCount;ipv4=$null;ipv6=$null;ipv4_available=$false;ipv6_available=$false;service_running=$null;tunnel_service_present=$null;traffic_verified=$false}
foreach($family in @('IPv4','IPv6')){
    try{$key=$family.ToLowerInvariant();$observations[$key]=Read-RouteCounts $family;$observations[$key+'_available']=$true}catch{}
}
try{
    $svc=@(Get-CimInstance Win32_Service -Filter 'Name="AmneziaVPN-service" OR Name="AmneziaWGTunnel$AmneziaVPN"' -ErrorAction Stop)
    $observations.service_running=@($svc|Where-Object {$_.Name -eq 'AmneziaVPN-service' -and $_.State -eq 'Running'}).Count -eq 1
    $observations.tunnel_service_present=@($svc|Where-Object Name -eq 'AmneziaWGTunnel$AmneziaVPN').Count -gt 0
}catch{}
$observations.measurement_ms=$sw.ElapsedMilliseconds
$observations|ConvertTo-Json -Depth 7 -Compress
