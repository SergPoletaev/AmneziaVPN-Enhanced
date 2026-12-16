$ErrorActionPreference='Stop'
$script:OriginalName='AmneziaVPN_5.1.1.10_windows_x64.exe'
$script:CandidateName='VoPreN_1.0.0-rc14_WINDOWS-X64_VM-ONLY.exe'
$script:OriginalHash='58ecdebd470cf74b5db081d18f0ab310d618b17f6defb55ce07804493c129d19'
$script:CandidateHash='bd5779112bb182c1ec41cdb29c1506fb2f725a352f9f88386838777bf4bdebdf'
$script:ReportPath=Join-Path $PSScriptRoot 'VoPreN-RC14-Readiness.jsonl'
$script:InstallerDir=$PSScriptRoot
$script:RollbackName='VoPreN_1.0.0-rc11_WINDOWS-X64_VM-ONLY.exe'
$script:RollbackHash='623902e88ad7ec1177fd1b4110b1f2a5d880e09f577adf53c4635b2e10feb699'
$script:RecoveryHash='8a3def57c53520e2eac76f5cbe219795753f669283eb2fc2e4a1010c07030a08'
function Test-PinnedFile([string]$Path,[string]$Expected){
    if(!(Test-Path -LiteralPath $Path -PathType Leaf)){return $false}
    try{return (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash -ieq $Expected}catch{return $false}
}
function Get-InstallState {
    try {
        $roots=@($env:ProgramW6432,$env:ProgramFiles,[Environment]::GetEnvironmentVariable('ProgramFiles(x86)'))|Where-Object {$_}|Select-Object -Unique
        $dirs=@($roots|ForEach-Object { Join-Path $_ 'AmneziaVPN'; Join-Path $_ 'VoPreN' }|Select-Object -Unique|Where-Object {Test-Path -LiteralPath $_})
        $services=@(Get-CimInstance Win32_Service -Filter ('Name="AmneziaVPN-service" OR Name="AmneziaWGTunnel$AmneziaVPN"') -ErrorAction Stop)
        $processes=@(Get-Process -ErrorAction Stop|Where-Object {$_.ProcessName -in @('AmneziaVPN','AmneziaVPN-service','maintenancetool')})
        $uninstall=@()
        foreach($root in @('HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall','HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall','HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall')){
            if(Test-Path -LiteralPath $root){
                $uninstall+=@(Get-ChildItem -LiteralPath $root -ErrorAction Stop|ForEach-Object {Get-ItemProperty -LiteralPath $_.PSPath -ErrorAction Stop}|Where-Object {($_.DisplayName -like '*AmneziaVPN*' -or $_.DisplayName -like '*Vopren*')})
            }
        }
        $main=@($services|Where-Object Name -eq 'AmneziaVPN-service')
        $tunnel=@($services|Where-Object Name -eq 'AmneziaWGTunnel$AmneziaVPN')
        $kind='occupied'
        $brand='unknown'
        if(!$dirs.Count -and !$services.Count -and !$processes.Count -and !$uninstall.Count){$kind='clean'}
        $ownerMatch=$false
        $version='unknown'
        foreach($dir in $dirs){
            $owner=Join-Path $dir '.enhanced-service-owner'
            if(Test-Path -LiteralPath $owner -PathType Leaf){
                $token=[IO.File]::ReadAllText($owner).Trim()
                $record=Get-ItemProperty -LiteralPath 'HKLM:\SYSTEM\CurrentControlSet\Services\AmneziaVPN-service' -Name EnhancedInstallOwner -ErrorAction SilentlyContinue
                if($token -cmatch '^[0-9a-f]{32}$' -and $record.EnhancedInstallOwner -ceq $token -and $main.Count -eq 1 -and $main[0].PathName.Trim('"') -ieq (Join-Path $dir 'AmneziaVPN-service.exe')){
                    $ownerMatch=$true;$kind='enhanced'
                    $app=Join-Path $dir 'AmneziaVPN.exe'
                    if(Test-Path -LiteralPath $app -PathType Leaf){
                        $vi=[Diagnostics.FileVersionInfo]::GetVersionInfo($app)
                        $product=$vi.ProductName
                        if($vi.ProductVersion -match '^[0-9A-Za-z. +_-]{1,64}$'){$version=$vi.ProductVersion}
                        if($product -ceq 'VoPreN'){$brand='VoPreN'}elseif($product -ceq 'Vopren'){$brand='Vopren'}
                    }
                }
            }
        }
        return [pscustomobject]@{kind=$kind;directories=$dirs.Count;services=$services.Count;processes=$processes.Count;uninstall_entries=$uninstall.Count;main_running=($main.Count -eq 1 -and $main[0].State -eq 'Running');tunnel_present=($tunnel.Count -gt 0);owner_match=$ownerMatch;brand=$brand;version=$version}
    } catch {
        return [pscustomobject]@{kind='unknown';directories=-1;services=-1;processes=-1;uninstall_entries=-1;main_running=$false;tunnel_present=$false;owner_match=$false;brand='unknown';version='unknown'}
    }
}
# Read-only readiness. No registry writes, network changes or installation.
function Get-OfficialSignature([string]$Path) {
    if (!(Test-PinnedFile $Path $script:OriginalHash)) {return 'not_verified'}
    try {return [string](Get-AuthenticodeSignature -LiteralPath $Path).Status} catch {return 'unknown'}
}
function Get-IsolationState {
    $sandbox='unknown';$hyperv='unknown';$virtualization='unknown';$hypervisor='unknown'
    try {
        $f=Get-WindowsOptionalFeature -Online -FeatureName Containers-DisposableClientVM -ErrorAction Stop
        $sandbox=[string]$f.State
    }catch{}
    try {
        $f=Get-WindowsOptionalFeature -Online -FeatureName Microsoft-Hyper-V-All -ErrorAction Stop
        $hyperv=[string]$f.State
    }catch{}
    try {
        $cpu=@(Get-CimInstance Win32_Processor -ErrorAction Stop)
        if ($cpu.Count -and !(@($cpu|Where-Object {$null -eq $_.VirtualizationFirmwareEnabled}).Count)) {
            $virtualization=if(@($cpu|Where-Object {!$_.VirtualizationFirmwareEnabled}).Count){'false'}else{'true'}
        }
        $sys=Get-CimInstance Win32_ComputerSystem -ErrorAction Stop
        if($null -ne $sys.HypervisorPresent){$hypervisor=[string]([bool]$sys.HypervisorPresent)}
    }catch{}
    return [pscustomobject]@{sandbox=$sandbox;hyperv=$hyperv;virtualization_firmware=$virtualization;hypervisor_present=$hypervisor}
}
function Get-Checks {
    $original=Join-Path $script:InstallerDir $script:OriginalName
    return [pscustomobject]@{
        original_ok=(Test-PinnedFile $original $script:OriginalHash)
        original_signature=(Get-OfficialSignature $original)
        rollback_ok=(Test-PinnedFile (Join-Path $script:InstallerDir $script:RollbackName) $script:RollbackHash)
        candidate_ok=(Test-PinnedFile (Join-Path $script:InstallerDir $script:CandidateName) $script:CandidateHash)
        recovery_ok=(Test-PinnedFile (Join-Path $PSScriptRoot 'Recovery\VoPreN-RC14-Recovery.exe') $script:RecoveryHash)
        state=(Get-InstallState)
        isolation=(Get-IsolationState)
    }
}
function Get-Readiness($c) {
    if(!$c.rollback_ok){return 'rc11_rollback_missing_or_invalid'}
    if(!$c.candidate_ok){return 'rc14_missing_or_invalid'}
    if(!$c.recovery_ok){return 'recovery_missing_or_invalid'}
    if($c.state.kind -eq 'unknown'){return 'installation_state_unknown'}
    return 'files_verified_vm_only'
}
function New-Report($c) {
    [ordered]@{
        schema=2;assistant_version=2;candidate_version='rc14';rollback_version='rc11'
        utc=[DateTime]::UtcNow.ToString('o');readiness=(Get-Readiness $c)
        official_sha256_ok=[bool]$c.original_ok;official_signature=$c.original_signature
        rc11_sha256_ok=[bool]$c.rollback_ok;candidate_sha256_ok=[bool]$c.candidate_ok;recovery_sha256_ok=[bool]$c.recovery_ok
        installation_state=$c.state.kind;installed_brand=$c.state.brand;installed_version=$c.state.version
        service_running=[bool]$c.state.main_running;tunnel_service_present=[bool]$c.state.tunnel_present
        sandbox=$c.isolation.sandbox;hyperv=$c.isolation.hyperv
        virtualization_firmware=$c.isolation.virtualization_firmware;hypervisor_present=$c.isolation.hypervisor_present
        working_pc_approved=$false;premium_verified=$false
    }
}
