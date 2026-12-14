param([Parameter(Mandatory)][string]$ServiceExe,
      [Parameter(Mandatory)][string]$Probe,
      [Parameter(Mandatory)][string]$Evidence,
      [switch]$ExpectNativeDisabled)
$ErrorActionPreference='Stop'
if ($env:GITHUB_ACTIONS -ne 'true' -or $env:RUNNER_ENVIRONMENT -ne 'github-hosted' -or
    $env:RUNNER_OS -ne 'Windows' -or $env:GITHUB_REPOSITORY -ne 'SergPoletaev/AmneziaVPN-Enhanced') {throw 'Disposable runner only'}
$ServiceExe=(Resolve-Path -LiteralPath $ServiceExe).Path
$Probe=(Resolve-Path -LiteralPath $Probe).Path
$Evidence=(Resolve-Path -LiteralPath $Evidence).Path
$python=(Get-Command python.exe -ErrorAction Stop).Source
$dnsWorker=(Resolve-Path -LiteralPath (Join-Path $PSScriptRoot 'dns_probe.py')).Path
# Before mutating network state, validate the exact Python worker and loopback IO.
& $python -I -u $dnsWorker --self-test
if ($LASTEXITCODE -ne 0) {throw 'DNS worker preflight failed'}
$installed=@((Join-Path $env:ProgramFiles 'AmneziaVPN\AmneziaVPN-service.exe'),(Join-Path $env:ProgramFiles 'VoPreN\AmneziaVPN-service.exe'))
if ($ServiceExe -notin $installed) {throw 'Unexpected service path'}
$service='AmneziaVPN-service'
$record=Get-CimInstance Win32_Service -Filter "Name='AmneziaVPN-service'"
if (!$record -or $record.PathName.Trim('"') -ne $ServiceExe -or $record.State -ne 'Running') {throw 'Unexpected installed service state'}
if (Get-NetAdapter -Name VoPreNDomains -IncludeHidden -ErrorAction SilentlyContinue) {throw 'Existing native adapter'}
$store=Join-Path $Evidence 'service-store'
New-Item -ItemType Directory -Path $store | Out-Null
$acl=[Security.AccessControl.DirectorySecurity]::new()
$acl.SetSecurityDescriptorSddlForm('O:BAG:BAD:P(A;OICI;FA;;;SY)(A;OICI;FA;;;BA)')
Set-Acl -LiteralPath $store -AclObject $acl
function Snapshot {
    $routes=@(Get-NetRoute -AddressFamily IPv4 -PolicyStore ActiveStore | Where-Object DestinationPrefix -in @('0.0.0.0/0','0.0.0.0/1','128.0.0.0/1','198.18.0.0/15','169.254.254.2/32','198.19.254.253/32') | ForEach-Object { "$($_.DestinationPrefix)|$($_.InterfaceIndex)|$($_.NextHop)|$($_.RouteMetric)" } | Sort-Object)
    $dns=@(Get-DnsClientServerAddress -AddressFamily IPv4 | Where-Object {$_.ServerAddresses.Count -gt 0} | ForEach-Object {"$($_.InterfaceIndex)|$($_.ServerAddresses -join ',')"} | Sort-Object)
    return (@($routes)+@($dns)) -join ';'
}
$before=Snapshot
$crashMode=$env:VOPREN_TEST_SERVICE_CRASH -eq '1'
$durable=[bool]$env:VOPREN_TEST_FENCE_RECOVERY
if($ExpectNativeDisabled -and (!$durable -or $crashMode)){throw 'Pilot refusal requires scoped fence inspection and no crash activation'}
$portable=$null
if ($env:VOPREN_TEST_PORTABLE_RECOVERY) {$portable=(Resolve-Path -LiteralPath $env:VOPREN_TEST_PORTABLE_RECOVERY).Path; if (!$durable -or !$crashMode) {throw 'Portable recovery requires crash and durable fixture'}}
$recovery=$null
$echo=$null
$echoPort=0
$echoScript=(Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '../../stage38/loopback.py')).Path
if ($durable) {$recovery=(Resolve-Path -LiteralPath $env:VOPREN_TEST_FENCE_RECOVERY).Path}
$crashReport=[ordered]@{requested=$crashMode;active_before_crash=$false;forced_exit=$false;baseline_after_crash=$false;restarted=$false;mappings_recovered=$false;orderly_stop_restored=$false;crash_fail_closed_verified=$false;error=$null}
$crashReport.native_disabled_requested=[bool]$ExpectNativeDisabled
$crashReport.native_disabled_verified=$false
$crashReport.portable_recovery_requested=[bool]$portable
$crashReport.portable_live_owner_refused=$false
$crashReport.portable_abandoned_recovered=$false
$crashReport.portable_idempotent=$false
$proof=Join-Path $Evidence 'service-crash-mappings.json'
$process=$null
$probeProcess=$null
$watchdog=$null
$fixtureError=$null
$oldEnable=$env:VOPREN_RC13_LAB_ENABLE
$oldStore=$env:VOPREN_RC13_LAB_STORE
$oldPath=$env:PATH
function Assert-Fence([int]$expected) {
    if (!$durable) {return}
    $state=@(& $recovery inspect)
    if ($LASTEXITCODE -ne 0 -or ($state -join ' ') -ne "STATE $expected") {throw "Unexpected integrated fence state: $state"}
}
function Assert-Echo([string]$mode) {
    if (!$durable) {return}
    & $python -I -u $echoScript $mode "$echoPort"
    if ($LASTEXITCODE -ne 0) {throw "Integrated fence TCP $mode failed"}
}
# Use the same installed console service and protected store on both boots.
function Start-LabConsole([string]$label) {
    $env:VOPREN_RC13_LAB_ENABLE='1'
    $env:VOPREN_RC13_LAB_STORE=$store
    $env:PATH="$(Split-Path -Parent $ServiceExe);$oldPath"
    try {
        $script:process=Start-Process -FilePath $ServiceExe -ArgumentList 'rc13-lab' -WorkingDirectory (Split-Path -Parent $ServiceExe) -PassThru -RedirectStandardOutput (Join-Path $Evidence "$label.stdout.txt") -RedirectStandardError (Join-Path $Evidence "$label.stderr.txt")
    } finally {
        $env:VOPREN_RC13_LAB_ENABLE=$oldEnable
        $env:VOPREN_RC13_LAB_STORE=$oldStore
    }
    $watchdogCode='Start-Sleep -Seconds 210; $p=Get-Process -Id '+$process.Id+' -ErrorAction SilentlyContinue; if ($p -and $p.Path -eq '''+$ServiceExe.Replace("'","''")+''') {Stop-Process -Id $p.Id -Force}'
    if ($durable) {
        $watchdogCode+='; if ($p -and !$p.HasExited) {[void]$p.WaitForExit(10000)}; & '''+$recovery.Replace("'","''")+''' recover'
    }
    $encoded=[Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($watchdogCode))
    $script:watchdog=Start-Process -FilePath "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe" -ArgumentList "-NoProfile -NonInteractive -EncodedCommand $encoded" -PassThru
    Start-Sleep -Seconds 2
    if ($process.HasExited) {throw "Installed console service exited before IPC probe: $($process.ExitCode)"}
    Write-Host "Installed console service PID=$($process.Id) ($label)"
}
function Stop-LabConsole {
    if ($process -and !$process.HasExited) {
        Stop-Process -Id $process.Id -Force
        if (!$process.WaitForExit(10000)) {throw 'Disposable console fixture did not exit; watchdog retained'}
    }
    if ($watchdog -and !$watchdog.HasExited) {Stop-Process -Id $watchdog.Id -Force}
    $script:process=$null
    $script:watchdog=$null
}
function Invoke-ServiceProbe([string]$label,[string]$mode='') {
    $workerArgs=@(('"' + $python + '"'), ('"' + $dnsWorker + '"'))
    if ($mode) {$workerArgs+=@($mode,('"'+$proof+'"'))}
    $script:probeProcess=Start-Process -FilePath $Probe -ArgumentList $workerArgs -PassThru -RedirectStandardOutput (Join-Path $Evidence "$label.stdout.txt") -RedirectStandardError (Join-Path $Evidence "$label.stderr.txt")
    $budget=if($mode){90000}else{180000}
    if (!$probeProcess.WaitForExit($budget)) {
        $probeProcess.Kill($true)
        [void]$probeProcess.WaitForExit(5000)
        throw "$label exceeded total deadline"
    }
    $probeProcess.Refresh()
    foreach($suffix in @('stdout','stderr')) {
        Get-Content -LiteralPath (Join-Path $Evidence "$label.$suffix.txt") | Out-Host
    }
    if ($probeProcess.ExitCode -ne 0) {throw "$label exit $($probeProcess.ExitCode)"}
}
function Wait-PortableIdle([string]$phase,[int]$seconds) {
    if (!$portable) {return}
    $deadline=[DateTime]::UtcNow.AddSeconds($seconds)
    do {
        $lines=@(& $portable test-idle 2>&1)
        $code=$LASTEXITCODE
        Write-Host "Portable idle $phase exit=$code"
        # Keep full predicate evidence on disk even on a failed job.
        @("phase=$phase exit=$code")+$lines | Add-Content -LiteralPath (Join-Path $Evidence 'portable-idle.txt') -Encoding utf8
        $lines | Out-Host
        if ($code -eq 0) {return}
        if ($code -ne 4) {throw "Portable idle check failed at $phase with $code"}
        Start-Sleep -Milliseconds 500
    } while([DateTime]::UtcNow -lt $deadline)
    throw "Portable recovery safety precondition did not settle at $phase"
}
function Wait-Baseline([int]$seconds) {
    $deadline=[DateTime]::UtcNow.AddSeconds($seconds)
    do {
        if ((Snapshot) -eq $before -and !(Get-NetAdapter -Name VoPreNDomains -IncludeHidden -ErrorAction SilentlyContinue)) {return $true}
        Start-Sleep -Milliseconds 500
    } while([DateTime]::UtcNow -lt $deadline)
    return $false
}
try {
    Stop-Service -Name $service
    (Get-Service $service).WaitForStatus('Stopped',[TimeSpan]::FromSeconds(30))
    if (Get-Process -Name 'AmneziaVPN-service' -ErrorAction SilentlyContinue) {throw 'Previous service remains'}
    if ($portable) {
        # IFW can start the client on a clean install. Close only the exact
        # installed synthetic fixture process, before a native session exists.
        $expectedClient=Join-Path (Split-Path -Parent $ServiceExe) 'AmneziaVPN.exe'
        foreach($client in @(Get-Process -Name AmneziaVPN -ErrorAction SilentlyContinue)){
            if ($client.Path -ne $expectedClient) {throw 'Unexpected client process; no forced cleanup'}
            [void]$client.CloseMainWindow()
            if (!$client.WaitForExit(5000)) {
                Stop-Process -Id $client.Id -Force
                if (!$client.WaitForExit(5000)) {throw 'Fixture client did not exit'}
            }
        }
        Wait-PortableIdle 'before native session' 15
    }
    if ($durable) {
        Assert-Fence 0
        $ready=Join-Path $Evidence 'fence-echo.ready'
        $echo=Start-Process -FilePath $python -ArgumentList @('-I','-u',('"'+$echoScript+'"'),'serve',('"'+$ready+'"')) -PassThru -RedirectStandardOutput (Join-Path $Evidence 'fence-echo.stdout.txt') -RedirectStandardError (Join-Path $Evidence 'fence-echo.stderr.txt')
        for ($i=0;$i -lt 50 -and !(Test-Path -LiteralPath $ready);$i++) {
            if ($echo.HasExited) {throw 'Fence echo exited'}
            Start-Sleep -Milliseconds 100
        }
        if (!(Test-Path -LiteralPath $ready)) {throw 'Fence echo not ready'}
        $echoPort=[int](Get-Content -LiteralPath $ready -Raw)
        Assert-Echo 'ping'
    }
    Start-LabConsole 'service-console'
    if ($ExpectNativeDisabled) {
        Invoke-ServiceProbe 'service-probe' '--native-disabled'
        Assert-Fence 0
        Assert-Echo 'ping'
        if ((Snapshot) -ne $before -or (Get-NetAdapter -Name VoPreNDomains -IncludeHidden -ErrorAction SilentlyContinue)) {throw 'Disabled mode changed network'}
        foreach($name in @('mapping.lock','mapping.jsonl','mapping.owner')){
            if(Test-Path -LiteralPath (Join-Path $store $name)){throw 'Disabled mode created native store'}
        }
        $crashReport.native_disabled_verified=$true
    } elseif ($crashMode) {
        Invoke-ServiceProbe 'service-probe-seed' '--crash-seed'
        if (!(Test-Path -LiteralPath $proof -PathType Leaf) -or !(Get-NetAdapter -Name VoPreNDomains -ErrorAction SilentlyContinue) -or $process.HasExited) {throw 'Active native session not established before crash'}
        if (!(Test-Path -LiteralPath (Join-Path $store 'mapping.lock')) -or !(Test-Path -LiteralPath (Join-Path $store 'mapping.jsonl'))) {throw 'Active store not established before crash'}
        $crashReport.active_before_crash=$true
        Assert-Fence 1
        Assert-Echo 'ping'
        if ($durable) {
            & $recovery recover
            if ($LASTEXITCODE -ne 4) {throw 'Recovery did not refuse live owner'}
        }
        if ($portable) {
            & $portable test-recover
            if ($LASTEXITCODE -ne 4) {throw 'Portable recovery did not refuse active service'}
            $crashReport.portable_live_owner_refused=$true
            Assert-Fence 1
            Assert-Echo 'ping'
        }
        # Intentional abrupt death of only the disposable console process.
        Stop-LabConsole
        $crashReport.forced_exit=$true
        if ($durable) {
            Assert-Fence 1
            Assert-Echo 'deny'
            $crashReport.crash_fail_closed_verified=$true
        }
        $crashReport.baseline_after_crash=Wait-Baseline 30
        if (!$crashReport.baseline_after_crash) {throw 'Network baseline not restored after active service crash'}
        if ($portable) {
            Wait-PortableIdle 'after actual service crash' 20
            Assert-Fence 1
            Assert-Echo 'deny'
            & $portable test-recover
            if ($LASTEXITCODE -ne 0) {throw "Portable abandoned fence recovery failed: $LASTEXITCODE"}
            Assert-Fence 0
            Assert-Echo 'ping'
            $crashReport.portable_abandoned_recovered=$true
            & $portable test-recover
            if ($LASTEXITCODE -ne 0) {throw 'Portable recovery not idempotent'}
            Assert-Fence 0
            $crashReport.portable_idempotent=$true
        }
        Start-LabConsole 'service-console-recovery'
        $crashReport.restarted=$true
        Invoke-ServiceProbe 'service-probe-recovery' '--crash-recover'
        $crashReport.mappings_recovered=$true
    } else {
        Invoke-ServiceProbe 'service-probe'
    }
    if (Test-Path -LiteralPath (Join-Path $store 'mapping.lock')) {throw 'Persistent store still locked'}
    if (!$ExpectNativeDisabled -and !(Test-Path -LiteralPath (Join-Path $store 'mapping.jsonl'))) {throw 'No mapping journal'}
    if ((Snapshot) -ne $before -or (Get-NetAdapter -Name VoPreNDomains -IncludeHidden -ErrorAction SilentlyContinue)) {throw 'Routes or DNS not restored after normal stop'}
    Assert-Fence 0
    Assert-Echo 'ping'
    $crashReport.orderly_stop_restored=$true
    Write-Host 'Service-owned session restored routes and DNS before service process termination'
} catch {
    $fixtureError=$_.Exception.Message
    $crashReport.error=$fixtureError
    Write-Warning $fixtureError
} finally {
    $env:VOPREN_RC13_LAB_ENABLE=$oldEnable
    $env:VOPREN_RC13_LAB_STORE=$oldStore
    $env:PATH=$oldPath
    if ($probeProcess -and !$probeProcess.HasExited) { $probeProcess.Kill($true); [void]$probeProcess.WaitForExit(5000) }
    if ($process -and !$process.HasExited) {
        Stop-Process -Id $process.Id -Force
        if (!$process.WaitForExit(10000)) {throw 'Disposable console fixture did not exit; watchdog retained'}
    }
    if ($watchdog -and !$watchdog.HasExited) {Stop-Process -Id $watchdog.Id -Force}
    if ($durable) {
        & $recovery recover
        if ($LASTEXITCODE -ne 0) {
            $crashReport.error="Scoped recovery failed: $LASTEXITCODE"
            $fixtureError=$crashReport.error
        } else {
            Assert-Fence 0
        }
        if ($echo -and !$echo.HasExited) {Stop-Process -Id $echo.Id -Force;[void]$echo.WaitForExit(5000)}
    }
    $crashReport | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $Evidence 'service-crash-report.json') -Encoding utf8
    foreach ($file in @('service-probe.stdout.txt','service-probe.stderr.txt','service-probe-seed.stdout.txt','service-probe-seed.stderr.txt','service-probe-recovery.stdout.txt','service-probe-recovery.stderr.txt')) {
        $log=Join-Path $Evidence $file
        if (Test-Path -LiteralPath $log) {Get-Content -LiteralPath $log | Out-Host}
    }
    Start-Service -Name $service
    (Get-Service $service).WaitForStatus('Running',[TimeSpan]::FromSeconds(30))
}
$restored=((Snapshot) -eq $before -and !(Get-NetAdapter -Name VoPreNDomains -IncludeHidden -ErrorAction SilentlyContinue))
[ordered]@{network_restored=$restored; fixture_error=$fixtureError; service_running=((Get-Service $service).Status -eq 'Running')} |
    ConvertTo-Json | Set-Content -LiteralPath (Join-Path $Evidence 'service-probe-restoration.json') -Encoding utf8
if (!$restored) {throw "Post-fixture network restoration failed; prior error: $fixtureError"}
Write-Host 'Installed service restarted and network baseline preserved'
if ($fixtureError) {throw $fixtureError}
