# Read-only network evidence. No connection or route changes, no upload.
function Get-EchoUri([string]$Text) {
    $uri = $null
    if (![Uri]::TryCreate($Text.Trim(), [UriKind]::Absolute, [ref]$uri) -or
        $uri.Scheme -ne 'https' -or $uri.UserInfo -or $uri.Query -or $uri.Fragment -or
        !$uri.Host -or $uri.IsLoopback) { throw 'Use an HTTPS echo URL without credentials, query or fragment.' }
    return $uri
}
function Parse-EchoAddress([string]$Text) {
    $ip = $null
    if ($Text.Length -gt 128 -or ![Net.IPAddress]::TryParse($Text.Trim(), [ref]$ip)) {
        throw 'The response is not a plain IP address.'
    }
    return $ip.ToString()
}
function Compare-Echo([string]$Baseline, [string]$Current) {
    if (!$Current) { return 'unavailable' }
    if (!$Baseline) { return 'no_baseline' }
    if ($Baseline -eq $Current) { return 'same' }
    return 'changed'
}
function Invoke-Echo([string]$Text) {
    if ([string]::IsNullOrWhiteSpace($Text)) { return @{ status='not_requested'; address=$null; family=$null; dns_ok=$null; elapsed_ms=$null } }
    $uri=Get-EchoUri $Text
    Add-Type -AssemblyName System.Net.Http
    $handler=[Net.Http.HttpClientHandler]::new()
    $handler.UseProxy=$false
    $handler.AllowAutoRedirect=$false
    $http=[Net.Http.HttpClient]::new($handler)
    $http.Timeout=[TimeSpan]::FromSeconds(8)
    $http.MaxResponseContentBufferSize=1024
    $sw=[Diagnostics.Stopwatch]::StartNew()
    $dns=$false
    try {
        # Independent bounded DNS lookup; do not retain DNS addresses.
        try {
            $task=[Net.Dns]::GetHostAddressesAsync($uri.DnsSafeHost)
            if ($task.Wait(3000)) { $dns=$task.Result.Count -gt 0 }
        } catch {}
        $response=$http.GetAsync($uri).GetAwaiter().GetResult()
        try {
            if (!$response.IsSuccessStatusCode) { return @{status='http_failure'; address=$null; family=$null; dns_ok=$dns; elapsed_ms=$sw.ElapsedMilliseconds} }
            $address=Parse-EchoAddress ($response.Content.ReadAsStringAsync().GetAwaiter().GetResult())
            $family=if(([Net.IPAddress]::Parse($address)).AddressFamily -eq [Net.Sockets.AddressFamily]::InterNetwork){4}else{6}
            return @{status='ok'; address=$address; family=$family; dns_ok=$dns; elapsed_ms=$sw.ElapsedMilliseconds}
        } finally { $response.Dispose() }
    } catch {
        return @{status='probe_failure'; address=$null; family=$null; dns_ok=$dns; elapsed_ms=$sw.ElapsedMilliseconds}
    } finally { $http.Dispose(); $handler.Dispose() }
}
function Get-LanObservation([string]$Text) {
    if ([string]::IsNullOrWhiteSpace($Text)) { return @{status='not_requested'; tcp_ok=$null; elapsed_ms=$null} }
    # Explicit IPv4 and port. Restrict to RFC1918 to avoid probing public hosts.
    if ($Text.Trim() -notmatch '^((?:\d{1,3}\.){3}\d{1,3}):(\d{1,5})$') { throw 'Use a private IPv4 and TCP port.' }
    $address=$Matches[1]; $port=[int]$Matches[2]; $ip=$null
    if (![Net.IPAddress]::TryParse($address,[ref]$ip) -or $ip.AddressFamily -ne [Net.Sockets.AddressFamily]::InterNetwork -or $port -lt 1 -or $port -gt 65535) { throw 'Invalid LAN endpoint.' }
    $b=$ip.GetAddressBytes()
    if (!($b[0] -eq 10 -or ($b[0] -eq 172 -and $b[1] -ge 16 -and $b[1] -le 31) -or ($b[0] -eq 192 -and $b[1] -eq 168))) { throw 'LAN target must be RFC1918.' }
    $client=[Net.Sockets.TcpClient]::new()
    $sw=[Diagnostics.Stopwatch]::StartNew()
    $ok=$false
    try {
        $task=$client.ConnectAsync($ip,$port)
        if ($task.Wait(3000)) { $ok=$client.Connected }
    } catch {} finally { $client.Dispose() }
    return @{status='tested'; tcp_ok=$ok; elapsed_ms=$sw.ElapsedMilliseconds}
}
function Get-SystemObservation {
    $svc=Get-Service -Name 'AmneziaVPN-service' -ErrorAction SilentlyContinue
    $tunnel=Get-Service -Name 'AmneziaWGTunnel$AmneziaVPN' -ErrorAction SilentlyContinue
    $v4=$null; $v6=$null
    try { $v4=@(Get-NetRoute -AddressFamily IPv4 -PolicyStore ActiveStore -ErrorAction Stop).Count } catch {}
    try { $v6=@(Get-NetRoute -AddressFamily IPv6 -PolicyStore ActiveStore -ErrorAction Stop).Count } catch {}
    return [ordered]@{
        service=if($svc){[string]$svc.Status}else{'Absent'}
        tunnel_service=if($tunnel){[string]$tunnel.Status}else{'Absent'}
        ipv4_routes=$v4; ipv6_routes=$v6
    }
}
function New-PublicObservation($Raw,[string]$Baseline) {
    # Allowlist fields; never serialize IP, endpoint URL, route destinations, or DNS answers.
    return [ordered]@{status=$Raw.status; family=$Raw.family; dns_ok=$Raw.dns_ok;
        elapsed_ms=$Raw.elapsed_ms; relative_to_baseline=(Compare-Echo $Baseline $Raw.address)}
}
