param([Parameter(Mandatory)][string]$Maintenance,[Parameter(Mandatory)][string]$Evidence)
$ErrorActionPreference='Stop'
if($env:GITHUB_ACTIONS -ne 'true' -or $env:RUNNER_ENVIRONMENT -ne 'github-hosted' -or $env:RUNNER_OS -ne 'Windows' -or $env:GITHUB_REPOSITORY -ne 'SergPoletaev/AmneziaVPN-Enhanced'){throw 'Disposable Windows CI only'}
$exe=(Resolve-Path -LiteralPath $Maintenance).Path
$result=[ordered]@{registry_identity_passed=$false;modify=$null;uninstall=$null;interactive_confirmation_tested=$false;windows11_settings_tested=$false;launch_context='external-system32'}
function Save-Evidence { $result|ConvertTo-Json -Depth 5|Set-Content -LiteralPath $Evidence -Encoding utf8 }
function Parse-RegisteredCommand([string]$command) {
    if(!$command){throw 'Missing registered maintenance command'}
    $prefix='"'+$exe+'"'
    if($command.StartsWith($prefix,[StringComparison]::OrdinalIgnoreCase)){
        $argsText=$command.Substring($prefix.Length).Trim()
    } elseif(!$exe.Contains(' ') -and $command.StartsWith($exe,[StringComparison]::OrdinalIgnoreCase)){
        $argsText=$command.Substring($exe.Length).Trim()
    } else {throw 'Registered maintenance command does not reference installed executable'}
    # No arbitrary execution, unattended purge or automatic confirmation.
    if($argsText -notmatch '^(?:(?:--(?:manage-packages|uninstall|updater|verbose|start-package-manager|start-uninstaller|start-updater|show-virtual-components)|-v)\s*)*$'){
        throw ('Unexpected maintenance GUI arguments: '+$argsText)
    }
    return $argsText
}
function Test-Launch([string]$command,[string]$label) {
    $arguments=Parse-RegisteredCommand $command
    $params=@{FilePath=$exe;WorkingDirectory=(Join-Path $env:SystemRoot 'System32');PassThru=$true}
    if($arguments){$params.ArgumentList=$arguments}
    $p=Start-Process @params
    try {
        Start-Sleep -Seconds 8
        $p.Refresh()
        $running=@(Get-Process -Name 'maintenancetool' -ErrorAction SilentlyContinue|Where-Object {$_.Path -eq $exe})
        $window=@($running|Where-Object {$_.MainWindowHandle -ne 0}).Count -gt 0
        $entry=[ordered]@{arguments=$arguments;initial_process_exited=$p.HasExited;initial_exit_code=if($p.HasExited){$p.ExitCode}else{$null};matching_processes=$running.Count;window_observed=$window}
        $result[$label]=$entry
        Save-Evidence
        if(!$running.Count -or !$window){throw "$label registered command did not present a persistent GUI from external working directory"}
        # Process survival is a startup check, not evidence that the wizard
        # is visible/usable on a real Windows desktop or can finish uninstall.
        foreach($q in $running){
            if($q.MainWindowHandle -ne 0){[void]$q.CloseMainWindow()}
        }
        Start-Sleep -Seconds 2
        foreach($q in @(Get-Process -Name 'maintenancetool' -ErrorAction SilentlyContinue|Where-Object {$_.Path -eq $exe})){
            Stop-Process -Id $q.Id -Force
            [void]$q.WaitForExit(5000)
        }
        if(!(Test-Path -LiteralPath $exe) -or !(Get-Service 'AmneziaVPN-service' -ErrorAction SilentlyContinue)){throw 'Maintenance startup unexpectedly removed installation'}
    } finally { $p.Dispose() }
}
try {
    $roots=@('HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*','HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*','HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*')
    $entries=@(Get-ItemProperty -Path $roots -ErrorAction SilentlyContinue|Where-Object {$_.UninstallString -and $_.UninstallString.IndexOf($exe,[StringComparison]::OrdinalIgnoreCase) -ge 0})
    if($entries.Count -ne 1){throw "Expected one registered maintenance entry; got $($entries.Count)"}
    $entry=$entries[0]
    $result.modify_command=$entry.ModifyPath
    $result.uninstall_command=$entry.UninstallString
    $result.install_location=$entry.InstallLocation
    $result.display_name=$entry.DisplayName
    $result.display_version=$entry.DisplayVersion
    $result.publisher=$entry.Publisher
    Save-Evidence
    if($entry.DisplayName -cne 'VoPreN' -or $entry.Publisher -cne 'VoPreN' -or $entry.DisplayVersion -notmatch '^1\.0\.0(?:[.-].*)?$'){throw 'Installed-app registry identity mismatch'}
    $result.registry_identity_passed=$true
    Save-Evidence
    # ModifyPath is optional for a standalone product; Windows only needs UninstallString.
    if ($entry.ModifyPath) { Test-Launch $entry.ModifyPath 'modify' }
    Test-Launch $entry.UninstallString 'uninstall'
    Write-Host 'Registered VoPreN identity and maintenance startup checks passed; no interactive uninstall was confirmed.'
}finally{Save-Evidence}
