param([Parameter(Mandatory)][string]$ServiceExe,
      [Parameter(Mandatory)][string]$PeerExe,
      [Parameter(Mandatory)][string]$Evidence)
$ErrorActionPreference='Stop'
if ($env:GITHUB_ACTIONS -ne 'true' -or $env:RUNNER_ENVIRONMENT -ne 'github-hosted' -or
    $env:RUNNER_OS -ne 'Windows' -or $env:GITHUB_REPOSITORY -ne 'SergPoletaev/AmneziaVPN-Enhanced') {throw 'Disposable hosted Windows runner only'}
$ServiceExe=(Resolve-Path -LiteralPath $ServiceExe).Path
$PeerExe=(Resolve-Path -LiteralPath $PeerExe).Path
$installed=Join-Path $env:ProgramFiles 'AmneziaVPN\AmneziaVPN-service.exe'
if ($ServiceExe -ne $installed) {throw 'Unexpected service executable'}
$name='AmneziaWGTunnel$AmneziaVPN'
if ((Get-Service -Name $name -ErrorAction SilentlyContinue) -or (Get-NetAdapter -Name AmneziaVPN -IncludeHidden -ErrorAction SilentlyContinue)) {throw 'Existing tunnel; refusing fixture'}
if (Get-NetIPAddress -AddressFamily IPv4 | Where-Object {$_.IPAddress -like '10.253.72.*'}) {throw 'Fixture network already in use'}
if (Get-NetRoute -AddressFamily IPv4 | Where-Object DestinationPrefix -in @('10.253.72.0/30','10.253.72.2/32')) {throw 'Fixture route already in use'}
function Snapshot {
    $routes=@(Get-NetRoute -AddressFamily IPv4 -PolicyStore ActiveStore | Where-Object DestinationPrefix -in @('0.0.0.0/0','0.0.0.0/1','128.0.0.0/1','10.253.72.0/30','10.253.72.2/32') | ForEach-Object {"$($_.DestinationPrefix)|$($_.InterfaceIndex)|$($_.NextHop)|$($_.RouteMetric)"} | Sort-Object)
    $dns=@(Get-DnsClientServerAddress -AddressFamily IPv4 | Where-Object {$_.ServerAddresses.Count -gt 0} | ForEach-Object {"$($_.InterfaceIndex)|$($_.ServerAddresses -join ',')"} | Sort-Object)
    return (@($routes)+@($dns)) -join ';'
}
$before=Snapshot
$dir=Join-Path $env:RUNNER_TEMP ('vopren-awg-'+[guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $dir | Out-Null
$peer=$null
$owned=$false
$watchdog=$null
try {
    $peer=Start-Process -FilePath $PeerExe -ArgumentList ('"'+$dir+'"') -PassThru -RedirectStandardOutput (Join-Path $Evidence 'awg-peer.stdout.txt') -RedirectStandardError (Join-Path $Evidence 'awg-peer.stderr.txt')
    $path=Join-Path $dir 'fixture.json'
    for ($i=0;$i -lt 100 -and !(Test-Path -LiteralPath $path);$i++) {
        if ($peer.HasExited) {throw 'Local AWG peer exited before readiness'}
        Start-Sleep -Milliseconds 100
    }
    if (!(Test-Path -LiteralPath $path)) {throw 'Local AWG peer not ready'}
    $cfg=(Get-Content -Raw -LiteralPath $path | ConvertFrom-Json).config
    Remove-Item -LiteralPath $path -Force
    if (!$cfg.StartsWith('[Interface]') -or $cfg.Contains('"') -or $cfg -notmatch '(?m)^Endpoint = 127\.0\.0\.1:([0-9]{1,5})
    # Same executable and tunneldaemon invocation used by upstream.
    # Only the fixture subnet is installed, never default routes or DNS.
    $command='"'+$ServiceExe+'" tunneldaemon "'+$cfg+'"'
    $null=New-Service -Name $name -BinaryPathName $command -StartupType Manual -DisplayName 'VoPreN disposable AWG fixture'
    $owned=$true
    $cfg=$null;$command=$null
    $watchdogCode='Start-Sleep -Seconds 120; Stop-Service -Name ''AmneziaWGTunnel$AmneziaVPN'' -Force -ErrorAction SilentlyContinue; sc.exe delete ''AmneziaWGTunnel$AmneziaVPN'' | Out-Null'
    $encoded=[Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($watchdogCode))
    $watchdog=Start-Process -FilePath "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe" -ArgumentList "-NoProfile -NonInteractive -EncodedCommand $encoded" -PassThru
    & sc.exe sidtype $name unrestricted | Out-Host
    if ($LASTEXITCODE -ne 0) {throw 'Tunnel service SID setup failed'}
    Start-Service -Name $name
    (Get-Service -Name $name).WaitForStatus('Running',[TimeSpan]::FromSeconds(30))
    $adapter=$null
    for ($i=0;$i -lt 30;$i++) {
        $adapter=Get-NetIPAddress -AddressFamily IPv4 -IPAddress '10.253.72.1' -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($adapter -and $adapter.AddressState -eq 'Preferred') {break}
        Start-Sleep -Milliseconds 500
    }
    if (!$adapter -or $adapter.AddressState -ne 'Preferred') {throw 'AWG tunnel address did not become ready'}
    $route=Find-NetRoute -RemoteIPAddress '10.253.72.2' | Where-Object {$_.PSObject.Properties.Name -contains 'DestinationPrefix'} | Select-Object -First 1
    if (!$route -or $route.InterfaceIndex -ne $adapter.InterfaceIndex) {throw 'AWG peer route does not select fixture adapter'}
    $reply=$null
    for ($i=0;$i -lt 5;$i++) {
        try {
            $reply=Invoke-WebRequest -Uri 'http://10.253.72.2:18080/awg-proof' -TimeoutSec 5 -NoProxy
            if ($reply.StatusCode -eq 200 -and $reply.Content -match '^AWG-PEER-OK 10\.253\.72\.1:') {break}
        } catch {Write-Host "AWG local peer attempt $($i+1) not ready"}
    }
    if (!$reply -or $reply.StatusCode -ne 200 -or $reply.Content -notmatch '^AWG-PEER-OK 10\.253\.72\.1:') {throw 'Encrypted AWG peer payload not confirmed'}
    Write-Host 'Actual installed AWG tunnel driver exchanged TCP payload with isolated obfuscated AWG peer PASS'
} finally {
    if ($owned) {
        Stop-Service -Name $name -Force -ErrorAction SilentlyContinue
        & sc.exe delete $name | Out-Host
    }
    if ($peer -and !$peer.HasExited) {Stop-Process -Id $peer.Id -Force;[void]$peer.WaitForExit(5000)}
    foreach ($file in @('awg-peer.stdout.txt','awg-peer.stderr.txt')) {
        $log=Join-Path $Evidence $file
        if (Test-Path -LiteralPath $log) {Get-Content -LiteralPath $log -Tail 20 | Out-Host}
    }
    if ($watchdog -and !$watchdog.HasExited) {Stop-Process -Id $watchdog.Id -Force}
    Remove-Item -LiteralPath $dir -Recurse -Force -ErrorAction SilentlyContinue
}
for ($i=0;$i -lt 20;$i++) {
    if (!(Get-Service -Name $name -ErrorAction SilentlyContinue) -and !(Get-NetIPAddress -AddressFamily IPv4 -IPAddress '10.253.72.1' -ErrorAction SilentlyContinue) -and (Snapshot) -eq $before) {break}
    Start-Sleep -Seconds 1
}
if ((Get-Service -Name $name -ErrorAction SilentlyContinue) -or (Get-NetIPAddress -AddressFamily IPv4 -IPAddress '10.253.72.1' -ErrorAction SilentlyContinue) -or (Snapshot) -ne $before) {throw 'AWG fixture restoration failed'}
Write-Host 'AWG fixture service, route and DNS restoration PASS'
) {throw 'Unexpected fixture config'}
    $port=[int]$Matches[1]
    if ($port -lt 1 -or $port -gt 65535) {throw 'Invalid dynamic UDP port'}
    if (!(Get-NetUDPEndpoint -LocalPort $port -ErrorAction SilentlyContinue | Where-Object OwningProcess -eq $peer.Id)) {throw 'UDP endpoint not owned by fixture process'}
    # Same executable and tunneldaemon invocation used by upstream.
    # Only the fixture subnet is installed, never default routes or DNS.
    $command='"'+$ServiceExe+'" tunneldaemon "'+$cfg+'"'
    $null=New-Service -Name $name -BinaryPathName $command -StartupType Manual -DisplayName 'VoPreN disposable AWG fixture'
    $owned=$true
    $cfg=$null;$command=$null
    $watchdogCode='Start-Sleep -Seconds 120; Stop-Service -Name ''AmneziaWGTunnel$AmneziaVPN'' -Force -ErrorAction SilentlyContinue; sc.exe delete ''AmneziaWGTunnel$AmneziaVPN'' | Out-Null'
    $encoded=[Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($watchdogCode))
    $watchdog=Start-Process -FilePath "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe" -ArgumentList "-NoProfile -NonInteractive -EncodedCommand $encoded" -PassThru
    & sc.exe sidtype $name unrestricted | Out-Host
    if ($LASTEXITCODE -ne 0) {throw 'Tunnel service SID setup failed'}
    Start-Service -Name $name
    (Get-Service -Name $name).WaitForStatus('Running',[TimeSpan]::FromSeconds(30))
    $adapter=$null
    for ($i=0;$i -lt 30;$i++) {
        $adapter=Get-NetIPAddress -AddressFamily IPv4 -IPAddress '10.253.72.1' -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($adapter -and $adapter.AddressState -eq 'Preferred') {break}
        Start-Sleep -Milliseconds 500
    }
    if (!$adapter -or $adapter.AddressState -ne 'Preferred') {throw 'AWG tunnel address did not become ready'}
    $route=Find-NetRoute -RemoteIPAddress '10.253.72.2' | Where-Object {$_.PSObject.Properties.Name -contains 'DestinationPrefix'} | Select-Object -First 1
    if (!$route -or $route.InterfaceIndex -ne $adapter.InterfaceIndex) {throw 'AWG peer route does not select fixture adapter'}
    $reply=$null
    for ($i=0;$i -lt 5;$i++) {
        try {
            $reply=Invoke-WebRequest -Uri 'http://10.253.72.2:18080/awg-proof' -TimeoutSec 5 -NoProxy
            if ($reply.StatusCode -eq 200 -and $reply.Content -match '^AWG-PEER-OK 10\.253\.72\.1:') {break}
        } catch {Write-Host "AWG local peer attempt $($i+1) not ready"}
    }
    if (!$reply -or $reply.StatusCode -ne 200 -or $reply.Content -notmatch '^AWG-PEER-OK 10\.253\.72\.1:') {throw 'Encrypted AWG peer payload not confirmed'}
    Write-Host 'Actual installed AWG tunnel driver exchanged TCP payload with isolated obfuscated AWG peer PASS'
} finally {
    if ($owned) {
        Stop-Service -Name $name -Force -ErrorAction SilentlyContinue
        & sc.exe delete $name | Out-Host
    }
    if ($peer -and !$peer.HasExited) {Stop-Process -Id $peer.Id -Force;[void]$peer.WaitForExit(5000)}
    if ($watchdog -and !$watchdog.HasExited) {Stop-Process -Id $watchdog.Id -Force}
    Remove-Item -LiteralPath $dir -Recurse -Force -ErrorAction SilentlyContinue
}
for ($i=0;$i -lt 20;$i++) {
    if (!(Get-Service -Name $name -ErrorAction SilentlyContinue) -and !(Get-NetIPAddress -AddressFamily IPv4 -IPAddress '10.253.72.1' -ErrorAction SilentlyContinue) -and (Snapshot) -eq $before) {break}
    Start-Sleep -Seconds 1
}
if ((Get-Service -Name $name -ErrorAction SilentlyContinue) -or (Get-NetIPAddress -AddressFamily IPv4 -IPAddress '10.253.72.1' -ErrorAction SilentlyContinue) -or (Snapshot) -ne $before) {throw 'AWG fixture restoration failed'}
Write-Host 'AWG fixture service, route and DNS restoration PASS'
