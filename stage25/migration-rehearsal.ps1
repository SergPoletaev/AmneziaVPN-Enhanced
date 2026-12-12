param([Parameter(Mandatory)][string]$OriginalInstaller,[Parameter(Mandatory)][string]$ArtifactDir,[Parameter(Mandatory)][string]$EvidenceDir)
$ErrorActionPreference='Stop'
$ProgressPreference='SilentlyContinue'
if($env:GITHUB_ACTIONS -ne 'true' -or $env:RUNNER_ENVIRONMENT -ne 'github-hosted' -or $env:RUNNER_OS -ne 'Windows' -or $env:GITHUB_REPOSITORY -ne 'SergPoletaev/AmneziaVPN-Enhanced'){throw 'Disposable GitHub-hosted Windows runner only'}
$admin=[Security.Principal.WindowsPrincipal]::new([Security.Principal.WindowsIdentity]::GetCurrent())
if(!$admin.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)){throw 'Administrator required on CI runner'}
$original=(Resolve-Path -LiteralPath $OriginalInstaller).Path
$artifact=(Resolve-Path -LiteralPath $ArtifactDir).Path
New-Item -ItemType Directory -Path $EvidenceDir -Force|Out-Null
$evidence=(Resolve-Path -LiteralPath $EvidenceDir).Path
$target=Join-Path $env:ProgramFiles 'AmneziaVPN'
$client=Join-Path $target 'AmneziaVPN.exe'
$maint=Join-Path $target 'maintenancetool.exe'
$service='AmneziaVPN-service'
$tunnel='AmneziaWGTunnel$AmneziaVPN'
$reg='HKCU:\Software\AmneziaVPN.ORG\AmneziaVPN'
$marker='EnhancedMigrationSyntheticMarker'
$token=[Guid]::NewGuid().ToString('N')
$report=[ordered]@{schema=1;candidate_run=48900319986;candidate_artifact=16585385307;candidate_sha256='46de5758158164821c7438b57969237df8612cd1af7b5ad46ad6459411e8643a';rollback_release='RC9';original_sha256_verified=$false;rollback_owner_verified=$false;candidate_sha256_verified=$false;original_installed=$false;original_client_started=$false;original_removed=$false;marker_after_original_removal=$false;enhanced_lifecycle_passed=$false;marker_after_enhanced=$false;rc9_reinstalled=$false;rc9_binary_restored=$false;rc9_service_restored=$false;rc9_client_restarted=$false;marker_after_rollback=$false;passed=$false;actual_subscription_restore_verified=$false;actual_tunnel_verified=$false;working_pc_approved=$false;error=$null;rollback_error=$null}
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
        if($p.ExitCode -ne 0){throw "$label exited $($p.ExitCode)"}
    }finally{$p.Dispose()}
}
function Assert-Clean {
    $x86=[Environment]::GetEnvironmentVariable('ProgramFiles(x86)')
    if((Test-Path -LiteralPath $target) -or ($x86 -and (Test-Path -LiteralPath (Join-Path $x86 'AmneziaVPN'))) -or (Get-Service -Name $service,$tunnel -ErrorAction SilentlyContinue) -or (Get-Process -Name 'AmneziaVPN','AmneziaVPN-service' -ErrorAction SilentlyContinue)){throw 'Not a clean install state; no forced cleanup'}
}
function Assert-RC9Service {
    $s=Get-CimInstance Win32_Service -Filter "Name='AmneziaVPN-service'"
    if(!$s -or $s.PathName.Trim('"') -ne (Join-Path $target 'AmneziaVPN-service.exe')){throw 'Unexpected rollback service path'}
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
function Install-RC9([string]$label){
    Assert-Clean
    Invoke-Installer $original ('--root "'+$target+'" --accept-licenses --default-answer --auto-answer enhanced.vm=Ok --confirm-command install') $label
    foreach($file in @($client,$maint,(Join-Path $target 'AmneziaVPN-service.exe'))){if(!(Test-Path -LiteralPath $file -PathType Leaf)){throw 'RC9 install missing binary'}}
    $owner=Join-Path $target '.enhanced-service-owner'
    if(!(Test-Path -LiteralPath $owner -PathType Leaf)){throw 'Missing RC9 owner marker'}
    $owned=[IO.File]::ReadAllText($owner).Trim()
    $registered=(Get-ItemProperty -LiteralPath 'HKLM:\SYSTEM\CurrentControlSet\Services\AmneziaVPN-service' -Name EnhancedInstallOwner).EnhancedInstallOwner
    if($owned -cnotmatch '^[0-9a-f]{32}$' -or $owned -cne $registered){throw 'RC9 ownership mismatch'}
    if([Diagnostics.FileVersionInfo]::GetVersionInfo($client).ProductName -cne 'Vopren'){throw 'Unexpected RC9 product metadata'}
    $report.rollback_owner_verified=$true
    Assert-RC9Service
    Test-Client
}
$originalClientHash=$null
try{
    Save-Evidence
    Assert-Clean
    Assert-Hash $original 'e803e79d8b265d5a2bb9dc3a03c5e49e894d3de3cc1bed40e8c47fde2d563e15'
    $report.original_sha256_verified=$true
    $candidate=Join-Path $artifact 'VoPreN_1.0.0-rc10_WINDOWS-X64_VM-ONLY.exe'
    Assert-Hash $candidate $report.candidate_sha256
    $report.candidate_sha256_verified=$true
    Save-Evidence
    Install-RC9 'rc9-install'
    $report.original_installed=$true
    $report.original_client_started=$true
    $originalClientHash=(Get-FileHash -LiteralPath $client -Algorithm SHA256).Hash
    Close-TestClient
    if(!(Test-Path -LiteralPath $reg)){New-Item -Path $reg|Out-Null}
    New-ItemProperty -LiteralPath $reg -Name $marker -PropertyType String -Value $token -Force|Out-Null
    Save-Evidence
    Invoke-Installer $maint '--default-answer --confirm-command purge' 'rc9-remove'
    for($i=0;$i -lt 30;$i++){if(!(Test-Path -LiteralPath $target) -and !(Get-Service -Name $service,$tunnel -ErrorAction SilentlyContinue)){break};Start-Sleep -Seconds 1}
    Assert-Clean
    $report.original_removed=$true
    $report.marker_after_original_removal=Test-Marker
    Save-Evidence
    if(!$report.marker_after_original_removal){throw 'Synthetic registry setting lost during rollback-client removal'}
    & (Join-Path $PSScriptRoot '../stage7/installer-smoke.ps1') -ArtifactDir $artifact -EvidenceDir (Join-Path $evidence 'enhanced-smoke') -ExpectedRun 48900319986 -ExpectedCommit '44b283d9e9d128dfb214af8a05fb9ab8966a5fef' -ExpectedArtifact 16585385307 -CandidateVersion rc10 -Extended -MigrationMarkerToken $token
    $report.enhanced_lifecycle_passed=$true
    $report.marker_after_enhanced=Test-Marker
    Save-Evidence
    if(!$report.marker_after_enhanced){throw 'Synthetic registry setting lost during Enhanced lifecycle'}
}catch{
    $report.error=$_.Exception.Message
}finally{
    if($report.original_removed){
        try{
            Assert-Clean
            Install-RC9 'rc9-rollback'
            $report.rc9_reinstalled=$true
            $report.rc9_binary_restored=((Get-FileHash -LiteralPath $client -Algorithm SHA256).Hash -ceq $originalClientHash)
            $report.rc9_service_restored=((Get-Service -Name $service).Status -eq 'Running')
            $report.rc9_client_restarted=$true
            Close-TestClient
            $report.marker_after_rollback=Test-Marker
        }catch{$report.rollback_error=$_.Exception.Message}
    }
    $report.passed=(!$report.error -and !$report.rollback_error -and $report.original_sha256_verified -and $report.rollback_owner_verified -and $report.candidate_sha256_verified -and $report.original_installed -and $report.original_removed -and $report.marker_after_original_removal -and $report.enhanced_lifecycle_passed -and $report.marker_after_enhanced -and $report.rc9_reinstalled -and $report.rc9_binary_restored -and $report.rc9_service_restored -and $report.rc9_client_restarted -and $report.marker_after_rollback)
    Save-Evidence
    $report|ConvertTo-Json -Depth 6|Out-Host
}
if(!$report.passed){throw 'Migration rehearsal did not pass; inspect migration-report.json'}
Write-Host 'Synthetic RC9 -> RC10 -> RC9 rehearsal passed. No real subscription or tunnel tested.'
