param(
    [Parameter(Mandatory)][string]$Probe,
    [Parameter(Mandatory)][string]$Report
)
$ErrorActionPreference='Stop'
if ($env:GITHUB_ACTIONS -ne 'true' -or $env:RUNNER_ENVIRONMENT -ne 'github-hosted' -or
    $env:GITHUB_REPOSITORY -ne 'SergPoletaev/AmneziaVPN-Enhanced' -or $env:RUNNER_OS -ne 'Windows') {
    throw 'Disposable hosted runner only'
}
if (Get-Service -Name 'AmneziaWGTunnel$AmneziaVPN' -ErrorAction SilentlyContinue) { throw 'No active tunnel allowed' }
function IPv4Number([string]$ip) {
    $bytes=[Net.IPAddress]::Parse($ip).GetAddressBytes()
    if($bytes.Length -ne 4){throw 'Expected IPv4'}
    return [uint64]$bytes[0]*16777216+[uint64]$bytes[1]*65536+[uint64]$bytes[2]*256+[uint64]$bytes[3]
}
$low=IPv4Number '198.18.0.0'
$high=IPv4Number '198.19.255.255'
$baseline=@(Get-NetRoute -AddressFamily IPv4 -PolicyStore ActiveStore)
foreach($row in $baseline) {
    $p=$row.DestinationPrefix.Split('/')
    $bits=[int]$p[1]
    if($bits -eq 0){continue}
    $size=[uint64][Math]::Pow(2,32-$bits)
    $first=[uint64]([Math]::Floor((IPv4Number $p[0]) / $size)*$size)
    $last=$first+$size-1
    if($first -le $high -and $last -ge $low){throw 'Benchmark range overlaps an existing route'}
}
$default=@($baseline | Where-Object { $_.DestinationPrefix -eq '0.0.0.0/0' -and $_.NextHop -ne '0.0.0.0' } | Sort-Object RouteMetric,InterfaceIndex)
if(!$default.Count){throw 'No usable IPv4 default gateway'}
$gateway=$default[0].NextHop
$results=@()
function Count-Expected([int]$count) {
    $expected=[Collections.Generic.HashSet[string]]::new()
    for($n=1;$n -le $count;$n++){[void]$expected.Add(('198.18.{0}.{1}/32' -f [Math]::Floor($n/256),($n%256)))}
    $rows=@(Get-NetRoute -AddressFamily IPv4 -PolicyStore ActiveStore | Where-Object { $expected.Contains($_.DestinationPrefix) })
    $correct=@($rows | Where-Object { $_.NextHop -eq $gateway })
    return @{total=$rows.Count;correct=$correct.Count;unique=@($correct.DestinationPrefix | Sort-Object -Unique).Count}
}
function Invoke-Probe([string]$phase,[int]$count) {
    $lines=@(& $Probe $phase $count $gateway)
    $code=$LASTEXITCODE
    $json=@($lines | Where-Object { $_ -match '^\{' } | Select-Object -Last 1)
    if($json.Count -ne 1){throw "No RPC result for $phase, exit $code"}
    $obj=$json[0] | ConvertFrom-Json
    return @{exit=$code; result=$obj}
}
foreach($count in @(1000,10000)) {
    $row=[ordered]@{requested=$count; added=$null; routes_after_add=$null; deleted=$null; routes_after_delete=$null; passed=$false}
    $results+= $row
    try {
        $row.added=Invoke-Probe 'add' $count
        $row.routes_after_add=Count-Expected $count
    } finally {
        # Cleanup uses only the same benchmark addresses. Never remove other routes.
        try {
            $row.deleted=Invoke-Probe 'delete' $count
            $row.routes_after_delete=Count-Expected $count
        } finally {
            $row.passed=($null -ne $row.added -and $row.added.exit -eq 0 -and
                $null -ne $row.routes_after_add -and $row.routes_after_add.total -eq $count -and
                $row.routes_after_add.correct -eq $count -and $row.routes_after_add.unique -eq $count -and
                $null -ne $row.deleted -and $row.deleted.exit -eq 0 -and
                $null -ne $row.routes_after_delete -and $row.routes_after_delete.total -eq 0)
            $results | ConvertTo-Json -Depth 8 -AsArray | Set-Content -LiteralPath $Report -Encoding utf8
        }
    }
    if(!$row.passed){throw "Live Windows route regression failed at $count routes"}
}
Write-Host 'Real IPC and Windows route table checks passed: 1000 and 10000 routes; no VPN tunnel or traffic was exercised.'
