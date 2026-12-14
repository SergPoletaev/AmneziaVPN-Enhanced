param([Parameter(Mandatory)][string]$ServiceExe,
      [Parameter(Mandatory)][string]$PeerExe,
      [Parameter(Mandatory)][string]$Evidence,
      [string]$OverlayProbe='')
$ErrorActionPreference='Stop'
if ($env:GITHUB_ACTIONS -ne 'true' -or $env:RUNNER_ENVIRONMENT -ne 'github-hosted' -or
    $env:RUNNER_OS -ne 'Windows' -or $env:GITHUB_REPOSITORY -ne 'SergPoletaev/AmneziaVPN-Enhanced') {throw 'Disposable hosted Windows runner only'}
$ServiceExe=(Resolve-Path -LiteralPath $ServiceExe).Path
$PeerExe=(Resolve-Path -LiteralPath $PeerExe).Path
$installed=@((Join-Path $env:ProgramFiles 'AmneziaVPN\AmneziaVPN-service.exe'),(Join-Path $env:ProgramFiles 'VoPreN\AmneziaVPN-service.exe'))
if ($ServiceExe -notin $installed) {throw 'Unexpected service executable'}
$name='AmneziaWGTunnel$AmneziaVPN'
if ((Get-Service -Name $name -ErrorAction SilentlyContinue) -or (Get-NetAdapter -Name AmneziaVPN -IncludeHidden -ErrorAction SilentlyContinue)) {throw 'Existing tunnel; refusing fixture'}
if (Get-NetIPAddress -AddressFamily IPv4 | Where-Object {$_.IPAddress -like '10.253.72.*'}) {throw 'Fixture network already in use'}
if (Get-NetRoute -AddressFamily IPv4 | Where-Object DestinationPrefix -in @('10.253.72.0/30','10.253.72.2/32')) {throw 'Fixture route already in use'}
function Snapshot {
    $routes=@(Get-NetRoute -AddressFamily IPv4 -PolicyStore ActiveStore | Where-Object DestinationPrefix -in @('0.0.0.0/0','0.0.0.0/1','128.0.0.0/1','10.253.72.0/30','10.253.72.2/32','198.18.0.0/15','169.254.254.2/32') | ForEach-Object {"$($_.DestinationPrefix)|$($_.InterfaceIndex)|$($_.NextHop)|$($_.RouteMetric)"} | Sort-Object)
    $dns=@(Get-DnsClientServerAddress -AddressFamily IPv4 | Where-Object {$_.ServerAddresses.Count -gt 0} | ForEach-Object {"$($_.InterfaceIndex)|$($_.ServerAddresses -join ',')"} | Sort-Object)
    return (@($routes)+@($dns)) -join ';'
}
# Native SCM exit codes distinguish absent service (1060) from access
# denied (5). Do not mistake a failed PowerShell ServiceController open
# for proof that the service is gone.
function Invoke-FixtureSc([string]$Operation) {
    $output = @(& "$env:SystemRoot\System32\sc.exe" $Operation $name 2>&1)
    $code = $LASTEXITCODE
    Write-Host "AWG SCM $Operation exit=$code"
    $output | ForEach-Object { Write-Host $_ }
    return [int]$code
}
function Remove-OwnedFixtureService {
    $query=Invoke-FixtureSc 'query'
    if ($query -eq 1060) {return}
    if ($query -ne 0 -and $query -ne 1072) {throw "AWG SCM query failed: $query"}
    if ($query -eq 0) {
        $stop=Invoke-FixtureSc 'stop'
        if ($stop -notin @(0,1060,1062,1072)) {throw "AWG SCM stop failed: $stop"}
        if ($stop -ne 1060) {
            $delete=Invoke-FixtureSc 'delete'
            if ($delete -notin @(0,1060,1072)) {throw "AWG SCM delete failed: $delete"}
        }
    }
    for ($n=0;$n -lt 30;$n++) {
        $query=Invoke-FixtureSc 'query'
        if ($query -eq 1060) {return}
        if ($query -notin @(0,1072)) {throw "AWG SCM cleanup query failed: $query"}
        Start-Sleep -Seconds 1
    }
    throw 'AWG fixture service still registered after cleanup'
}
if ((Invoke-FixtureSc 'query') -ne 1060) {throw 'Fixture service absence not established'}
$before=Snapshot
$direct=$null
$directServer=$null
$overlayError=$null
$fixtureError=$null
$oldPath=$env:PATH
if ($OverlayProbe) {
    $OverlayProbe=(Resolve-Path -LiteralPath $OverlayProbe).Path
    $python=(Get-Command python.exe -ErrorAction Stop).Source
    $worker=(Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '../awg-overlay/overlay_io.py')).Path
    $route=Get-NetRoute -AddressFamily IPv4 -DestinationPrefix '0.0.0.0/0' | Where-Object NextHop -ne '0.0.0.0' | Sort-Object RouteMetric | Select-Object -First 1
    if (!$route) {throw 'No direct IPv4 route'}
    $direct=Get-NetIPAddress -InterfaceIndex $route.InterfaceIndex -AddressFamily IPv4 | Where-Object {$_.AddressState -eq 'Preferred' -and $_.IPAddress -notlike '169.254.*'} | Select-Object -First 1
    if (!$direct -or $direct.InterfaceAlias.Contains('"')) {throw 'No usable direct fixture interface'}
    if (Get-NetAdapter -Name AmneziaDomains -IncludeHidden -ErrorAction SilentlyContinue) {throw 'Existing domain overlay'}
    if (Get-NetRoute -AddressFamily IPv4 | Where-Object DestinationPrefix -in @('198.18.0.0/15','169.254.254.2/32')) {throw 'Existing synthetic route'}
}
$baselineServicePids=@(Get-Process -Name 'AmneziaVPN-service' -ErrorAction SilentlyContinue | ForEach-Object Id)
$fixtureProcess=$null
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
    if (!$cfg.StartsWith('[Interface]') -or $cfg.Contains('"') -or $cfg -notmatch '(?m)^Endpoint = 127\.0\.0\.1:([0-9]{1,5})$') {throw 'Unexpected fixture config'}
    $port=[int]$Matches[1]
    if ($port -lt 1 -or $port -gt 65535) {throw 'Invalid dynamic UDP port'}
    if (!(Get-NetUDPEndpoint -LocalPort $port -ErrorAction SilentlyContinue | Where-Object OwningProcess -eq $peer.Id)) {throw 'UDP endpoint not owned by fixture process'}
    # Same executable and tunneldaemon invocation used by upstream.
    # Only the fixture subnet is installed, never default routes or DNS.
    $command='"'+$ServiceExe+'" tunneldaemon "'+$cfg+'"'
    $null=New-Service -Name $name -BinaryPathName $command -StartupType Manual -DisplayName 'VoPreN disposable AWG fixture'
    $owned=$true
    $cfg=$null;$command=$null
    $watchdogCode='Start-Sleep -Seconds 300; sc.exe stop ''AmneziaWGTunnel$AmneziaVPN'' | Out-Null; sc.exe delete ''AmneziaWGTunnel$AmneziaVPN'' | Out-Null'
    $encoded=[Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($watchdogCode))
    $watchdog=Start-Process -FilePath "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe" -ArgumentList "-NoProfile -NonInteractive -EncodedCommand $encoded" -PassThru
    & sc.exe sidtype $name unrestricted | Out-Host
    if ($LASTEXITCODE -ne 0) {throw 'Tunnel service SID setup failed'}
    Start-Service -Name $name
    (Get-Service -Name $name).WaitForStatus('Running',[TimeSpan]::FromSeconds(30))
    # Capture the SCM-owned process before deleting the service. Registration
    # absence and adapter restoration alone do not prove process exit.
    $queryEx=@(& "$env:SystemRoot\System32\sc.exe" queryex $name 2>&1)
    $queryCode=$LASTEXITCODE
    $pidMatch=[regex]::Match(($queryEx -join "`n"),'(?m)^\s*PID\s*:\s*(\d+)\s*$')
    if ($queryCode -ne 0 -or !$pidMatch.Success) {throw 'Cannot establish fixture SCM process identity'}
    $fixturePid=[int]$pidMatch.Groups[1].Value
    if ($fixturePid -le 0 -or $fixturePid -in $baselineServicePids) {throw 'Invalid fixture process identity'}
    $fixtureProcess=Get-Process -Id $fixturePid -ErrorAction Stop
    if ($fixtureProcess.ProcessName -ne 'AmneziaVPN-service') {throw 'Unexpected fixture process image'}
    Write-Host "AWG fixture SCM PID=$fixturePid"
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
    if ($OverlayProbe) {
        $ready=Join-Path $dir 'direct-ready.json'
        $directServer=Start-Process -FilePath $python -ArgumentList @('-I','-u',('"'+$worker+'"'),'serve',$direct.IPAddress,('"'+$ready+'"')) -PassThru -RedirectStandardOutput (Join-Path $Evidence 'overlay-direct.stdout.txt') -RedirectStandardError (Join-Path $Evidence 'overlay-direct.stderr.txt')
        for ($i=0;$i -lt 50 -and !(Test-Path -LiteralPath $ready);$i++) {
            if ($directServer.HasExited) {throw 'Direct marker exited before readiness'}
            Start-Sleep -Milliseconds 100
        }
        if (!(Test-Path -LiteralPath $ready)) {throw 'Direct marker not ready'}
        $dnsPort=[int](Get-Content -Raw -LiteralPath $ready | ConvertFrom-Json).dns_port
        if (!(Get-NetUDPEndpoint -LocalPort $dnsPort -ErrorAction SilentlyContinue | Where-Object OwningProcess -eq $directServer.Id)) {throw 'Direct DNS endpoint not owned by fixture'}
        $env:PATH="$(Split-Path -Parent $ServiceExe);$oldPath"
        $args=@(('"'+$python+'"'),('"'+$worker+'"'),('"'+$direct.InterfaceAlias+'"'),$direct.IPAddress,"$dnsPort")
        $overlay=Start-Process -FilePath $OverlayProbe -ArgumentList $args -PassThru -RedirectStandardOutput (Join-Path $Evidence 'overlay-probe.stdout.txt') -RedirectStandardError (Join-Path $Evidence 'overlay-probe.stderr.txt')
        # The final A/B suite adds four complete installed-overlay cycles.
        # Keep the old deadline for ordinary runs, extend only the full trial.
        $overlayDeadline=if($env:VOPREN_FINAL_ROUTING_TRIAL -eq '1'){480000}else{180000}
        if (!$overlay.WaitForExit($overlayDeadline)) {
            $overlay.Kill($true)
            [void]$overlay.WaitForExit(5000)
            throw 'AWG overlay probe deadline'
        }
        if ($overlay.ExitCode -ne 0) {throw "AWG overlay probe exit $($overlay.ExitCode)"}
        # The underlying encrypted transport must still work after overlay recovery.
        $afterOverlay=Invoke-WebRequest -Uri 'http://10.253.72.2:18080/awg-proof' -TimeoutSec 5 -NoProxy
        if ($afterOverlay.StatusCode -ne 200 -or $afterOverlay.Content -notmatch '^AWG-PEER-OK 10\.253\.72\.1:') {throw 'AWG transport failed after overlay recovery'}
        Write-Host 'Actual installed AWG/Xray overlay passed both split modes, owner expiry and reconnect; AWG transport preserved'
    }
} catch {
    $fixtureError=$_.Exception.Message
    Write-Warning $fixtureError
} finally {
    $cleanupError=$null
    $env:PATH=$oldPath
    if ($directServer -and !$directServer.HasExited) {$directServer.Kill($true);[void]$directServer.WaitForExit(5000)}
    if ($OverlayProbe) {
        # An abandoned IPC owner expires after 30 s. Require restoration
        # before removing the encrypted transport underneath the overlay.
        for ($i=0;$i -lt 40;$i++) {
            if (!(Get-NetAdapter -Name AmneziaDomains -IncludeHidden -ErrorAction SilentlyContinue)) {break}
            Start-Sleep -Seconds 1
        }
        if (Get-NetAdapter -Name AmneziaDomains -IncludeHidden -ErrorAction SilentlyContinue) {$cleanupError='Domain overlay adapter remains'}
        foreach ($file in @('overlay-probe.stdout.txt','overlay-probe.stderr.txt','overlay-direct.stderr.txt')) {
            $log=Join-Path $Evidence $file
            if (Test-Path -LiteralPath $log) {Get-Content -LiteralPath $log | Out-Host}
        }
    }
    if ($owned) {
        try {
            Remove-OwnedFixtureService
            if ($fixtureProcess -and !$fixtureProcess.WaitForExit(30000)) {
                throw "AWG fixture process did not exit after SCM removal: PID $($fixtureProcess.Id)"
            }
            if ($fixtureProcess) {Write-Host "AWG fixture process exited: PID $($fixtureProcess.Id)"}
        }
        catch {$cleanupError=$_.Exception.Message;Write-Warning $cleanupError}
    }
    if ($peer -and !$peer.HasExited) {Stop-Process -Id $peer.Id -Force;[void]$peer.WaitForExit(5000)}
    foreach ($file in @('awg-peer.stdout.txt','awg-peer.stderr.txt')) {
        $log=Join-Path $Evidence $file
        if (Test-Path -LiteralPath $log) {Get-Content -LiteralPath $log -Tail 20 | Out-Host}
    }
    # Retain emergency stop if normal SCM cleanup could not be confirmed.
    if (!$cleanupError -and $watchdog -and !$watchdog.HasExited) {Stop-Process -Id $watchdog.Id -Force}
    Remove-Item -LiteralPath $dir -Recurse -Force -ErrorAction SilentlyContinue
    if ($cleanupError) {throw $cleanupError}
}
for ($i=0;$i -lt 20;$i++) {
    if (!(Get-Service -Name $name -ErrorAction SilentlyContinue) -and !(Get-NetIPAddress -AddressFamily IPv4 -IPAddress '10.253.72.1' -ErrorAction SilentlyContinue) -and (Snapshot) -eq $before) {break}
    Start-Sleep -Seconds 1
}
if ((Invoke-FixtureSc 'query') -ne 1060 -or (Get-NetIPAddress -AddressFamily IPv4 -IPAddress '10.253.72.1' -ErrorAction SilentlyContinue) -or (Snapshot) -ne $before) {throw 'AWG fixture restoration failed'}
$unexpected=@(Get-Process -Name 'AmneziaVPN-service' -ErrorAction SilentlyContinue | Where-Object {$_.Id -notin $baselineServicePids})
if ($unexpected.Count) {throw "Unexpected service process after AWG fixture: $($unexpected.Id -join ',')"}
Write-Host 'AWG fixture service, route, DNS and process restoration PASS'
if ($fixtureError) {throw $fixtureError}
