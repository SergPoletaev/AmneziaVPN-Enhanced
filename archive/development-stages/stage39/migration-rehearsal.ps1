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
$report=[ordered]@{schema=1;candidate_run=49141304364;candidate_artifact=16688239571;candidate_sha256='bd5779112bb182c1ec41cdb29c1506fb2f725a352f9f88386838777bf4bdebdf';official_release='5.1.1.10';original_sha256_verified=$false;original_signature_valid=$false;candidate_sha256_verified=$false;original_installed=$false;original_client_started=$false;original_removed=$false;marker_after_original_removal=$false;enhanced_lifecycle_passed=$false;marker_after_enhanced=$false;official_reinstalled=$false;official_binary_restored=$false;official_service_restored=$false;official_service_binary_restored=$false;official_client_restarted=$false;marker_after_rollback=$false;passed=$false;actual_subscription_restore_verified=$false;actual_tunnel_verified=$false;working_pc_approved=$false;error=$null;rollback_error=$null}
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
function Assert-OfficialService {
    $s=Get-CimInstance Win32_Service -Filter "Name='AmneziaVPN-service'"
    if(!$s -or $s.PathName.Trim('"') -ne (Join-Path $target 'AmneziaVPN-service.exe')){throw 'Unexpected official service path'}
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
function Install-Official([string]$label){
    Assert-Clean
    Invoke-Installer $original ('--root "'+$target+'" --accept-licenses --default-answer --confirm-command install') $label
    foreach($file in @($client,$maint,(Join-Path $target 'AmneziaVPN-service.exe'))){if(!(Test-Path -LiteralPath $file -PathType Leaf)){throw 'Official install missing binary'}}
    if((Get-AuthenticodeSignature -LiteralPath $client).Status -ne 'Valid'){throw 'Official installed client signature invalid'}
    Assert-OfficialService
    Test-Client
}
$originalClientHash=$null
$originalServiceHash=$null
try{
    Save-Evidence
    Assert-Clean
    Assert-Hash $original '58ecdebd470cf74b5db081d18f0ab310d618b17f6defb55ce07804493c129d19'
    $report.original_sha256_verified=$true
    $sig=Get-AuthenticodeSignature -LiteralPath $original
    if($sig.Status -ne 'Valid'){throw 'Official installer Authenticode is not valid'}
    $report.original_signature_valid=$true
    $candidate=Join-Path $artifact 'VoPreN_1.0.0-rc14_WINDOWS-X64_VM-ONLY.exe'
    Assert-Hash $candidate $report.candidate_sha256
    $report.candidate_sha256_verified=$true
    Save-Evidence
    Install-Official 'official-install'
    $report.original_installed=$true
    $report.original_client_started=$true
    $originalClientHash=(Get-FileHash -LiteralPath $client -Algorithm SHA256).Hash
    $originalServiceHash=(Get-FileHash -LiteralPath (Join-Path $target 'AmneziaVPN-service.exe') -Algorithm SHA256).Hash
    Close-TestClient
    if(!(Test-Path -LiteralPath $reg)){New-Item -Path $reg|Out-Null}
    New-ItemProperty -LiteralPath $reg -Name $marker -PropertyType String -Value $token -Force|Out-Null
    Save-Evidence
    Invoke-Installer $maint '--default-answer --confirm-command purge' 'official-remove'
    for($i=0;$i -lt 30;$i++){if(!(Test-Path -LiteralPath $target) -and !(Get-Service -Name $service,$tunnel -ErrorAction SilentlyContinue)){break};Start-Sleep -Seconds 1}
    Assert-Clean
    $report.original_removed=$true
    $report.marker_after_original_removal=Test-Marker
    Save-Evidence
    if(!$report.marker_after_original_removal){throw 'Synthetic registry setting lost during official removal'}
    & (Join-Path $PSScriptRoot '../stage7/installer-smoke.ps1') -ArtifactDir $artifact -EvidenceDir (Join-Path $evidence 'enhanced-smoke') -ExpectedRun 49141304364 -ExpectedCommit 'c53de9a44b85f37fbb83295795947488ae3d657e' -ExpectedArtifact 16688239571 -CandidateVersion rc14 -Extended -MigrationMarkerToken $token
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
            Install-Official 'official-rollback'
            $report.official_reinstalled=$true
            $report.official_binary_restored=((Get-FileHash -LiteralPath $client -Algorithm SHA256).Hash -ceq $originalClientHash)
            $report.official_service_restored=((Get-Service -Name $service).Status -eq 'Running')
            $report.official_service_binary_restored=((Get-FileHash -LiteralPath (Join-Path $target 'AmneziaVPN-service.exe') -Algorithm SHA256).Hash -ceq $originalServiceHash)
            $report.official_client_restarted=$true
            Close-TestClient
            $report.marker_after_rollback=Test-Marker
        }catch{$report.rollback_error=$_.Exception.Message}
    }
    $report.passed=(!$report.error -and !$report.rollback_error -and $report.original_sha256_verified -and $report.original_signature_valid -and $report.candidate_sha256_verified -and $report.original_installed -and $report.original_removed -and $report.marker_after_original_removal -and $report.enhanced_lifecycle_passed -and $report.marker_after_enhanced -and $report.official_reinstalled -and $report.official_binary_restored -and $report.official_service_restored -and $report.official_service_binary_restored -and $report.official_client_restarted -and $report.marker_after_rollback)
    Save-Evidence
    $report|ConvertTo-Json -Depth 6|Out-Host
}
if(!$report.passed){throw 'Migration rehearsal did not pass; inspect migration-report.json'}
Write-Host 'Synthetic official -> RC14 -> official rehearsal passed. No real subscription or tunnel tested.'
