param([Parameter(Mandatory)][string]$PeerExe,[Parameter(Mandatory)][string]$ServiceExe,[Parameter(Mandatory)][string]$Evidence)
$ErrorActionPreference='Stop'
if($env:GITHUB_ACTIONS -ne 'true' -or $env:RUNNER_ENVIRONMENT -ne 'github-hosted' -or $env:RUNNER_OS -ne 'Windows' -or $env:GITHUB_REPOSITORY -ne 'SergPoletaev/AmneziaVPN-Enhanced'){throw 'Disposable hosted runner only'}
$expected=Join-Path $env:ProgramFiles 'VoPreN\AmneziaVPN-service.exe'
$daemonPid=0
function Get-InstalledDaemonPid {
    # Read-only SCM identity query. Avoid the WMI startup timeout.
    $query=@(& sc.exe queryex 'AmneziaVPN-service' 2>&1)
    $code=$LASTEXITCODE
    $joined=$query -join [Environment]::NewLine
    $match=[regex]::Match($joined,'(?m)^\s*PID\s*:\s*(\d+)\s*$')
    if($code -ne 0 -or !$match.Success -or $joined -notmatch '(?m)^\s*STATE\s*:\s*4\s'){throw 'Installed daemon not running'}
    $id=[int]$match.Groups[1].Value
    if($id -le 0){throw 'Invalid daemon PID'}
    $process=Get-Process -Id $id -ErrorAction Stop
    try{
        if($ServiceExe -ne $expected -or $process.Path -ne $expected -or $process.HasExited){throw 'Unexpected installed VoPreN daemon'}
        return $id
    }finally{$process.Dispose()}
}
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
$dir=$null
$report=[ordered]@{schema=4;passed=$false;cycles=@();attempts=@();baseline_restored=$false;error=$null;failure_stage='entry';error_type=$null;error_id=$null;script_line=$null}
$peer=$null;$pipe=$null;$writer=$null;$reader=$null;$failure=$null;$active=$false;$pending=$null;$attempt=$null;$watchActivation=$null;$httpTask=$null;$http=$null
try{
    $report.failure_stage='installed daemon identity'
    $daemonPid=Get-InstalledDaemonPid
    $report.failure_stage='initial idle verification'
    Assert-Idle
    $report.failure_stage='initial network snapshot'
    $baseline=Snapshot
    $report.failure_stage='local peer creation'
    $dir=Join-Path $env:RUNNER_TEMP ('vopren-daemon-cycle-'+[guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory $dir|Out-Null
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
        $report.failure_stage="cycle $cycle idle verification"
        Assert-Idle
        $report.failure_stage="cycle $cycle daemon status"
        $pipe=[IO.Pipes.NamedPipeClientStream]::new('.','amneziavpn',[IO.Pipes.PipeDirection]::InOut)
        $pipe.Connect(5000)
        $writer=[IO.StreamWriter]::new($pipe,[Text.UTF8Encoding]::new($false),4096,$true)
        $reader=[IO.StreamReader]::new($pipe,[Text.UTF8Encoding]::new($false),$false,4096,$true)
        Send-Message $writer @{type='status'}
        $status=Read-Message $reader 5000
        if($status.type -ne 'status' -or $status.connected -ne $false){throw 'Initial daemon state not idle'}
        $active=$true
        $attempt=[ordered]@{cycle=$cycle;events=@();observations=@();address_ready=$false;route_ready=$false;payload_attempts=0;payload=$false;process_exit_ms=$null;error=$null}
        $report.attempts+= $attempt
        Send-Message $writer $activation
        $ok=$false;$connected=$false
        $watchActivation=[Diagnostics.Stopwatch]::StartNew()
        $report.failure_stage='activation'
        $pending=$reader.ReadLineAsync()
        $tunnelProcess=$null
        $lastObservation=-5000
        $lastAddress=$false
        $httpTask=$null
        $handler=[Net.Http.HttpClientHandler]::new()
        $handler.UseProxy=$false
        $handler.AllowAutoRedirect=$false
        $http=[Net.Http.HttpClient]::new($handler)
        $http.Timeout=[TimeSpan]::FromSeconds(2)
        # Do not poll the Windows CIM/NetTCPIP providers during activation.
        # In the preceding run one observation consumed the entire budget.
        # Poll the existing pipe and local address table independently.
        while($watchActivation.ElapsedMilliseconds -lt 60000){
            if($pending -and $pending.IsCompleted){
                $line=$pending.GetAwaiter().GetResult()
                $pending=$null
                if(!$line){throw 'Daemon pipe closed during activation'}
                $event=$line|ConvertFrom-Json
                $attempt.events+=@{type=[string]$event.type;errorCode=$event.errorCode;elapsed_ms=$watchActivation.ElapsedMilliseconds}
                if($event.type -in @('backendFailure','disconnected')){throw "Daemon activation rejected: $($event.type)"}
                if($event.type -eq 'connected'){$connected=$true}
                else{$pending=$reader.ReadLineAsync()}
            }
            if($peer.HasExited){throw 'Local peer exited during activation'}
            $daemonProcess=Get-Process -Id $daemonPid -ErrorAction SilentlyContinue
            try{
                if(!$daemonProcess -or $daemonProcess.HasExited){throw 'Original daemon process exited during activation'}
            }finally{if($daemonProcess){$daemonProcess.Dispose()}}
            $iface=$null
            foreach($nic in [Net.NetworkInformation.NetworkInterface]::GetAllNetworkInterfaces()){
                if($nic.Name -ne 'AmneziaVPN' -or $nic.OperationalStatus -ne [Net.NetworkInformation.OperationalStatus]::Up){continue}
                foreach($ip in $nic.GetIPProperties().UnicastAddresses){
                    if($ip.Address.ToString() -eq '10.253.72.1' -and $ip.DuplicateAddressDetectionState -eq [Net.NetworkInformation.DuplicateAddressDetectionState]::Preferred){$iface=$nic;break}
                }
                if($iface){break}
            }
            $attempt.address_ready=[bool]$iface
            if($watchActivation.ElapsedMilliseconds-$lastObservation -ge 3000 -or $attempt.address_ready -ne $lastAddress){
                $lastObservation=$watchActivation.ElapsedMilliseconds
                $lastAddress=$attempt.address_ready
                $attempt.observations+=@{elapsed_ms=$lastObservation;daemon_pid=$daemonPid;address_ready=$attempt.address_ready;connected_event=$connected;peer_alive=$true;http_pending=[bool]$httpTask}
            }
            # The fixture peer can only be reached over the local tunnel.
            # Validate the selected route before any HTTP request, but
            # defer the potentially slow provider call until the interface
            # exists. Record the query's actual duration independently.
            if($iface -and !$attempt.route_ready){
                $report.failure_stage='route verification'
                $routeWatch=[Diagnostics.Stopwatch]::StartNew()
                $route=Find-NetRoute -RemoteIPAddress '10.253.72.2' -ErrorAction SilentlyContinue|Where-Object {$_.PSObject.Properties.Name -contains 'DestinationPrefix'}|Select-Object -First 1
                $attempt.route_query_ms=$routeWatch.ElapsedMilliseconds
                $index=$iface.GetIPProperties().GetIPv4Properties().Index
                $attempt.route_ready=([bool]$route -and $route.InterfaceIndex -eq $index)
                $report.failure_stage='activation'
            }
            if($httpTask -and $httpTask.IsCompleted){
                try{
                    $body=$httpTask.GetAwaiter().GetResult()
                    if($body -match '^AWG-PEER-OK 10\.253\.72\.1:'){$ok=$true;$attempt.payload=$true}
                }catch{$attempt.error=$_.Exception.GetType().Name}
                $httpTask=$null
            }
            if(!$ok -and !$httpTask -and $attempt.route_ready -and $iface){
                $attempt.payload_attempts++
                $httpTask=$http.GetStringAsync('http://10.253.72.2:18080/awg-proof')
            }
            if($ok -and $connected -and $iface){break}
            Start-Sleep -Milliseconds 150
        }
        $attempt.activation_elapsed_ms=$watchActivation.ElapsedMilliseconds
        $attempt.connected_event=$connected
        $http.Dispose();$http=$null;$httpTask=$null
        if(!$ok -or !$connected -or !$attempt.address_ready -or !$attempt.route_ready){throw 'Daemon AWG activation/data proof incomplete; see attempts'}
        # Query SCM once, after the independent data and handshake gates.
        # Do not let WMI polling starve or conceal the handshake evidence.
        $report.failure_stage='tunnel process identity'
        $query=@(& sc.exe queryex $name 2>&1)
        $queryCode=$LASTEXITCODE
        $match=[regex]::Match(($query -join "`n"),'(?m)^\s*PID\s*:\s*(\d+)\s*$')
        if($queryCode -ne 0 -or !$match.Success){throw 'Cannot establish tunnel SCM process identity'}
        $tunnelProcess=Get-Process -Id ([int]$match.Groups[1].Value) -ErrorAction Stop
        if($tunnelProcess.Id -eq $daemonPid -or $tunnelProcess.Path -ne $ServiceExe){throw 'Unexpected tunnel process identity'}
        $attempt.tunnel_pid=$tunnelProcess.Id
        $report.failure_stage='deactivation'
        $attempt.error=$null
        $watch=[Diagnostics.Stopwatch]::StartNew()
        Send-Message $writer @{type='deactivate'}
        $null=Wait-Event $reader 'disconnected'
        $active=$false
        Assert-Idle
        $exitWatch=[Diagnostics.Stopwatch]::StartNew()
        if(!$tunnelProcess.WaitForExit(5000)){throw 'Previous tunnel process remains after disconnect acknowledgement'}
        $attempt.process_exit_ms=$exitWatch.ElapsedMilliseconds
        $tunnelProcess.Dispose()
        if((Snapshot) -ne $baseline){throw 'Route/DNS baseline not restored'}
        $report.cycles+=@{cycle=$cycle;encrypted_payload=$true;disconnect_ms=$watch.ElapsedMilliseconds;scm_absent_at_ack=$true;baseline_restored=$true}
        $report|ConvertTo-Json -Depth 8|Set-Content (Join-Path $Evidence 'awg-daemon-reconnect.json') -Encoding utf8
        $writer.Dispose();$reader.Dispose();$pipe.Dispose()
        $writer=$null;$reader=$null;$pipe=$null
    }
    $report.failure_stage='final restoration'
    $report.baseline_restored=((Snapshot) -eq $baseline)
    $report.passed=($report.cycles.Count -eq 3 -and $report.baseline_restored)
    if(!$report.passed){throw 'Daemon cycle gate failed'}
    $report.failure_stage=$null
}catch{
    $failure=$_.Exception.Message
    $report.error=$failure
    $report.error_type=$_.Exception.GetType().FullName
    $report.error_id=$_.FullyQualifiedErrorId
    $report.script_line=$_.InvocationInfo.ScriptLineNumber
    if($attempt -and $watchActivation){$attempt.failure_elapsed_ms=$watchActivation.ElapsedMilliseconds}
}
finally{
    if($http){$http.Dispose()}
    # Write failed observations before potentially slow cleanup.
    $report|ConvertTo-Json -Depth 8|Set-Content (Join-Path $Evidence 'awg-daemon-reconnect.json') -Encoding utf8
    if($active -and $writer -and $pipe -and $pipe.IsConnected){
        try{
            Send-Message $writer @{type='deactivate'}
            if($pending){
                if(!$pending.Wait(40000)){throw 'Pending daemon event timeout'}
                $line=$pending.GetAwaiter().GetResult()
                $pending=$null
                if(($line|ConvertFrom-Json).type -ne 'disconnected'){$null=Wait-Event $reader 'disconnected'}
            }else{$null=Wait-Event $reader 'disconnected'}
        }catch{Write-Warning 'Fixture daemon cleanup not confirmed'}
    }
    if($writer){$writer.Dispose()};if($reader){$reader.Dispose()};if($pipe){$pipe.Dispose()}
    if($peer){if(!$peer.HasExited){Stop-Process -Id $peer.Id -Force};$peer.Dispose()}
    if($dir -and (Test-Path -LiteralPath $dir)){Remove-Item -LiteralPath $dir -Recurse -Force -ErrorAction SilentlyContinue}
    $report|ConvertTo-Json -Depth 8|Set-Content (Join-Path $Evidence 'awg-daemon-reconnect.json') -Encoding utf8
}
if($failure){throw $failure}
Write-Host 'Three installed daemon AWG connect/data/disconnect cycles; immediate SCM absence and route/DNS restoration PASS'
