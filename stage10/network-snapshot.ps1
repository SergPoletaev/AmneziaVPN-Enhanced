param(
    [Parameter(Mandatory)][ValidateSet('baseline','connected','disconnected')][string]$Phase,
    [Parameter(Mandatory)][string]$OutputDirectory,
    [string]$DirectIPv4,
    [string]$VpnIPv4,
    [string]$LanIPv4
)
$ErrorActionPreference = 'Stop'
function Get-Probe([string]$address, [string]$role) {
    if (!$address) { return @{ role=$role; tested=$false } }
    $ip = [Net.IPAddress]::Parse($address)
    if ($ip.AddressFamily -ne [Net.Sockets.AddressFamily]::InterNetwork) { throw 'IPv4 only' }
    $sw=[Diagnostics.Stopwatch]::StartNew()
    try {
        $route = @(Find-NetRoute -RemoteIPAddress $address -ErrorAction Stop | Where-Object { $_.PSObject.Properties['DestinationPrefix'] }) | Select-Object -First 1
        $sw.Stop()
        return @{ role=$role; tested=$true; route_found=[bool]$route; interface_index=$route.InterfaceIndex; prefix_length=if($route){[int]($route.DestinationPrefix.Split('/')[-1])}else{$null}; lookup_ms=$sw.ElapsedMilliseconds }
    } catch { return @{ role=$role; tested=$true; route_found=$false; lookup_ms=$sw.ElapsedMilliseconds } }
}
$adapters=@(Get-NetAdapter -ErrorAction SilentlyContinue)
$routes=@(Get-NetRoute -AddressFamily IPv4 -ErrorAction Stop)
$svc=Get-Service -Name 'AmneziaVPN-service' -ErrorAction SilentlyContinue
$tun=Get-Service -Name 'AmneziaWGTunnel$AmneziaVPN' -ErrorAction SilentlyContinue
$record=[ordered]@{
    schema=1; phase=$Phase; utc=[DateTime]::UtcNow.ToString('o')
    service_state=if($svc){[string]$svc.Status}else{'Absent'}
    tunnel_service_state=if($tun){[string]$tun.Status}else{'Absent'}
    ipv4_route_count=$routes.Count
    ipv6_route_count=@(Get-NetRoute -AddressFamily IPv6 -ErrorAction SilentlyContinue).Count
    adapter_count=$adapters.Count
    active_interface_indices=@($adapters | Where-Object Status -eq 'Up' | ForEach-Object ifIndex)
    probes=@((Get-Probe $DirectIPv4 'direct'),(Get-Probe $VpnIPv4 'vpn'),(Get-Probe $LanIPv4 'lan'))
    tunnel_traffic_verified=$false; premium_verified=$false
}
New-Item -ItemType Directory -Force -Path $OutputDirectory | Out-Null
$path=Join-Path $OutputDirectory ("route-" + $Phase + ".json")
$record | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath $path -Encoding utf8
Write-Host "Saved $path. No credentials, IP addresses or route destinations are recorded. Route lookup alone does not prove tunnel traffic."
