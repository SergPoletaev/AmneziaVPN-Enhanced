$ErrorActionPreference='Stop'
$script:OriginalName='AmneziaVPN_5.1.1.10_windows_x64.exe'
$script:CandidateName='AmneziaVPN-Enhanced_5.1.1.10-rc8_WINDOWS-X64_VM-ONLY.exe'
$script:OriginalHash='58ecdebd470cf74b5db081d18f0ab310d618b17f6defb55ce07804493c129d19'
$script:CandidateHash='a7a9312f7c17a17183d5a74fff0d3eee17f3d039512ab0dd5e82577b63eac911'
$script:ReportPath=Join-Path $PSScriptRoot 'RC8-Test-Report.jsonl'
function Test-PinnedFile([string]$Path,[string]$Expected){
    if(!(Test-Path -LiteralPath $Path -PathType Leaf)){return $false}
    try{return (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash -ieq $Expected}catch{return $false}
}
function Get-InstallState {
    try {
        $roots=@($env:ProgramW6432,$env:ProgramFiles,[Environment]::GetEnvironmentVariable('ProgramFiles(x86)'))|Where-Object {$_}|Select-Object -Unique
        $dirs=@($roots|ForEach-Object {Join-Path $_ 'AmneziaVPN'}|Where-Object {Test-Path -LiteralPath $_})
        $services=@(Get-CimInstance Win32_Service -Filter ('Name="AmneziaVPN-service" OR Name="AmneziaWGTunnel$AmneziaVPN"') -ErrorAction Stop)
        $processes=@(Get-Process -ErrorAction Stop|Where-Object {$_.ProcessName -in @('AmneziaVPN','AmneziaVPN-service','maintenancetool')})
        $uninstall=@()
        foreach($root in @('HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall','HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall','HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall')){
            if(Test-Path -LiteralPath $root){
                $uninstall+=@(Get-ChildItem -LiteralPath $root -ErrorAction Stop|ForEach-Object {Get-ItemProperty -LiteralPath $_.PSPath -ErrorAction Stop}|Where-Object {$_.DisplayName -like '*AmneziaVPN*'})
            }
        }
        $main=@($services|Where-Object Name -eq 'AmneziaVPN-service')
        $tunnel=@($services|Where-Object Name -eq 'AmneziaWGTunnel$AmneziaVPN')
        $kind='occupied'
        if(!$dirs.Count -and !$services.Count -and !$processes.Count -and !$uninstall.Count){$kind='clean'}
        $ownerMatch=$false
        foreach($dir in $dirs){
            $owner=Join-Path $dir '.enhanced-service-owner'
            if(Test-Path -LiteralPath $owner -PathType Leaf){
                $token=[IO.File]::ReadAllText($owner).Trim()
                $record=Get-ItemProperty -LiteralPath 'HKLM:\SYSTEM\CurrentControlSet\Services\AmneziaVPN-service' -Name EnhancedInstallOwner -ErrorAction SilentlyContinue
                if($token -cmatch '^[0-9a-f]{32}$' -and $record.EnhancedInstallOwner -ceq $token -and $main.Count -eq 1 -and $main[0].PathName.Trim('"') -ieq (Join-Path $dir 'AmneziaVPN-service.exe')){
                    $ownerMatch=$true;$kind='enhanced'
                }
            }
        }
        return [pscustomobject]@{kind=$kind;directories=$dirs.Count;services=$services.Count;processes=$processes.Count;uninstall_entries=$uninstall.Count;main_running=($main.Count -eq 1 -and $main[0].State -eq 'Running');tunnel_present=($tunnel.Count -gt 0);owner_match=$ownerMatch}
    } catch {
        return [pscustomobject]@{kind='unknown';directories=-1;services=-1;processes=-1;uninstall_entries=-1;main_running=$false;tunnel_present=$false;owner_match=$false}
    }
}
function Get-Checks {
    return [pscustomobject]@{original_ok=(Test-PinnedFile (Join-Path $PSScriptRoot $script:OriginalName) $script:OriginalHash);candidate_ok=(Test-PinnedFile (Join-Path $PSScriptRoot $script:CandidateName) $script:CandidateHash);state=(Get-InstallState)}
}
function Get-Decision($Checks,[string]$Target) {
    if($Target -notin @('original','candidate')){return 'invalid'}
    if($Checks.state.kind -eq 'unknown'){return 'unknown'}
    if($Target -eq 'original' -and !$Checks.original_ok){return 'bad_original'}
    if($Target -eq 'candidate' -and (!$Checks.original_ok -or !$Checks.candidate_ok)){return 'bad_files'}
    if($Checks.state.kind -ne 'clean'){return 'occupied'}
    return 'ready'
}
function Write-Event([string]$Event,$Checks){
    if($Event -notin @('check','apps_opened','candidate_launch','original_launch','premium_import_ok','locations_ok','tunnel_ok','chat_ok','reconnect_ok','test_failed')){throw 'Invalid event'}
    $row=[ordered]@{schema=1;utc=[DateTime]::UtcNow.ToString('o');event=$Event;original_sha256_ok=[bool]$Checks.original_ok;candidate_sha256_ok=[bool]$Checks.candidate_ok;installation_state=$Checks.state.kind;directory_count=$Checks.state.directories;service_count=$Checks.state.services;process_count=$Checks.state.processes;uninstall_entry_count=$Checks.state.uninstall_entries;service_running=[bool]$Checks.state.main_running;tunnel_service_present=[bool]$Checks.state.tunnel_present;enhanced_owner_match=[bool]$Checks.state.owner_match;working_pc_approved=$false}
    $line=ConvertTo-Json -InputObject $row -Compress
    [IO.File]::AppendAllText($script:ReportPath,$line+[Environment]::NewLine,[Text.UTF8Encoding]::new($false))
}
function Start-PinnedInstaller([string]$Target) {
    $checks=Get-Checks
    $decision=Get-Decision $checks $Target
    if($decision -ne 'ready'){throw "Installer blocked: $decision"}
    if($Target -eq 'original'){$name=$script:OriginalName;try{Write-Event 'original_launch' $checks}catch{Write-Warning 'Report unavailable; recovery is still permitted.'}}else{$name=$script:CandidateName;Write-Event 'candidate_launch' $checks}
    Start-Process -FilePath (Join-Path $PSScriptRoot $name) -WorkingDirectory $PSScriptRoot -PassThru
}
