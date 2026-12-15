param([Parameter(Mandatory)][string]$BuildRoot)
$ErrorActionPreference='Stop'
if ($env:GITHUB_ACTIONS -ne 'true' -or $env:RUNNER_ENVIRONMENT -ne 'github-hosted' -or
    $env:RUNNER_OS -ne 'Windows' -or $env:GITHUB_REPOSITORY -ne 'SergPoletaev/AmneziaVPN-Enhanced') {
    throw 'Disposable GitHub-hosted Windows runner only'
}
$admin=[Security.Principal.WindowsPrincipal]::new([Security.Principal.WindowsIdentity]::GetCurrent())
if(!$admin.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)){throw 'Administrative permissions required'}
$service='AmneziaVPN-service'
$report=[ordered]@{
    passed=$false
    service_exe=$null
    service_created=$false
    service_started=$false
    ipc_ready=$false
    service_stopped=$false
    service_pid_before_stop=0
    service_snapshot_after_stop=$null
    scm_events=@()
    application_faults=@()
    unexpected_termination_count=0
    no_unexpected_termination=$false
    process_absent=$false
    split_tunnel_driver_present_before_stop=$false
    split_tunnel_driver_absent=$false
    error=$null
}
$started=Get-Date
$exe=$null
function Get-ServiceRecord {
    Get-CimInstance Win32_Service -Filter "Name='$service'" -ErrorAction SilentlyContinue
}
function Get-Snapshot {
    $r=Get-ServiceRecord
    if(!$r){return $null}
    return [ordered]@{
        state=[string]$r.State
        status=[string]$r.Status
        win32_exit_code=$r.ExitCode
        service_specific_exit_code=$r.ServiceSpecificExitCode
        process_id=$r.ProcessId
        path_name=[string]$r.PathName
    }
}
function Wait-Ipc {
    $deadline=[DateTime]::UtcNow.AddSeconds(30)
    do {
        $pipe=[IO.Pipes.NamedPipeClientStream]::new('.','local:AmneziaVpnIpcInterface',[IO.Pipes.PipeDirection]::InOut)
        try {
            $pipe.Connect(500)
            if($pipe.IsConnected){return $true}
        } catch [TimeoutException] {} catch [IO.IOException] {} finally {$pipe.Dispose()}
        Start-Sleep -Milliseconds 200
    } while([DateTime]::UtcNow -lt $deadline)
    return $false
}
function Get-ScmEvents([datetime]$from,[datetime]$to) {
    $events=@(Get-WinEvent -FilterHashtable @{LogName='System';ProviderName='Service Control Manager';StartTime=$from;EndTime=$to;Id=@(7031,7034,7035,7036)} -MaxEvents 100 -ErrorAction SilentlyContinue |
        Where-Object {$_.Message -match [regex]::Escape($service)})
    return @($events | ForEach-Object {
        [ordered]@{time_utc=$_.TimeCreated.ToUniversalTime().ToString('o');id=$_.Id;record_id=$_.RecordId;message=$_.Message;xml=$_.ToXml()}
    })
}
try {
    if(Get-Service -Name $service -ErrorAction SilentlyContinue){throw 'Unexpected pre-existing AmneziaVPN-service'}
    if(Get-Service -Name 'AmneziaWGTunnel$AmneziaVPN' -ErrorAction SilentlyContinue){throw 'Unexpected pre-existing AWG tunnel service'}
    $root=(Resolve-Path -LiteralPath $BuildRoot).Path
    $installedExe=Join-Path $root 'AmneziaVPN-service.exe'
    if(Test-Path -LiteralPath $installedExe){
        $exe=Get-Item -LiteralPath $installedExe
    } else {
        $matches=@(Get-ChildItem -LiteralPath $root -Filter 'AmneziaVPN-service.exe' -File -Recurse -ErrorAction Stop |
            Where-Object {$_.DirectoryName.EndsWith([IO.Path]::Combine('service','server','Release'),[StringComparison]::OrdinalIgnoreCase)})
        if($matches.Count -ne 1){throw "Expected one installed bin or Release service binary, found $($matches.Count)"}
        $exe=$matches[0]
    }
    $report.service_exe=$exe.FullName
    $bin='"'+$exe.FullName+'"'
    $create=@(& sc.exe create $service 'binPath=' $bin 'start=' 'demand' 'obj=' 'LocalSystem' 'depend=' 'BFE/nsi' 2>&1)
    if($LASTEXITCODE -ne 0){throw "sc create failed: $($create -join ' ')"}
    $report.service_created=$true
    Start-Service -Name $service
    (Get-Service -Name $service).WaitForStatus('Running',[TimeSpan]::FromSeconds(45))
    $report.service_started=$true
    $report.ipc_ready=Wait-Ipc
    if(!$report.ipc_ready){throw 'Service did not publish its IPC pipe within 30 seconds'}
    $null=& sc.exe query 'AmneziaVPNSplitTunnel' 2>&1
    $report.split_tunnel_driver_present_before_stop=($LASTEXITCODE -eq 0)
    $beforeStop=Get-ServiceRecord
    $report.service_pid_before_stop=[int]$beforeStop.ProcessId
    if($report.service_pid_before_stop -le 0){throw 'SCM did not expose a live service PID before STOP'}
    $stopStart=Get-Date
    $stopOutput=@(& sc.exe stop $service 2>&1)
    if($LASTEXITCODE -ne 0){throw "sc stop failed: $($stopOutput -join ' ')"}
    (Get-Service -Name $service).WaitForStatus('Stopped',[TimeSpan]::FromSeconds(45))
    $stopEnd=Get-Date
    $report.service_stopped=$true
    $report.service_snapshot_after_stop=Get-Snapshot
    $report.scm_events=@(Get-ScmEvents ($stopStart.AddSeconds(-2)) ($stopEnd.AddSeconds(3)))
    $bad=@($report.scm_events|Where-Object {$_.id -in @(7031,7034)})
    $report.unexpected_termination_count=$bad.Count
    $report.no_unexpected_termination=($bad.Count -eq 0)
    $processDeadline=[DateTime]::UtcNow.AddSeconds(15)
    do {
        $processRecord=Get-CimInstance Win32_Process -Filter "ProcessId=$($report.service_pid_before_stop)" -ErrorAction SilentlyContinue
        if(!$processRecord -or $processRecord.ExecutablePath -ne $exe.FullName){break}
        Start-Sleep -Milliseconds 250
    } while([DateTime]::UtcNow -lt $processDeadline)
    $processRecord=Get-CimInstance Win32_Process -Filter "ProcessId=$($report.service_pid_before_stop)" -ErrorAction SilentlyContinue
    $report.process_absent=(!$processRecord -or $processRecord.ExecutablePath -ne $exe.FullName)
    $driverDeadline=[DateTime]::UtcNow.AddSeconds(12)
    do {
        $null=& sc.exe query 'AmneziaVPNSplitTunnel' 2>&1
        $driverQueryCode=$LASTEXITCODE
        if($driverQueryCode -eq 1060){break}
        Start-Sleep -Milliseconds 250
    } while([DateTime]::UtcNow -lt $driverDeadline)
    $report.split_tunnel_driver_absent=($driverQueryCode -eq 1060)
    $app=@(Get-WinEvent -FilterHashtable @{LogName='Application';StartTime=$started;Id=@(1000,1001,1026)} -MaxEvents 100 -ErrorAction SilentlyContinue |
        Where-Object {$_.Message -match 'AmneziaVPN-service\.exe'} |
        ForEach-Object {[ordered]@{time_utc=$_.TimeCreated.ToUniversalTime().ToString('o');id=$_.Id;provider=$_.ProviderName;message=$_.Message;xml=$_.ToXml()}})
    $report.application_faults=$app
    if($report.service_snapshot_after_stop.win32_exit_code -ne 0 -or $report.service_snapshot_after_stop.service_specific_exit_code -ne 0){throw 'SCM reported a nonzero service exit code'}
    if(!$report.process_absent){throw 'Service process still exists after STOP'}
    if(!$report.no_unexpected_termination){throw 'SCM recorded an unexpected service termination (7031/7034)'}
    if($app.Count){throw 'Windows Application Error / WER recorded a service fault'}
    if($report.split_tunnel_driver_present_before_stop -and !$report.split_tunnel_driver_absent){throw 'Split-tunnel driver service remained after daemon teardown'}
    $report.passed=$true
} catch {
    $report.error=$_.Exception.Message
    throw
} finally {
    try {
        $record=Get-ServiceRecord
        if($record -and $record.State -ne 'Stopped'){
            Stop-Service -Name $service -Force -ErrorAction SilentlyContinue
            $svc=Get-Service -Name $service -ErrorAction SilentlyContinue
            if($svc){$svc.WaitForStatus('Stopped',[TimeSpan]::FromSeconds(20))}
        }
        if(Get-Service -Name $service -ErrorAction SilentlyContinue){
            & sc.exe delete $service | Out-Host
        }
    } catch {Write-Warning "Service fixture cleanup: $($_.Exception.Message)"}
    try {
        $report.final_service_snapshot=Get-Snapshot
        $report.final_scm_events=@(Get-ScmEvents $started (Get-Date))
        $report.finished_utc=[DateTime]::UtcNow.ToString('o')
        $path=Join-Path $env:RUNNER_TEMP 'vopren-service-shutdown-report.json'
        $report|ConvertTo-Json -Depth 8|Set-Content -LiteralPath $path -Encoding utf8
        Write-Host "Service shutdown evidence: $path"
        $report|ConvertTo-Json -Depth 8|Out-Host
    } catch {Write-Warning "Evidence capture failed: $($_.Exception.Message)"}
}
if(!$report.passed){throw 'Windows service shutdown regression did not pass'}
Write-Host 'Windows service graceful STOP, zero exit codes, no 7031/7034, and no process residue PASS'
