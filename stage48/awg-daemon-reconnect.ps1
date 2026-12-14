param([Parameter(Mandatory)][string]$PeerExe,[Parameter(Mandatory)][string]$ServiceExe,[Parameter(Mandatory)][string]$Evidence)
$ErrorActionPreference='Stop'
if($env:GITHUB_ACTIONS -ne 'true' -or $env:RUNNER_ENVIRONMENT -ne 'github-hosted' -or $env:RUNNER_OS -ne 'Windows' -or $env:GITHUB_REPOSITORY -ne 'SergPoletaev/AmneziaVPN-Enhanced'){throw 'Disposable hosted runner only'}
$expected=Join-Path $env:ProgramFiles 'VoPreN\AmneziaVPN-service.exe'
$record=Get-CimInstance Win32_Service -Filter "Name='AmneziaVPN-service'"
if($ServiceExe -ne $expected -or !$record -or $record.PathName.Trim('"') -ne $expected -or $record.State -ne 'Running'){throw 'Not exact installed RC17 service'}
$name='AmneziaWGTunnel$AmneziaVPN'
function Assert-Idle {
    $null=& sc.exe query $name 2>&1
    if($LASTEXITCODE -ne 1060){throw 'Tunnel SCM registration remains'}
    if(Get-NetAdapter -Name AmneziaVPN -IncludeHidden -ErrorAction SilentlyContinue){throw 'Tunnel adapter remains'}
    if(Get-NetIPAddress -IPAddress '10.253.72.1' -ErrorAction SilentlyContinue){throw 'Fixture address remains'}
    if(Get-NetRoute -DestinationPrefix '10.253.72.2/32' -ErrorAction SilentlyContinue){throw 'Fixture route remains'}
}
function Snapshot {
    $r=@(Get-NetRoute -AddressFamily IPv4 -PolicyStore ActiveStore|Where-Object DestinationPrefix -in @('0.0.0.0/0','0.0.0.0/1','128.0.0.0/1','10.253.72.0/30','10.253.72.2/32')|ForEach-Object {"$($_.DestinationPrefix)|$($_.InterfaceIndex)|$($_.NextHop)|$($_.RouteMetric)"}|Sort-Object)
    $d=@(Get-DnsClientServerAddress -AddressFamily IPv4|Where-Object {$_.ServerAddresses.Count -gt 0}|ForEach-Object {"$($_.InterfaceIndex)|$($_.ServerAddresses -join ',')"}|Sort-Object)
    return (@($r)+@($d)) -join ';'
}
function Send-Message($writer,$obj){$writer.WriteLine((ConvertTo-Json -InputObject $obj -Depth 8 -Compress));$writer.Flush()}
function Read-Message($reader,[int]$ms){
    $task=$reader.ReadLineAsync()
    if(!$task.Wait($ms)){throw 'Daemon acknowledgement timeout'}
    if(!$task.Result){throw 'Daemon closed pipe'}
    return $task.Result|ConvertFrom-Json
}
function Wait-Event($reader,[string]$type){
    $watch=[Diagnostics.Stopwatch]::StartNew()
    do{
        $message=Read-Message $reader ([Math]::Max(1,40000-[int]$watch.ElapsedMilliseconds))
        if($message.type -eq 'backendFailure'){throw 'Daemon reported backend failure'}
        if($message.type -eq $type){return $message}
        if($message.type -eq 'disconnected'){throw 'Unexpected disconnect'}
    }while($watch.ElapsedMilliseconds -lt 40000)
    throw 'Expected daemon event missing'
}
Assert-Idle
$baseline=Snapshot
$dir=Join-Path $env:RUNNER_TEMP ('vopren-daemon-cycle-'+[guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory $dir|Out-Null
$report=[ordered]@{schema=1;passed=$false;cycles=@();baseline_restored=$false;error=$null}
$peer=$null;$pipe=$null;$writer=$null;$reader=$null;$failure=$null;$active=$false
try{
    $peer=Start-Process -FilePath $PeerExe -ArgumentList ('"'+$dir+'"') -PassThru -RedirectStandardOutput (Join-Path $dir 'peer.out') -RedirectStandardError (Join-Path $dir 'peer.err')
    $fixture=Join-Path $dir 'fixture.json'
    for($j=0;$j -lt 100 -and !(Test-Path $fixture);$j++){if($peer.HasExited){throw 'Peer exited'};Start-Sleep -Milliseconds 100}
    if(!(Test-Path -LiteralPath $fixture)){throw 'Fixture not ready'}
    $cfg=(Get-Content $fixture -Raw|ConvertFrom-Json).config
    Remove-Item -LiteralPath $fixture -Force
    $values=@{}
    foreach($line in ($cfg -split '\r?\n')){
        if($line -match '^\s*([A-Za-z0-9]+)\s*=\s*(.*?)\s*$'){$values[$Matches[1]]=$Matches[2]}
    }
    if($values.Endpoint -notmatch '^127\.0\.0\.1:(\d+)$'){throw 'Nonlocal fixture refused'}
    $port=[int]$Matches[1]
    if(!(Get-NetUDPEndpoint -LocalPort $port -ErrorAction SilentlyContinue|Where-Object OwningProcess -eq $peer.Id)){throw 'Endpoint not owned'}
    $activation=[ordered]@{type='activate';privateKey=$values.PrivateKey;serverPublicKey=$values.PublicKey;serverPort=$port;deviceIpv4Address='10.253.72.1/30';deviceIpv6Address='fd58:baa6:dead::1';serverIpv4AddrIn='127.0.0.1';serverIpv4Gateway='127.0.0.1';deviceMTU='1380';persistentKeepalive='2';primaryDnsServer='10.253.72.2';allowedIPAddressRanges=@(@{address='10.253.72.2';range=32;isIpv6=$false});excludedAddresses=@('127.0.0.1');vpnDisabledApps=@();allowedDnsServers=@();killSwitchOption='false';domainRoutingEnabled=$false}
    foreach($key in @('Jc','Jmin','Jmax','S1','S2','H1','H2','H3','H4')){$activation[$key]=[string]$values[$key]}
    foreach($cycle in 1..3){
        Assert-Idle
        $pipe=[IO.Pipes.NamedPipeClientStream]::new('.','amneziavpn',[IO.Pipes.PipeDirection]::InOut)
        $pipe.Connect(5000)
        $writer=[IO.StreamWriter]::new($pipe,[Text.UTF8Encoding]::new($false),4096,$true)
        $reader=[IO.StreamReader]::new($pipe,[Text.UTF8Encoding]::new($false),$false,4096,$true)
        Send-Message $writer @{type='status'}
        $status=Read-Message $reader 5000
        if($status.type -ne 'status' -or $status.connected -ne $false){throw 'Initial daemon state not idle'}
        $active=$true
        Send-Message $writer $activation
        $ok=$false
        for($j=0;$j -lt 20;$j++){
            try{
                $reply=Invoke-WebRequest -Uri 'http://10.253.72.2:18080/awg-proof' -TimeoutSec 2 -NoProxy
                if($reply.StatusCode -eq 200 -and $reply.Content -match '^AWG-PEER-OK 10\.253\.72\.1:'){$ok=$true;break}
            }catch{}
            Start-Sleep -Milliseconds 100
        }
        if(!$ok){throw 'Daemon AWG encrypted peer payload missing'}
        $null=Wait-Event $reader 'connected'
        $watch=[Diagnostics.Stopwatch]::StartNew()
        Send-Message $writer @{type='deactivate'}
        $null=Wait-Event $reader 'disconnected'
        $active=$false
        Assert-Idle
        if((Snapshot) -ne $baseline){throw 'Route/DNS baseline not restored'}
        $report.cycles+=@{cycle=$cycle;encrypted_payload=$true;disconnect_ms=$watch.ElapsedMilliseconds;scm_absent_at_ack=$true;baseline_restored=$true}
        $writer.Dispose();$reader.Dispose();$pipe.Dispose()
        $writer=$null;$reader=$null;$pipe=$null
    }
    $report.baseline_restored=((Snapshot) -eq $baseline)
    $report.passed=($report.cycles.Count -eq 3 -and $report.baseline_restored)
    if(!$report.passed){throw 'Daemon cycle gate failed'}
}catch{$failure=$_.Exception.Message;$report.error=$failure}
finally{
    if($active -and $writer -and $pipe -and $pipe.IsConnected){
        try{Send-Message $writer @{type='deactivate'};$null=Wait-Event $reader 'disconnected'}catch{Write-Warning 'Fixture daemon cleanup not confirmed'}
    }
    if($writer){$writer.Dispose()};if($reader){$reader.Dispose()};if($pipe){$pipe.Dispose()}
    if($peer){if(!$peer.HasExited){Stop-Process -Id $peer.Id -Force};$peer.Dispose()}
    Remove-Item -LiteralPath $dir -Recurse -Force -ErrorAction SilentlyContinue
    $report|ConvertTo-Json -Depth 6|Set-Content (Join-Path $Evidence 'awg-daemon-reconnect.json') -Encoding utf8
}
if($failure){throw $failure}
Write-Host 'Three installed daemon AWG connect/data/disconnect cycles; immediate SCM absence and route/DNS restoration PASS'
