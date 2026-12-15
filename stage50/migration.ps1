param([Parameter(Mandatory)][string]$RollbackArtifactDir,[Parameter(Mandatory)][string]$ArtifactDir,[Parameter(Mandatory)][string]$EvidenceDir,
      [Parameter(Mandatory)][long]$ExpectedRun,
      [Parameter(Mandatory)][string]$ExpectedCommit,
      [Parameter(Mandatory)][long]$ExpectedArtifact,
      [Parameter(Mandatory)][string]$NativeServiceProbe,
      [Parameter(Mandatory)][string]$AwgPeerProbe,
      [Parameter(Mandatory)][string]$AwgOverlayProbe)
$ErrorActionPreference='Stop'
$ProgressPreference='SilentlyContinue'
if($env:GITHUB_ACTIONS -ne 'true' -or $env:RUNNER_ENVIRONMENT -ne 'github-hosted' -or $env:RUNNER_OS -ne 'Windows' -or $env:GITHUB_REPOSITORY -ne 'SergPoletaev/AmneziaVPN-Enhanced'){throw 'Disposable GitHub-hosted Windows runner only'}
$admin=[Security.Principal.WindowsPrincipal]::new([Security.Principal.WindowsIdentity]::GetCurrent())
if(!$admin.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)){throw 'Administrator required on CI runner'}
$rollback=(Resolve-Path -LiteralPath $RollbackArtifactDir).Path
$original=Join-Path $rollback 'VoPreN_1.0.0-rc17_WINDOWS-X64_PILOT.exe'
$artifact=(Resolve-Path -LiteralPath $ArtifactDir).Path
New-Item -ItemType Directory -Path $EvidenceDir -Force|Out-Null
$evidence=(Resolve-Path -LiteralPath $EvidenceDir).Path
$target=Join-Path $env:ProgramFiles 'VoPreN'
$client=Join-Path $target 'AmneziaVPN.exe'
$maint=Join-Path $target 'maintenancetool.exe'
$service='AmneziaVPN-service'
$tunnel='AmneziaWGTunnel$AmneziaVPN'
$reg='HKCU:\Software\AmneziaVPN.ORG\AmneziaVPN'
$marker='EnhancedMigrationSyntheticMarker'
$token=[Guid]::NewGuid().ToString('N')
$report=[ordered]@{schema=1;candidate_run=$ExpectedRun;candidate_artifact=$ExpectedArtifact;candidate_sha256=$null;rollback_version='rc17';rollback_run=49365629893;rollback_artifact=16797764135;original_sha256_verified=$false;rollback_provenance_verified=$false;candidate_sha256_verified=$false;original_installed=$false;original_client_started=$false;original_removed=$false;marker_after_original_removal=$false;enhanced_lifecycle_passed=$false;marker_after_enhanced=$false;rc17_reinstalled=$false;rc17_binary_restored=$false;rc17_service_restored=$false;rc17_service_binary_restored=$false;rc17_client_restarted=$false;marker_after_rollback=$false;passed=$false;actual_subscription_restore_verified=$false;actual_tunnel_verified=$false;working_pc_approved=$false;error=$null;rollback_error=$null}
function Save-Evidence {
    $report|ConvertTo-Json -Depth 6|Set-Content -LiteralPath (Join-Path $evidence 'migration-report.json') -Encoding utf8
}
function Assert-Hash([string]$path,[string]$expected){
    if((Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash.ToLowerInvariant() -cne $expected){throw 'Pinned artifact SHA256 mismatch'}
}
function Invoke-Installer([string]$exe,[string]$arguments,[string]$label){
    $p=Start-Process -FilePath $exe -ArgumentList $arguments -PassThru -RedirectStandardOutput (Join-Path $evidence "$label.stdout.txt") -RedirectStandardError (Join-Path $evidence "$label.stderr.txt")
    try{
        if(!$p.WaitForExit(240000)){& taskkill.exe /PID $p.Id /T /F|Out-Host;throw "$label timed out"}
        $p.Refresh()
        if($p.ExitCode -ne 0){
            foreach($file in @("$label.stdout.txt","$label.stderr.txt")){
                Get-Content -LiteralPath (Join-Path $evidence $file) -Tail 30 | Out-Host
            }
            throw "$label exited $($p.ExitCode)"
        }
    }finally{$p.Dispose()}
}
# Match every directory checked by the immutable RC17 installer.
# Observe only; do not delete or rename files or disable the preflight.
$systemRoot=$env:SystemDrive+'\'
$protected=@($target)
foreach($base in @($env:ProgramFiles,[Environment]::GetEnvironmentVariable('ProgramFiles(x86)'),(Join-Path $systemRoot 'Program Files'),(Join-Path $systemRoot 'Program Files (x86)'))){
    if($base){foreach($app in @('AmneziaVPN','VoPreN','AmneziaWG')){$protected+=Join-Path $base $app}}
}
$protected=@($protected|Sort-Object -Unique)
function Get-CleanSnapshot {
    $paths=@(foreach($path in $protected){
        if(Test-Path -LiteralPath $path -ErrorAction Stop){
            $item=Get-Item -LiteralPath $path -Force -ErrorAction Stop
            [ordered]@{path=$path;directory=[bool]$item.PSIsContainer;reparse=[bool]($item.Attributes -band [IO.FileAttributes]::ReparsePoint);
                entries=@(if($item.PSIsContainer -and !($item.Attributes -band [IO.FileAttributes]::ReparsePoint)){
                    Get-ChildItem -LiteralPath $path -Force -ErrorAction Stop | Select-Object -First 30 Name,PSIsContainer
                })}
        }
    })
    $services=@(Get-Service -Name $service,$tunnel -ErrorAction SilentlyContinue | Select-Object Name,Status)
    $processes=@(Get-Process -Name 'AmneziaVPN','AmneziaVPN-service','maintenancetool' -ErrorAction SilentlyContinue | Where-Object {
        $_.ProcessName -ne 'maintenancetool' -or ($_.Path -and $_.Path.StartsWith($target+'\',[StringComparison]::OrdinalIgnoreCase))
    } | Select-Object Id,ProcessName)
    [ordered]@{utc=[DateTime]::UtcNow.ToString('o');paths=$paths;services=$services;processes=$processes;clean=(!$paths.Count -and !$services.Count -and !$processes.Count)}
}
function Save-CleanSnapshot([string]$label){
    $s=Get-CleanSnapshot
    $s|ConvertTo-Json -Depth 6 -Compress|Add-Content -LiteralPath (Join-Path $evidence "clean-state-$label.jsonl") -Encoding utf8
    return $s
}
function Assert-Clean([string]$label='check') {
    # IFW maintenance exits before every asynchronous child/handle is
    # necessarily settled. Require a continuous observed clean interval.
    $timer=[Diagnostics.Stopwatch]::StartNew()
    $stable=0
    do {
        $s=Save-CleanSnapshot $label
        if($s.clean){$stable++}else{$stable=0}
        if($stable -ge 5){return}
        Start-Sleep -Milliseconds 500
    }while($timer.ElapsedMilliseconds -lt 45000)
    throw "Not a stable clean install state ($label); no forced cleanup; inspect clean-state-$label.jsonl"
}
function Assert-RC17Service {
    $s=Get-CimInstance Win32_Service -Filter "Name='AmneziaVPN-service'"
    if(!$s -or $s.PathName.Trim('"') -ne (Join-Path $target 'AmneziaVPN-service.exe')){throw 'Unexpected RC17 service path'}
    Start-Service -Name $service
    (Get-Service -Name $service).WaitForStatus('Running',[TimeSpan]::FromSeconds(30))
}
function Test-Client {
    $p=@(Get-Process -Name 'AmneziaVPN' -ErrorAction SilentlyContinue)
    if($p.Count -gt 1 -or ($p.Count -eq 1 -and $p[0].Path -ne $client)){throw 'Unexpected client process'}
    if($p.Count -eq 0){$p=@(Start-Process -FilePath $client -WorkingDirectory $target -PassThru)}
    Start-Sleep -Seconds 12
    $p[0].Refresh()
    if($p[0].HasExited){throw 'Client exited during startup'}
}
function Close-TestClient {
    foreach($p in @(Get-Process -Name 'AmneziaVPN' -ErrorAction SilentlyContinue)){
        if($p.Path -ne $client){throw 'Unexpected client executable'}
        [void]$p.CloseMainWindow()
        if(!$p.WaitForExit(10000)){Stop-Process -Id $p.Id -Force;[void]$p.WaitForExit(10000)}
    }
}
function Test-Marker {
    (Get-ItemProperty -LiteralPath $reg -Name $marker -ErrorAction SilentlyContinue).$marker -ceq $token
}
function Save-GeneratedAwgLogResidue {
    # This function is reached only on a disposable hosted runner, after
    # the initial Assert-Clean and the installed candidate purge.
    # The upstream WindowsCommons log path is AmneziaWG/Data/log.bin.
    # Preserve the directory outside Program Files; never delete its data.
    # If the inventory differs, fail closed and leave it untouched.
    $s=Save-CleanSnapshot 'post-purge-residue'
    if($s.clean){return}
    $legacy=Join-Path $env:ProgramFiles 'AmneziaWG'
    if($s.services.Count -or $s.processes.Count -or $s.paths.Count -ne 1 -or $s.paths[0].path -ne $legacy){return}
    if(!$report.original_removed -or !$report.original_sha256_verified -or !$report.candidate_sha256_verified){return}
    $data=Join-Path $legacy 'Data'
    $rootItem=Get-Item -LiteralPath $legacy -Force
    $dataItem=Get-Item -LiteralPath $data -Force
    if(!$rootItem.PSIsContainer -or !$dataItem.PSIsContainer -or ($rootItem.Attributes -band [IO.FileAttributes]::ReparsePoint) -or ($dataItem.Attributes -band [IO.FileAttributes]::ReparsePoint)){return}
    $rootEntries=@(Get-ChildItem -LiteralPath $legacy -Force)
    if($rootEntries.Count -ne 1 -or $rootEntries[0].Name -cne 'Data'){return}
    $entries=@(Get-ChildItem -LiteralPath $data -Force)
    if($entries.Count -gt 1 -or ($entries.Count -eq 1 -and ($entries[0].Name -cne 'log.bin' -or $entries[0].PSIsContainer -or ($entries[0].Attributes -band [IO.FileAttributes]::ReparsePoint)))){return}
    $snapshot=Save-CleanSnapshot 'before-log-preservation'
    if($snapshot.services.Count -or $snapshot.processes.Count -or $snapshot.paths.Count -ne 1 -or $snapshot.paths[0].path -ne $legacy){return}
    $archive=Join-Path $env:RUNNER_TEMP ('vopren-generated-awg-log-'+[guid]::NewGuid().ToString('N'))
    if(Test-Path -LiteralPath $archive){throw 'Unexpected residue archive collision'}
    Move-Item -LiteralPath $legacy -Destination $archive -ErrorAction Stop
    $report.generated_awg_log_preserved=$true
    Write-Host 'Preserved only the isolated runner-generated AWG log residue; no user files removed or installer guard bypassed.'
}
function Install-RC17([string]$label){
    Assert-Clean "$label-before"
    try {
        # Exercise the actual default target, as used by RC17 and RC18's
        # clean installation gate. Never bypass the embedded guard.
        Invoke-Installer $original '--accept-licenses --default-answer --auto-answer enhanced.vm=Ok --confirm-command install' $label
    } catch {
        $null=Save-CleanSnapshot "$label-failed"
        $stderr=Join-Path $evidence "$label.stderr.txt"
        if($label -ne 'rc17-rollback' -or !(Test-Path -LiteralPath $stderr) -or (Get-Content -LiteralPath $stderr -Raw) -notmatch 'ENHANCED_PREFLIGHT_BLOCKED: existing installation'){throw}
        # One bounded retry only after the guard's refusal and a newly
        # observed stable clean state. Keep first refusal evidence intact.
        Assert-Clean "$label-retry-before"
        Invoke-Installer $original '--accept-licenses --default-answer --auto-answer enhanced.vm=Ok --confirm-command install' "$label-retry"
        $report.rollback_retry_used=$true
    }
    foreach($file in @($client,$maint,(Join-Path $target 'AmneziaVPN-service.exe'))){if(!(Test-Path -LiteralPath $file -PathType Leaf)){throw 'RC17 install missing binary'}}
    # RC17 is unsigned. The exact archived installer hash and provenance are verified before installation.
    $product=[Diagnostics.FileVersionInfo]::GetVersionInfo($client).ProductName
    if($product -cne 'VoPreN'){throw 'Unexpected rollback client identity'}
    Assert-RC17Service
    Test-Client
}
$originalClientHash=$null
$originalServiceHash=$null
try{
    Save-Evidence
    Assert-Clean
    Assert-Hash $original 'e56f49563d4d80045357f9aafaf886e85e10d05b2a43f5c3a6f9891f194b9ad9'
    $report.original_sha256_verified=$true
    $info=Get-Content -LiteralPath (Join-Path $rollback 'build-info.json') -Raw | ConvertFrom-Json
    if($info.integration_commit -cne 'a8364a8b1041c63fff6b3f5c35c9759341b15b06' -or [long]$info.run_id -ne 49365629893 -or $info.installer_sha256 -cne 'e56f49563d4d80045357f9aafaf886e85e10d05b2a43f5c3a6f9891f194b9ad9'){throw 'RC17 provenance mismatch'}
    $report.rollback_provenance_verified=$true
    $candidate=Join-Path $artifact 'VoPreN_1.0.0-rc18_WINDOWS-X64_PILOT.exe'
    $candidateInfo=Get-Content -LiteralPath (Join-Path $artifact 'build-info.json') -Raw | ConvertFrom-Json
    if($candidateInfo.integration_commit -cne $ExpectedCommit -or [long]$candidateInfo.run_id -ne $ExpectedRun -or $candidateInfo.release_channel -cne 'controlled_pilot' -or $candidateInfo.experimental_native_vless_enabled -ne $false -or $candidateInfo.installer_sha256 -notmatch '^[0-9a-f]{64}$'){throw 'RC18 pilot provenance mismatch'}
    $report.candidate_sha256=$candidateInfo.installer_sha256
    Assert-Hash $candidate $report.candidate_sha256
    $report.candidate_sha256_verified=$true
    Save-Evidence
    Install-RC17 'rc17-install'
    $report.original_installed=$true
    $report.original_client_started=$true
    $originalClientHash=(Get-FileHash -LiteralPath $client -Algorithm SHA256).Hash
    $originalServiceHash=(Get-FileHash -LiteralPath (Join-Path $target 'AmneziaVPN-service.exe') -Algorithm SHA256).Hash
    Close-TestClient
    if(!(Test-Path -LiteralPath $reg)){New-Item -Path $reg|Out-Null}
    New-ItemProperty -LiteralPath $reg -Name $marker -PropertyType String -Value $token -Force|Out-Null
    Save-Evidence
    Invoke-Installer $maint '--default-answer --confirm-command purge' 'rc17-remove'
    for($i=0;$i -lt 30;$i++){if(!(Test-Path -LiteralPath $target) -and !(Get-Service -Name $service,$tunnel -ErrorAction SilentlyContinue)){break};Start-Sleep -Seconds 1}
    Assert-Clean
    $report.original_removed=$true
    $report.marker_after_original_removal=Test-Marker
    Save-Evidence
    if(!$report.marker_after_original_removal){throw 'Synthetic registry setting lost during RC17 removal'}
    & (Join-Path $PSScriptRoot '../stage7/installer-smoke.ps1') -ArtifactDir $artifact -EvidenceDir (Join-Path $evidence 'enhanced-smoke') -ExpectedRun $ExpectedRun -ExpectedCommit $ExpectedCommit -ExpectedArtifact $ExpectedArtifact -CandidateVersion rc18 -Extended -LiveRoutes -MigrationMarkerToken $token -NativeServiceProbe $NativeServiceProbe -AwgPeerProbe $AwgPeerProbe -AwgOverlayProbe $AwgOverlayProbe
    $report.enhanced_lifecycle_passed=$true
    Save-GeneratedAwgLogResidue
    Assert-Clean 'after-rc18-purge'
    $report.marker_after_enhanced=Test-Marker
    Save-Evidence
    if(!$report.marker_after_enhanced){throw 'Synthetic registry setting lost during Enhanced lifecycle'}
}catch{
    $report.error=$_.Exception.Message
}finally{
    if($report.original_removed){
        try{
            # If a runtime gate failed, still preserve only the known
            # generated log residue after the candidate's clean removal.
            Save-GeneratedAwgLogResidue
            Assert-Clean
            Install-RC17 'rc17-rollback'
            $report.rc17_reinstalled=$true
            $report.rc17_binary_restored=((Get-FileHash -LiteralPath $client -Algorithm SHA256).Hash -ceq $originalClientHash)
            $report.rc17_service_restored=((Get-Service -Name $service).Status -eq 'Running')
            $report.rc17_service_binary_restored=((Get-FileHash -LiteralPath (Join-Path $target 'AmneziaVPN-service.exe') -Algorithm SHA256).Hash -ceq $originalServiceHash)
            $report.rc17_client_restarted=$true
            Close-TestClient
            $report.marker_after_rollback=Test-Marker
        }catch{$report.rollback_error=$_.Exception.Message}
    }
    $report.passed=(!$report.error -and !$report.rollback_error -and $report.original_sha256_verified -and $report.rollback_provenance_verified -and $report.candidate_sha256_verified -and $report.original_installed -and $report.original_removed -and $report.marker_after_original_removal -and $report.enhanced_lifecycle_passed -and $report.marker_after_enhanced -and $report.rc17_reinstalled -and $report.rc17_binary_restored -and $report.rc17_service_restored -and $report.rc17_service_binary_restored -and $report.rc17_client_restarted -and $report.marker_after_rollback)
    Save-Evidence
    $report|ConvertTo-Json -Depth 6|Out-Host
}
if(!$report.passed){throw 'Migration rehearsal did not pass; inspect migration-report.json'}
Write-Host 'Synthetic RC17 -> RC18 -> RC17 with installed runtime gates passed. No real subscription or tunnel tested.'
