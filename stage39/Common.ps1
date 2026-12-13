$ErrorActionPreference='Stop'
$script:OriginalName='AmneziaVPN_5.1.1.10_windows_x64.exe'
$script:CandidateName='VoPreN_1.0.0-rc14_WINDOWS-X64_VM-ONLY.exe'
$script:OriginalHash='58ecdebd470cf74b5db081d18f0ab310d618b17f6defb55ce07804493c129d19'
$script:CandidateHash='bd5779112bb182c1ec41cdb29c1506fb2f725a352f9f88386838777bf4bdebdf'
$script:ReportPath=Join-Path $PSScriptRoot 'VoPreN-RC14-Readiness.jsonl'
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
        foreach($dir in $dirs){
            $owner=Join-Path $dir '.enhanced-service-owner'
            if(Test-Path -LiteralPath $owner -PathType Leaf){
                $token=[IO.File]::ReadAllText($owner).Trim()
                $record=Get-ItemProperty -LiteralPath 'HKLM:\SYSTEM\CurrentControlSet\Services\AmneziaVPN-service' -Name EnhancedInstallOwner -ErrorAction SilentlyContinue
                if($token -cmatch '^[0-9a-f]{32}$' -and $record.EnhancedInstallOwner -ceq $token -and $main.Count -eq 1 -and $main[0].PathName.Trim('"') -ieq (Join-Path $dir 'AmneziaVPN-service.exe')){
                    $ownerMatch=$true;$kind='enhanced'
                    $app=Join-Path $dir 'AmneziaVPN.exe'
                    if(Test-Path -LiteralPath $app -PathType Leaf){
                        $product=[Diagnostics.FileVersionInfo]::GetVersionInfo($app).ProductName
                        if($product -ceq 'VoPreN'){$brand='VoPreN'}elseif($product -ceq 'Vopren'){$brand='Vopren'}
                    }
                }
            }
        }
        return [pscustomobject]@{kind=$kind;directories=$dirs.Count;services=$services.Count;processes=$processes.Count;uninstall_entries=$uninstall.Count;main_running=($main.Count -eq 1 -and $main[0].State -eq 'Running');tunnel_present=($tunnel.Count -gt 0);owner_match=$ownerMatch;brand=$brand}
    } catch {
        return [pscustomobject]@{kind='unknown';directories=-1;services=-1;processes=-1;uninstall_entries=-1;main_running=$false;tunnel_present=$false;owner_match=$false;brand='unknown'}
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
    $original=Join-Path $PSScriptRoot $script:OriginalName
    return [pscustomobject]@{
        original_ok=(Test-PinnedFile $original $script:OriginalHash)
        original_signature=(Get-OfficialSignature $original)
        candidate_ok=(Test-PinnedFile (Join-Path $PSScriptRoot $script:CandidateName) $script:CandidateHash)
        state=(Get-InstallState)
        isolation=(Get-IsolationState)
    }
}
function Get-Readiness($c) {
    if(!$c.original_ok -or $c.original_signature -ne 'Valid'){return 'official_installer_not_verified'}
    if(!$c.candidate_ok){return 'candidate_missing_or_invalid'}
    if($c.state.kind -eq 'unknown'){return 'installation_state_unknown'}
    # An enabled Windows feature is not proof that this is a VM, nor
    # that the candidate is authorized on a physical PC.
    return 'files_verified_vm_only'
}
function New-Report($c) {
    [ordered]@{
        schema=1;candidate_version='rc14';rollback_version='5.1.1.10'
        utc=[DateTime]::UtcNow.ToString('o');readiness=(Get-Readiness $c)
        official_sha256_ok=[bool]$c.original_ok;official_signature=$c.original_signature
        candidate_sha256_ok=[bool]$c.candidate_ok;installation_state=$c.state.kind
        installed_brand=$c.state.brand;service_running=[bool]$c.state.main_running
        tunnel_service_present=[bool]$c.state.tunnel_present
        sandbox=$c.isolation.sandbox;hyperv=$c.isolation.hyperv
        virtualization_firmware=$c.isolation.virtualization_firmware
        hypervisor_present=$c.isolation.hypervisor_present
        working_pc_approved=$false;premium_verified=$false
    }
}
