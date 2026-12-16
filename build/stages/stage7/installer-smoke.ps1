param(
    [Parameter(Mandatory)][string]$ArtifactDir,
    [Parameter(Mandatory)][string]$EvidenceDir,
    [long]$ExpectedRun = 48696030921,
    [string]$ExpectedCommit = '6bb49b9623b7ec1f85a9a64b0e1267030eed1b6e',
    [long]$ExpectedArtifact = 16479504396,
    [ValidateSet('rc3','rc4','rc5','rc6','rc7','rc8','rc9','rc10','rc11','rc12','rc13','rc14','rc15','rc16','rc17','rc18','rc19')][string]$CandidateVersion = 'rc3',
    [switch]$CleanOnly,
    [switch]$Extended,
    [switch]$LiveRoutes,
    [switch]$NativeTunProbe,
    [string]$NativeServiceProbe = '',
    [string]$AwgPeerProbe = '',
    [string]$AwgOverlayProbe = '',
    [string]$MigrationMarkerToken = ''
)
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
if ($env:GITHUB_ACTIONS -ne 'true' -or $env:RUNNER_ENVIRONMENT -ne 'github-hosted' -or
    $env:RUNNER_OS -ne 'Windows' -or $env:GITHUB_REPOSITORY -ne 'SergPoletaev/VoPreN') {
    throw 'Requires the dedicated GitHub-hosted disposable Windows runner.'
}
$admin = [Security.Principal.WindowsPrincipal]::new([Security.Principal.WindowsIdentity]::GetCurrent())
if (!$admin.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) { throw 'Administrative permissions required' }
$artifact = (Resolve-Path -LiteralPath $ArtifactDir).Path
New-Item -ItemType Directory -Path $EvidenceDir -Force | Out-Null
$evidence = (Resolve-Path -LiteralPath $EvidenceDir).Path
$target = Join-Path $env:ProgramFiles $(if($CandidateVersion -in @('rc17','rc18','rc19')){'VoPreN'}else{'AmneziaVPN'})
$client = Join-Path $target 'AmneziaVPN.exe'
$serviceExe = Join-Path $target 'AmneziaVPN-service.exe'
$maintenance = Join-Path $target 'maintenancetool.exe'
$service = 'AmneziaVPN-service'
$tunnel = 'AmneziaWGTunnel$AmneziaVPN'
$report = [ordered]@{
    extended = [bool]$Extended
    live_routes_requested = [bool]$LiveRoutes
    live_routes_passed = $false
    live_routes_error = $null
    extended_guard = $false
    tunnel_guard = $false
    directory_guard = $false
    directory_guard_detail = $null
    ipc_after_start = $false
    ipc_after_restart = $false
    ipc_absent_after_stop = $false
    ipc_absent_after_uninstall = $false
    synthetic_settings_retained = $false
    candidate_run = $ExpectedRun
    candidate_commit = $ExpectedCommit
    artifact_id = $ExpectedArtifact
    checksum = $false
    existing_service_guard = $false
    clean_only_diagnostic = [bool]$CleanOnly
    guard_script_error = $false
    service_error = $null
    clean_install = $false
    service_start = $false
    service_stop = $false
    service_stop_clean = $false
    service_before_stop = $null
    service_after_stop = $null
    service_stop_events = @()
    service_stop_unexpected_termination = $false
    service_recovery_actions = @()
    service_pid_after_restart = $null
    service_unexpected_termination_count = 0
    service_unexpected_termination_events = @()
    no_unexpected_service_termination_events = $false
    service_restart = $false
    client_process_survived = $false
    uninstall = $false
    no_services_after_uninstall = $false
    no_installed_binaries_after_uninstall = $false
    no_processes_after_uninstall = $false
    settings_residue_present = $null
    settings_residue_details = $null
    tunnel_verified = $false
    premium_verified = $false
    passed = $false
    error = $null
}
function Assert-MigrationMarker([string]$phase) {
    if (!$MigrationMarkerToken) { return }
    $key = 'HKCU:\Software\AmneziaVPN.ORG\AmneziaVPN'
    $value = (Get-ItemProperty -LiteralPath $key -Name 'EnhancedMigrationSyntheticMarker' -ErrorAction SilentlyContinue).EnhancedMigrationSyntheticMarker
    if ($value -cne $MigrationMarkerToken) { throw "Migration marker changed at $phase" }
    Write-Host "Migration marker retained: $phase"
}
function Save-Report {
    $report | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath (Join-Path $evidence 'smoke-report.json') -Encoding utf8
}
function Invoke-Bounded([string]$exe, [string]$arguments, [string]$label, [int]$seconds) {
    $stdout = Join-Path $evidence "$label.stdout.txt"
    $stderr = Join-Path $evidence "$label.stderr.txt"
    $p = Start-Process -FilePath $exe -ArgumentList $arguments -PassThru -RedirectStandardOutput $stdout -RedirectStandardError $stderr
    if (!$p.WaitForExit($seconds * 1000)) {
        & taskkill.exe /PID $p.Id /T /F | Out-Host
        throw "$label timed out after $seconds seconds"
    }
    $p.Refresh()
    Write-Host "$label exit code: $($p.ExitCode)"
    foreach ($path in @($stdout, $stderr)) { Get-Content -LiteralPath $path -Tail 40 | Out-Host }
    return $p.ExitCode
}
function Get-TestService([string]$name) {
    Get-Service -Name $name -ErrorAction SilentlyContinue
}
function Wait-ServiceAbsent([string]$name) {
    for ($i=0; $i -lt 30; $i++) {
        if (!(Get-TestService $name)) { return }
        Start-Sleep -Seconds 1
    }
    throw "Service still exists: $name"
}
function Get-ServiceRecord {
    Get-CimInstance Win32_Service -Filter "Name='AmneziaVPN-service'"
}
function Get-ServiceSnapshot {
    $r = Get-ServiceRecord
    if (!$r) { return $null }
    return [ordered]@{
        state = [string]$r.State
        status = [string]$r.Status
        started = [bool]$r.Started
        win32_exit_code = $r.ExitCode
        service_specific_exit_code = $r.ServiceSpecificExitCode
        process_id = $r.ProcessId
        start_mode = [string]$r.StartMode
        path_name = [string]$r.PathName
    }
}
function Get-ServiceControlEvents([datetime]$Start, [datetime]$End) {
    $events = @(Get-WinEvent -FilterHashtable @{LogName='System';ProviderName='Service Control Manager';StartTime=$Start;EndTime=$End;Id=@(7031,7034,7035,7036,7045)} -MaxEvents 100 -ErrorAction SilentlyContinue |
        Where-Object { $_.Message -match [regex]::Escape($service) })
    return @($events | ForEach-Object {
        [ordered]@{
            time_utc = $_.TimeCreated.ToUniversalTime().ToString('o')
            id = $_.Id
            record_id = $_.RecordId
            level = $_.LevelDisplayName
            message = if ($_.Id -eq 7045) {'Service installation event (command line omitted)'} else {$_.Message}
            xml = if ($_.Id -eq 7045) {$null} else {$_.ToXml()}
        }
    })
}
# The upstream Windows QLocalServer uses local:AmneziaVpnIpcInterface.
# A successful open tests the transport only; no RPC or privileged operation.
function Test-ServicePipe([bool]$Expected) {
    $deadline = [DateTime]::UtcNow.AddSeconds(12)
    do {
        $pipe = [IO.Pipes.NamedPipeClientStream]::new('.', 'local:AmneziaVpnIpcInterface', [IO.Pipes.PipeDirection]::InOut)
        $opened = $false
        try { $pipe.Connect(500); $opened = $pipe.IsConnected }
        catch [TimeoutException] { }
        catch [IO.IOException] { }
        finally { $pipe.Dispose() }
        if ($opened -eq $Expected) { return $true }
        Start-Sleep -Milliseconds 250
    } while ([DateTime]::UtcNow -lt $deadline)
    try {
        $names = @([IO.Directory]::GetFiles('\\.\pipe\') | Where-Object { $_ -match 'amnezia' })
        Write-Host "Amnezia named pipes at failed expectation ($Expected): $($names -join ', ')"
    } catch { Write-Warning "Could not enumerate named pipes: $($_.Exception.GetType().Name)" }
    return $false
}
function Assert-Refused([string]$label) {
    $code = Invoke-Bounded $exe.FullName ('--root "' + $target + '" --accept-licenses --default-answer --auto-answer enhanced.vm=Ok --confirm-command install') $label 90
    $log = (Get-Content -Raw -LiteralPath (Join-Path $evidence "$label.stdout.txt")) + (Get-Content -Raw -LiteralPath (Join-Path $evidence "$label.stderr.txt"))
    if ($code -eq 0 -or $log -notmatch 'ENHANCED_PREFLIGHT_BLOCKED:' -or
        $log -match '(?im)\b(?:perform|undo|backup)\s+(?:AmneziaVPN\s+)?operation[:=]|CreateService SUCCESS|Installation finished!|post_uninstall\.cmd|TypeError|ReferenceError|SyntaxError') {
        throw "$label was not safely refused"
    }
}
$sentinel = $false
$syntheticTestKey = 'HKCU:\Software\AmneziaVPN.ORG\AmneziaVPN'
$syntheticTestKeyCreated = $false
$syntheticTestValueCreated = $false
$testStarted = Get-Date
try {
    Save-Report
    $info = Get-Content -Raw -LiteralPath (Join-Path $artifact 'build-info.json') | ConvertFrom-Json
    if ([long]$info.run_id -ne $ExpectedRun -or $info.integration_commit -ne $report.candidate_commit -or $info.signed -ne $false) {
        throw 'Artifact provenance mismatch'
    }
    if ($CandidateVersion -in @('rc8','rc9','rc10','rc11','rc12','rc13','rc14','rc15','rc16','rc17','rc18','rc19') -and ($info.production_public_profile_configured -ne $true -or $info.premium_verified -ne $false)) { throw 'RC8 profile metadata mismatch' }
     $installerName = if ($info.release_channel -ceq "stable") { "VoPreN_1.0.0_WINDOWS-X64.exe" } elseif ($CandidateVersion -eq "rc19") { "VoPreN_1.0.0-rc19_WINDOWS-X64_PILOT.exe" } elseif ($CandidateVersion -eq "rc18") { "VoPreN_1.0.0-rc18_WINDOWS-X64_PILOT.exe" } elseif ($CandidateVersion -eq "rc17") { "VoPreN_1.0.0-rc17_WINDOWS-X64_PILOT.exe" } elseif ($CandidateVersion -eq "rc16") { "VoPreN_1.0.0-rc16_WINDOWS-X64_PILOT.exe" } elseif ($CandidateVersion -eq "rc15") { "VoPreN_1.0.0-rc15_WINDOWS-X64_PILOT.exe" } elseif ($CandidateVersion -eq "rc14") { "VoPreN_1.0.0-rc14_WINDOWS-X64_VM-ONLY.exe" } elseif ($CandidateVersion -eq "rc13") { "VoPreN_1.0.0-rc13_WINDOWS-X64_VM-ONLY.exe" } elseif ($CandidateVersion -eq "rc12") { "VoPreN_1.0.0-rc12_WINDOWS-X64_VM-ONLY.exe" } elseif ($CandidateVersion -eq "rc11") { "VoPreN_1.0.0-rc11_WINDOWS-X64_VM-ONLY.exe" } elseif ($CandidateVersion -eq "rc10") { "VoPreN_1.0.0-rc10_WINDOWS-X64_VM-ONLY.exe" } elseif ($CandidateVersion -eq "rc9") { "Vopren_1.0.0-rc9_WINDOWS-X64_VM-ONLY.exe" } else { "AmneziaVPN-Enhanced_5.1.1.10-${CandidateVersion}_WINDOWS-X64_VM-ONLY.exe" }
    $exe = Get-Item -LiteralPath (Join-Path $artifact $installerName)
    $hash = (Get-FileHash -LiteralPath $exe.FullName -Algorithm SHA256).Hash.ToLowerInvariant()
    $line = (Get-Content -Raw -LiteralPath (Join-Path $artifact 'SHA256SUMS.txt')).Trim()
    if ($hash -ne $info.installer_sha256 -or $line -ne "$hash  $($exe.Name)") { throw 'Installer SHA256 mismatch' }
    if ($ExpectedRun -le 0 -or $ExpectedArtifact -le 0 -or $ExpectedCommit -notmatch '^[0-9a-f]{40}$') { throw 'Invalid provenance parameters' }
    if($info.release_channel -ceq 'stable'){if($info.release_approved -ne $true -or $info.experimental_native_vless_enabled -ne $false -or $info.operator_install_verified -ne $true -or $info.operator_uninstall_verified -ne $true){throw 'Stable metadata mismatch'}} elseif($CandidateVersion -in @('rc15','rc16','rc17','rc18','rc19') -and ($info.release_channel -cne 'controlled_pilot' -or $info.experimental_native_vless_enabled -ne $false)){throw 'Pilot metadata mismatch'}
    $report.checksum = $true
    $report.installer_sha256 = $hash
    Save-Report

    $x86 = [Environment]::GetEnvironmentVariable('ProgramFiles(x86)')
    if ((Test-Path -LiteralPath $target) -or ($x86 -and (Test-Path -LiteralPath (Join-Path $x86 'AmneziaVPN'))) -or
        (Get-TestService $service) -or (Get-TestService $tunnel) -or
        (Get-Process -Name 'AmneziaVPN','AmneziaVPN-service' -ErrorAction SilentlyContinue)) {
        throw 'Runner is not clean; refusing installation'
    }

    if (!$CleanOnly) {
    # Negative test: dummy service is disabled, never started, and only used on this disposable runner.
    & sc.exe create $service binPath= "$env:SystemRoot\System32\cmd.exe" start= disabled | Out-Host
    if ($LASTEXITCODE -ne 0) { throw 'Could not create sentinel service' }
    $sentinel = $true
    $before = Get-ServiceRecord
    $negative = Invoke-Bounded $exe.FullName ('--root "' + $target + '" --accept-licenses --default-answer --auto-answer enhanced.blocked=Ok --confirm-command install') 'blocked-install' 90
    $after = Get-ServiceRecord
    $negativeLog = (Get-Content -Raw -LiteralPath (Join-Path $evidence 'blocked-install.stdout.txt')) + (Get-Content -Raw -LiteralPath (Join-Path $evidence 'blocked-install.stderr.txt'))
    if (!$after -or $after.PathName -ne $before.PathName -or $after.StartMode -ne 'Disabled' -or
        (Test-Path -LiteralPath $client) -or (Test-Path -LiteralPath $serviceExe) -or
        (Test-Path -LiteralPath $maintenance) -or $negativeLog -notmatch 'ENHANCED_PREFLIGHT_BLOCKED:|enhanced\.blocked|installation blocked|existing installation will not be removed') {
        throw 'Existing-service guard was not conclusively observed'
    }
    $expectedRefusal = ($CandidateVersion -in @('rc5','rc6','rc7','rc8','rc9','rc10','rc11','rc12','rc13','rc14','rc15','rc16','rc17','rc18','rc19') -and $negativeLog -match 'ENHANCED_PREFLIGHT_BLOCKED:')
    $report.guard_script_error = ($negativeLog -match 'TypeError|ReferenceError|SyntaxError' -or
        (!$expectedRefusal -and $negativeLog -match 'Exception while loading the component script'))
    if ($CandidateVersion -in @('rc5','rc6','rc7','rc8','rc9','rc10','rc11','rc12','rc13','rc14','rc15','rc16','rc17','rc18','rc19') -and (!$expectedRefusal -or
        $negativeLog -match '(?im)\b(?:perform|undo|backup)\s+(?:AmneziaVPN\s+)?operation[:=]|CreateService SUCCESS|Installation finished!|post_uninstall\.cmd')) {
        throw 'RC5 guard did not refuse before all installation operations'
    }
    $report.existing_service_guard = (!$report.guard_script_error -and $negative -ne 0)
    $report.blocked_install_exit = $negative
    Save-Report
    & sc.exe delete $service | Out-Host
    if ($LASTEXITCODE -ne 0) { throw 'Could not delete sentinel service' }
    Wait-ServiceAbsent $service
    $sentinel = $false
    if (Test-Path -LiteralPath $target) { throw 'Guard left unexpected target directory' }

    }
    if ($Extended) {
        if ($CandidateVersion -notin @('rc5','rc6','rc7','rc8','rc9','rc10','rc11','rc12','rc13','rc14','rc15','rc16','rc17','rc18','rc19') -or $CleanOnly) { throw 'Extended suite requires full RC5 gate' }
        # Only dummy services/files on the disposable runner. Never run the dummy.
        & sc.exe create $tunnel binPath= "$env:SystemRoot\System32\cmd.exe" start= disabled | Out-Host
        if ($LASTEXITCODE -ne 0) { throw 'Could not create tunnel sentinel' }
        $tunnelBefore = Get-CimInstance Win32_Service | Where-Object Name -eq $tunnel
        Assert-Refused 'blocked-tunnel'
        $tunnelAfter = Get-CimInstance Win32_Service | Where-Object Name -eq $tunnel
        if (!$tunnelAfter -or $tunnelAfter.PathName -ne $tunnelBefore.PathName -or $tunnelAfter.StartMode -ne 'Disabled' -or (Test-Path -LiteralPath $target)) {
            throw 'Tunnel sentinel changed'
        }
        $report.tunnel_guard = $true
        Save-Report
        & sc.exe delete $tunnel | Out-Host
        if ($LASTEXITCODE -ne 0) { throw 'Could not delete tunnel sentinel' }
        Wait-ServiceAbsent $tunnel
        New-Item -ItemType Directory -Path $target | Out-Null
        $marker = Join-Path $target 'foreign-install-marker.txt'
        Set-Content -LiteralPath $marker -Value 'synthetic-foreign-install' -Encoding ascii
        function Get-FixtureInventory {
            if (!(Test-Path -LiteralPath $target -PathType Container)) { return }
            foreach ($entry in @(Get-ChildItem -LiteralPath $target -Force -ErrorAction Stop | Sort-Object Name)) {
                $isLink = [bool]($entry.Attributes -band [IO.FileAttributes]::ReparsePoint)
                [pscustomobject]@{
                    name=$entry.Name
                    directory=[bool]$entry.PSIsContainer
                    reparse_point=$isLink
                    bytes=if(!$entry.PSIsContainer){$entry.Length}else{$null}
                    sha256=if(!$entry.PSIsContainer -and !$isLink){(Get-FileHash -LiteralPath $entry.FullName).Hash}else{$null}
                }
            }
        }
        $oldLog = Join-Path $target 'InstallationLog.txt'
        Set-Content -LiteralPath $oldLog -Value 'synthetic-existing-installation-log' -Encoding ascii
        $beforeInventory = @(Get-FixtureInventory)
        if ($beforeInventory.Count -ne 2 -or @($beforeInventory | Where-Object name -eq 'foreign-install-marker.txt').Count -ne 1 -or @($beforeInventory | Where-Object name -eq 'InstallationLog.txt').Count -ne 1) {
            throw 'Unexpected fixture before installer invocation'
        }
        Assert-Refused 'blocked-directory'
        $afterInventory = @(Get-FixtureInventory)
        $markerIntact = ($afterInventory | Where-Object {
            $_.name -eq 'foreign-install-marker.txt' -and !$_.directory -and !$_.reparse_point -and
            $_.sha256 -eq (@($beforeInventory | Where-Object name -eq 'foreign-install-marker.txt')[0].sha256)
        } | Measure-Object).Count -eq 1
        $oldLogIntact = ($afterInventory | Where-Object {
            $_.name -eq 'InstallationLog.txt' -and !$_.directory -and !$_.reparse_point -and
            $_.sha256 -eq (@($beforeInventory | Where-Object name -eq 'InstallationLog.txt')[0].sha256)
        } | Measure-Object).Count -eq 1
        $servicesAbsent = (!(Get-TestService $service) -and !(Get-TestService $tunnel))
        $sameInventory = (($beforeInventory | ConvertTo-Json -Depth 4 -Compress -AsArray) -ceq
                          ($afterInventory | ConvertTo-Json -Depth 4 -Compress -AsArray))
        $report.directory_guard_detail = [ordered]@{
            before=$beforeInventory; after=$afterInventory; marker_intact=$markerIntact
            existing_log_intact=$oldLogIntact; services_absent=$servicesAbsent; inventory_unchanged=$sameInventory
        }
        $report.directory_guard = ($markerIntact -and $oldLogIntact -and $servicesAbsent -and $sameInventory)
        $report.extended_guard = ($report.tunnel_guard -and $report.directory_guard)
        Save-Report
        $report.directory_guard_detail | ConvertTo-Json -Depth 6 | Out-Host
        if (!$markerIntact -or !$oldLogIntact -or !$servicesAbsent -or
            (Test-Path -LiteralPath $client) -or (Test-Path -LiteralPath $serviceExe) -or
            (Test-Path -LiteralPath $maintenance)) {
            throw 'Existing directory or service was materially changed; refusing positive test'
        }
        if (!$sameInventory) {
            # Keep the strict gate false. Move only the synthetic directory
            # created by this test to runner temp; do not delete unknown files.
            if (($afterInventory | Where-Object { $_.reparse_point -or $_.directory }).Count -gt 0) {
                throw 'Unexpected directory or reparse point in fixture; refusing positive test'
            }
            $quarantine = Join-Path $env:RUNNER_TEMP ('enhanced-synthetic-fixture-' + [Guid]::NewGuid().ToString('N'))
            Move-Item -LiteralPath $target -Destination $quarantine -ErrorAction Stop
            Write-Warning 'Strict directory preservation gate failed; synthetic fixture retained for runner lifetime. Continuing independent positive checks.'
        } else {
            Remove-Item -LiteralPath $marker
            Remove-Item -LiteralPath $oldLog
            Remove-Item -LiteralPath $target
        }
        if (Test-Path -LiteralPath $target) { throw 'Target is not clean after fixture test' }
        Save-Report
    }
    Assert-MigrationMarker 'after refusal fixtures'
    # Positive test: confirm only the VM warning; do not disable UAC or endpoint protection.
    # RC17 verifies the real default installer target rather than --root.
    $rootArgument=if($CandidateVersion -in @('rc17','rc18','rc19')){''}else{'--root "'+$target+'" '}
    $code = Invoke-Bounded $exe.FullName ($rootArgument+'--accept-licenses --default-answer --auto-answer enhanced.vm=Ok --confirm-command install') 'clean-install' 240
    if ($code -ne 0 -or !(Test-Path -LiteralPath $client) -or !(Test-Path -LiteralPath $serviceExe) -or !(Test-Path -LiteralPath $maintenance)) {
        throw 'Installer failed or required binaries are missing'
    }
    $s = Get-ServiceRecord
    if (!$s -or $s.PathName.Trim('"') -ne $serviceExe) { throw 'Unexpected service path' }
    Assert-MigrationMarker 'after candidate installation'
    $report.clean_install = $true
    if($CandidateVersion -in @('rc17','rc18','rc19')){$report.default_vopren_path_verified=$true}
    $report.service_running_after_install = ((Get-TestService $service).Status -eq 'Running')
    Save-Report
    try {
        Start-Service -Name $service
        (Get-TestService $service).WaitForStatus('Running', [TimeSpan]::FromSeconds(30))
        $report.service_start = $true
        if ($Extended) { $report.ipc_after_start = Test-ServicePipe $true }
        # SCM can report Running before accepting service controls.
        $ready = $false
        for ($i=0; $i -lt 30; $i++) {
            $s = Get-TestService $service
            if ($s -and $s.Status -eq 'Running' -and $s.CanStop) { $ready = $true; break }
            Start-Sleep -Seconds 1
        }
        & sc.exe queryex $service | Out-Host
        if (!$ready) { throw 'SCM did not report STOP acceptance within 30 seconds' }
        $report.service_stop_accepted = $true
        $report.service_before_stop = Get-ServiceSnapshot
        $report.service_recovery_actions = @(& sc.exe qfailure $service 2>&1 | ForEach-Object { "$_" })
        $stopStarted = Get-Date
        Start-Sleep -Seconds 2
        $stopOutput = (& sc.exe stop $service 2>&1 | Out-String)
        $stopCode = $LASTEXITCODE
        $stopOutput | Out-Host
        $report.service_stop_exit = $stopCode
        if ($stopCode -ne 0) { throw "sc stop failed: $stopCode" }
        (Get-TestService $service).WaitForStatus('Stopped', [TimeSpan]::FromSeconds(30))
        $stopEnded = Get-Date
        $report.service_after_stop = Get-ServiceSnapshot
        $report.service_stop_events = @(Get-ServiceControlEvents $stopStarted.AddSeconds(-2) $stopEnded.AddSeconds(2))
        $report.service_stop_unexpected_termination = @($report.service_stop_events | Where-Object { $_.id -in @(7031,7034) }).Count -gt 0
        $report.service_stop_clean = (!$report.service_stop_unexpected_termination -and $report.service_after_stop -and
            $report.service_after_stop.win32_exit_code -eq 0 -and $report.service_after_stop.service_specific_exit_code -eq 0)
        $report.service_stop_query = @(& sc.exe queryex $service 2>&1 | ForEach-Object { "$_" })
        $report.service_stop = $true
        if ($Extended) { $report.ipc_absent_after_stop = Test-ServicePipe $false }
        Start-Service -Name $service
        (Get-TestService $service).WaitForStatus('Running', [TimeSpan]::FromSeconds(30))
        $report.service_pid_after_restart = (Get-ServiceRecord).ProcessId
        $report.service_restart = $true
        if ($Extended) { $report.ipc_after_restart = Test-ServicePipe $true }
    } catch {
        $report.service_error = $_.Exception.Message
        Write-Warning $report.service_error
        & sc.exe queryex $service | Out-Host
        $record = Get-ServiceRecord
        if ($record) {
            $report.service_after_stop_error = $record | Select-Object State, ExitCode, ServiceSpecificExitCode, ProcessId
        }
    }
    Save-Report

    if ($LiveRoutes) {
        $savedPath = $env:PATH
        try {
            if (!$report.service_restart -or !$Extended -or $CandidateVersion -notin @('rc6','rc7','rc8','rc9','rc10','rc11','rc12','rc13','rc14','rc15','rc16','rc17','rc18','rc19')) { throw 'Live route test requires the RC6 running service' }
            $sourceProbe = Join-Path $artifact 'enhanced_live_routes.exe'
            if ((Get-FileHash -Algorithm SHA256 -LiteralPath $sourceProbe).Hash.ToLowerInvariant() -ne $info.ci_probe_sha256) { throw 'CI probe hash mismatch' }
            # Keep the probe outside the installation. Resolve Qt dependencies
            # from the installed client, but never modify its files.
            $env:PATH = "$target;$savedPath"
            & (Join-Path $PSScriptRoot '../stage12/live-route-test.ps1') -Probe $sourceProbe -WorkingDirectory $target -Report (Join-Path $evidence 'live-route-report.json') -Large:($CandidateVersion -in @('rc9','rc10','rc11','rc12','rc13','rc14','rc15','rc16','rc17','rc18','rc19'))
            $report.live_routes_passed = $true
        } catch {
            $report.live_routes_error = $_.Exception.Message
            Write-Warning $report.live_routes_error
        } finally {
            $env:PATH = $savedPath
        }
        Save-Report
    }
    if ($NativeTunProbe) {
        $report.native_tun_probe_passed = $false
        try {
            if ($CandidateVersion -notin @('rc13','rc14','rc15','rc16','rc17','rc18','rc19') -or !$report.service_restart) { throw 'Native TUN probe requires exact RC13' }
            $dll = Get-Item -LiteralPath (Join-Path $target 'amnezia_xray.dll')
            $wintun = Get-Item -LiteralPath (Join-Path $target 'wintun.dll')
            $probeScript = (Resolve-Path (Join-Path $PSScriptRoot '../stage33/test-installed-native-tun.py')).Path
            $python = (Get-Command python.exe -ErrorAction Stop).Source
            $route = Get-NetRoute -AddressFamily IPv4 -DestinationPrefix '0.0.0.0/0' | Where-Object { $_.NextHop -ne '0.0.0.0' } | Sort-Object RouteMetric | Select-Object -First 1
            if (!$route) { throw 'No runner IPv4 route' }
            $source = Get-NetIPAddress -InterfaceIndex $route.InterfaceIndex -AddressFamily IPv4 | Where-Object { $_.AddressState -eq 'Preferred' -and $_.IPAddress -notlike '169.254.*' } | Select-Object -First 1
            if (!$source) { throw 'No runner IPv4 source' }
            $env:VOPREN_TEST_IFINDEX = "$($route.InterfaceIndex)"
            $env:VOPREN_TEST_IFIP = $source.IPAddress
            $store = Join-Path $evidence 'native-tun-store'
            New-Item -ItemType Directory -Path $store | Out-Null
            $code = Invoke-Bounded $python ('"' + $probeScript + '" "' + $dll.FullName + '" "' + $store + '"') 'native-tun-probe' 100
            if ($code -ne 0) { throw "Native TUN packet test failed: $code" }
            $report.native_tun_probe_passed = $true
        } catch {
            $report.native_tun_probe_error = $_.Exception.Message
            Write-Warning $report.native_tun_probe_error
        }
        Save-Report
    }
    if ($NativeServiceProbe) {
        $report.native_service_probe_passed = $false
        try {
            if ($CandidateVersion -notin @('rc13','rc14','rc15','rc16','rc17','rc18','rc19') -or !$report.service_restart) {throw 'Requires installed RC13'}
            & (Join-Path $PSScriptRoot '../stage33/service-probe/run.ps1') -ServiceExe $serviceExe -Probe $NativeServiceProbe -Evidence $evidence -ExpectNativeDisabled:($CandidateVersion -in @('rc15','rc16','rc17','rc18','rc19'))
            if($CandidateVersion -in @('rc15','rc16','rc17','rc18','rc19')){
                $nativeReport=Get-Content -LiteralPath (Join-Path $evidence 'service-crash-report.json') -Raw | ConvertFrom-Json
                if($nativeReport.native_disabled_verified -ne $true){throw 'Missing RC15 disabled-native evidence'}
                $report.pilot_native_disabled_verified=$true
            }
            $report.native_service_probe_passed = $true
        } catch {
            $report.native_service_probe_error = $_.Exception.Message
            Write-Warning $report.native_service_probe_error
        }
        Save-Report
    }
    if ($AwgPeerProbe) {
        $report.awg_peer_probe_passed = $false
        try {
            if ($CandidateVersion -notin @('rc13','rc14','rc15','rc16','rc17','rc18','rc19') -or !$report.service_restart) {throw 'Requires installed RC13'}
            # Test the ordinary daemon lifecycle before the separate fixture
            # that manually creates a temporary AWG tunnel service.
            # Never substitute direct-fixture success for daemon success.
            $daemonFailure=$null
            if($CandidateVersion -in @('rc17','rc18','rc19')){
                $report.awg_daemon_reconnect_passed=$false
                try {
                    & (Join-Path $PSScriptRoot '../stage48/awg-daemon-reconnect.ps1') -PeerExe $AwgPeerProbe -ServiceExe $serviceExe -Evidence $evidence
                    $report.awg_daemon_reconnect_passed=$true
                } catch {
                    $daemonFailure=$_.Exception.Message
                    $report.awg_daemon_reconnect_error=$daemonFailure
                    Write-Warning "Ordinary daemon cycle failed: $daemonFailure"
                }
                Save-Report
                if($daemonFailure){
                    # Do not start a second fixture unless the normal cleanup
                    # really left the test network idle.
                    $null=& sc.exe query 'AmneziaWGTunnel$AmneziaVPN' 2>&1
                    if($LASTEXITCODE -ne 1060 -or (Get-NetAdapter -Name AmneziaVPN -IncludeHidden -ErrorAction SilentlyContinue) -or (Get-NetIPAddress -IPAddress '10.253.72.1' -ErrorAction SilentlyContinue)){
                        throw $daemonFailure
                    }
                }
            }
            & (Join-Path $PSScriptRoot '../stage34/awg-peer/run.ps1') -ServiceExe $serviceExe -PeerExe $AwgPeerProbe -Evidence $evidence -OverlayProbe $AwgOverlayProbe
            $report.awg_direct_fixture_passed=$true
            if($env:VOPREN_EXPECT_AWG_DATA_PATH -eq '1'){
                $data=Join-Path $env:ProgramData 'VoPreN-AWG'
                $log=Join-Path $data 'log.bin'
                $legacy=Join-Path $env:ProgramFiles 'AmneziaWG'
                $report.awg_data_path_verified=((Test-Path -LiteralPath $log -PathType Leaf) -and !(Test-Path -LiteralPath $legacy))
                if(!$report.awg_data_path_verified){throw 'AWG data path not isolated under ProgramData'}
            }
            if($daemonFailure){throw $daemonFailure}
            $report.awg_peer_probe_passed = $true
        } catch {
            $report.awg_peer_probe_error = $_.Exception.Message
            Write-Warning $report.awg_peer_probe_error
        }
        Save-Report
    }
    $existing = @(Get-Process -Name 'AmneziaVPN' -ErrorAction SilentlyContinue | Where-Object Path -eq $client)
    if ($existing.Count -eq 0) { $p = Start-Process -FilePath $client -WorkingDirectory $target -PassThru }
    else { $p = $existing[0] }
    Start-Sleep -Seconds 15
    $p.Refresh()
    if ($p.HasExited) {
        $report.client_error = "Client exited unexpectedly: $($p.ExitCode)"
        Write-Warning $report.client_error
    } else {
        $report.client_process_survived = $true
    }
    Save-Report
    # This is a process survival test, not graceful GUI exit.
    foreach ($p in @(Get-Process -Name 'AmneziaVPN' -ErrorAction SilentlyContinue)) {
        if ($p.Path -ne $client) { throw 'Unexpected client process' }
        Stop-Process -Id $p.Id -Force
        $p.WaitForExit(10000) | Out-Null
    }
    $serviceLog = Join-Path $env:ProgramData 'AmneziaVPN\log\AmneziaVPN-service.log'
    if (Test-Path -LiteralPath $serviceLog) {
        Get-Content -LiteralPath $serviceLog -Tail 150 | Set-Content -Encoding utf8 (Join-Path $evidence 'service-log-before-purge.txt')
    }
    if ($Extended) {
        # A synthetic non-secret setting, not the user's actual VPN configuration.
        $testKey = $syntheticTestKey
        Assert-MigrationMarker 'before synthetic preservation fixture'
        # Track ownership so cleanup removes only the empty key created by this test.
        if (!(Test-Path -LiteralPath $testKey)) { New-Item -Path $testKey | Out-Null; $syntheticTestKeyCreated = $true }
        $testToken = [Guid]::NewGuid().ToString('N')
        New-ItemProperty -LiteralPath $testKey -Name 'EnhancedSyntheticPreservationTest' -Value $testToken -PropertyType String -Force | Out-Null
        $syntheticTestValueCreated = $true
    }
    Assert-MigrationMarker 'after synthetic preservation fixture'
    if ($CandidateVersion -in @('rc11','rc12','rc13','rc14','rc15','rc16','rc17','rc18','rc19')) {
        & (Join-Path $PSScriptRoot '../stage29/registered-maintenance.ps1') -Maintenance $maintenance -Evidence (Join-Path $evidence 'registered-maintenance.json')
        $report.registered_maintenance_checked = $true
        Save-Report
    }
    $report.pre_purge_processes = @(Get-Process -Name 'AmneziaVPN','AmneziaVPN-service' -ErrorAction SilentlyContinue | Select-Object Id,ProcessName)
    $report.pre_purge_processes | Format-Table | Out-Host
    Save-Report
    $code = Invoke-Bounded $maintenance '--default-answer --confirm-command purge' 'uninstall' 240
    if ($code -ne 0) { throw 'Maintenance tool purge failed' }
    Wait-ServiceAbsent $service
    Wait-ServiceAbsent $tunnel
    $report.no_services_after_uninstall = $true
    for ($i=0; $i -lt 20; $i++) {
        if (!(Test-Path -LiteralPath $client) -and !(Test-Path -LiteralPath $serviceExe) -and !(Test-Path -LiteralPath $maintenance)) { break }
        Start-Sleep -Seconds 1
    }
    if ((Test-Path -LiteralPath $client) -or (Test-Path -LiteralPath $serviceExe) -or (Test-Path -LiteralPath $maintenance)) {
        throw 'Installed binary remains after purge'
    }
    $report.no_installed_binaries_after_uninstall = $true
    if ($CandidateVersion -in @('rc18','rc19')) {
        $roots=@('HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*','HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*','HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*')
        $registered=@(Get-ItemProperty -Path $roots -ErrorAction SilentlyContinue | Where-Object { $_.UninstallString -and $_.UninstallString.IndexOf($maintenance,[StringComparison]::OrdinalIgnoreCase) -ge 0 })
        $report.uninstall_registry_absent=($registered.Count -eq 0)
        if (!$report.uninstall_registry_absent) { throw 'VoPreN uninstall registry entry remains after purge' }
    }
    # Service removal and process termination are asynchronous on Windows.
    # Give the original uninstall a bounded grace period; do not kill a
    # surviving process or convert a genuine uninstall failure into success.
    $deadline = [DateTime]::UtcNow.AddSeconds(30)
    do {
        $remaining = @(Get-Process -Name 'AmneziaVPN','AmneziaVPN-service' -ErrorAction SilentlyContinue)
        if (!$remaining.Count) { break }
        Start-Sleep -Milliseconds 250
    } while ([DateTime]::UtcNow -lt $deadline)
    $remaining = @(Get-Process -Name 'AmneziaVPN','AmneziaVPN-service' -ErrorAction SilentlyContinue)
    $report.remaining_processes_after_uninstall = @($remaining | Select-Object Id,ProcessName)
    $report.no_processes_after_uninstall = ($remaining.Count -eq 0)
    if ($remaining.Count) { $report.remaining_processes_after_uninstall | Format-Table | Out-Host }
    # Settings residue is measured after the synthetic fixture has been cleaned.

    Assert-MigrationMarker 'after candidate uninstall'
    $report.uninstall = $report.no_processes_after_uninstall
    if ($Extended) {
        $report.ipc_absent_after_uninstall = Test-ServicePipe $false
        $report.synthetic_settings_retained = ((Get-ItemProperty -LiteralPath $testKey -Name 'EnhancedSyntheticPreservationTest' -ErrorAction SilentlyContinue).EnhancedSyntheticPreservationTest -eq $testToken)
        if ($report.synthetic_settings_retained -and $syntheticTestValueCreated) {
            Remove-ItemProperty -LiteralPath $testKey -Name 'EnhancedSyntheticPreservationTest' -ErrorAction Stop
            $syntheticTestValueCreated = $false
        }
        if ($syntheticTestKeyCreated -and (Test-Path -LiteralPath $testKey)) {
            $key = Get-Item -LiteralPath $testKey
            if ($key.GetValueNames().Count -eq 0 -and $key.GetSubKeyNames().Count -eq 0) {
                Remove-Item -LiteralPath $testKey -Force
                $syntheticTestKeyCreated = $false
            }
        }
    }
    $registryKey = 'HKCU:\Software\AmneziaVPN.ORG\AmneziaVPN'
    $appDataPath = Join-Path $env:APPDATA 'AmneziaVPN.ORG\AmneziaVPN'
    $localAppDataPath = Join-Path $env:LOCALAPPDATA 'AmneziaVPN.ORG\AmneziaVPN'
    $registryExists = Test-Path -LiteralPath $registryKey
    $registryValueNames = @()
    $registrySubKeyNames = @()
    if ($registryExists) {
        $key = Get-Item -LiteralPath $registryKey
        $registryValueNames = @($key.GetValueNames())
        $registrySubKeyNames = @($key.GetSubKeyNames())
    }
    $appDataExists = Test-Path -LiteralPath $appDataPath
    $localAppDataExists = Test-Path -LiteralPath $localAppDataPath
    $appDataEntries = @()
    $localAppDataEntries = @()
    if ($appDataExists) {
        $appDataEntries = @(Get-ChildItem -LiteralPath $appDataPath -Force -ErrorAction SilentlyContinue |
            Select-Object Name, FullName, Length, Mode)
    }
    if ($localAppDataExists) {
        $localAppDataEntries = @(Get-ChildItem -LiteralPath $localAppDataPath -Force -ErrorAction SilentlyContinue |
            Select-Object Name, FullName, Length, Mode)
    }
    $report.settings_residue_details = [ordered]@{
        registry_key_exists = $registryExists
        registry_value_names = $registryValueNames
        registry_subkey_names = $registrySubKeyNames
        appdata_path = $appDataPath
        appdata_exists = $appDataExists
        appdata_entries = $appDataEntries
        localappdata_path = $localAppDataPath
        localappdata_exists = $localAppDataExists
        localappdata_entries = $localAppDataEntries
    }
    $report.settings_residue_present = ($registryValueNames.Count -gt 0 -or
        $registrySubKeyNames.Count -gt 0 -or $appDataExists -or $localAppDataExists)
    Save-Report
    if (!$report.no_processes_after_uninstall) { throw 'VPN process remains after purge (30s grace period; see process IDs)' }
    $unexpectedStopEvents = @(Get-ServiceControlEvents $testStarted (Get-Date) | Where-Object { $_.id -in @(7031,7034) })
    $report.service_unexpected_termination_count = $unexpectedStopEvents.Count
    $report.service_unexpected_termination_events = $unexpectedStopEvents
    $report.no_unexpected_service_termination_events = ($unexpectedStopEvents.Count -eq 0)
    $report.clean_lifecycle_passed = ($report.clean_install -and $report.service_start -and $report.service_stop -and $report.service_stop_clean -and $report.service_restart -and $report.client_process_survived -and $report.uninstall -and $report.no_unexpected_service_termination_events)
    $report.passed = ($report.existing_service_guard -and $report.service_start -and
        $report.service_stop -and $report.service_stop_clean -and $report.service_restart -and $report.client_process_survived -and $report.uninstall -and $report.no_unexpected_service_termination_events)
    if ($Extended) {
        $report.passed = ($report.passed -and $report.extended_guard -and $report.ipc_after_start -and
            $report.ipc_after_restart -and $report.ipc_absent_after_stop -and $report.ipc_absent_after_uninstall -and
            $report.synthetic_settings_retained)
    }
    if ($LiveRoutes) { $report.passed = ($report.passed -and $report.live_routes_passed) }
    if ($AwgPeerProbe) {
        $report.passed = ($report.passed -and $report.awg_peer_probe_passed)
        if (!$report.awg_peer_probe_passed) {throw 'Actual AWG peer gate failed'}
    }
    if ($NativeServiceProbe) {
        $report.passed = ($report.passed -and $report.native_service_probe_passed)
        if (!$report.native_service_probe_passed) {throw 'Native service activation gate failed'}
    }
    if ($NativeTunProbe) {
        $report.passed = ($report.passed -and $report.native_tun_probe_passed)
        if (!$report.native_tun_probe_passed) { throw 'Native TUN packet gate failed' }
    }
    if ($CleanOnly) {
        if (!$report.clean_lifecycle_passed) { throw 'Clean-only diagnostic failed; guard is not evaluated' }
        Write-Host 'Clean lifecycle diagnostic passed; full installer gate NOT passed.'
    } elseif (!$report.passed) { throw 'One or more runtime gates failed; see individual results' }
} catch {
    $report.error = $_.Exception.Message
    throw
} finally {
    if ($sentinel) {
        $s = Get-ServiceRecord
        if ($s -and $s.PathName -eq "$env:SystemRoot\System32\cmd.exe" -and $s.StartMode -eq 'Disabled') {
            & sc.exe delete $service | Out-Host
        }
    }
    try {
        & sc.exe queryex $service 2>&1 | Out-File -Encoding utf8 (Join-Path $evidence 'sc-final.txt')
        $since = $testStarted
        $systemEvents = @(Get-ServiceControlEvents $since (Get-Date))
        $applicationFaults = @(Get-WinEvent -FilterHashtable @{LogName='Application';StartTime=$since;Id=@(1000,1001,1026)} -MaxEvents 100 -ErrorAction SilentlyContinue |
            Where-Object { $_.Message -match 'AmneziaVPN-service\.exe' } |
            ForEach-Object { [ordered]@{time_utc=$_.TimeCreated.ToUniversalTime().ToString('o');id=$_.Id;provider=$_.ProviderName;record_id=$_.RecordId;message=$_.Message;xml=$_.ToXml()} })
        $diagnostics = [ordered]@{
            current_service = Get-ServiceSnapshot
            sc_queryex = @(& sc.exe queryex $service 2>&1 | ForEach-Object { "$_" })
            sc_qfailure = @(& sc.exe qfailure $service 2>&1 | ForEach-Object { "$_" })
            sc_qfailureflag = @(& sc.exe qfailureflag $service 2>&1 | ForEach-Object { "$_" })
            system_events = $systemEvents
            application_faults = $applicationFaults
        }
        $diagnostics | ConvertTo-Json -Depth 8 | Set-Content -Encoding utf8 (Join-Path $evidence 'service-events.json')
        $log = Join-Path $env:ProgramData 'AmneziaVPN\log\AmneziaVPN-service.log'
        if (Test-Path -LiteralPath $log) {
            Get-Content -LiteralPath $log -Tail 150 | Set-Content -Encoding utf8 (Join-Path $evidence 'service-log-tail.txt')
        }
    } catch { Write-Warning "Diagnostic capture: $($_.Exception.Message)" }
    $report.finished_utc = [DateTime]::UtcNow.ToString('o')
    Save-Report
    $report | ConvertTo-Json -Depth 5 | Out-Host
}
# sc queryex after a successful purge returns 1060; do not leak that native exit
# status into the GitHub PowerShell wrapper. Exceptions above still fail the job.
exit 0

