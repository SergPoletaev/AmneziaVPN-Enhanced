param([switch]$SelfTest)
$ErrorActionPreference='Stop'
function Format-Command([string]$Command) {
    if(!$Command){return @{present=$false}}
    if($Command -match '^\s*"([^"]+)"\s*(.*)$'){$exe=$Matches[1];$arguments=$Matches[2]}
    elseif($Command -match '^\s*(.+?\.exe)(?:\s+(.*))?$'){$exe=$Matches[1];$arguments=$Matches[2]}
    else{return @{present=$true;parsed=$false}}
    $known=@('--manage-packages','--uninstall','--updater','--verbose','--start-package-manager','--start-uninstaller','--start-updater','--show-virtual-components','-v')
    $flags=@($arguments -split '\s+'|Where-Object {$_})
    return @{present=$true;parsed=$true;executable=[IO.Path]::GetFileName($exe);exists=(Test-Path -LiteralPath $exe -PathType Leaf);quoted=$Command.TrimStart().StartsWith('"');known_flags=@($flags|Where-Object {$_ -in $known});other_argument_count=@($flags|Where-Object {$_ -notin $known}).Count}
}
if($SelfTest){
    $r=Format-Command '"C:\Program Files\AmneziaVPN\maintenancetool.exe" --uninstall --secret=value'
    if(!$r.parsed -or !$r.quoted -or $r.executable -ne 'maintenancetool.exe' -or $r.other_argument_count -ne 1 -or $r.known_flags[0] -ne '--uninstall' -or ($r|ConvertTo-Json).Contains('secret')){throw 'Command redaction failed'}
    Write-Host 'Maintenance command parser self-test passed'
    return
}
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
[Windows.Forms.Application]::EnableVisualStyles()
$report=[ordered]@{schema=1;utc=[DateTime]::UtcNow.ToString('o');entries=@();events=@();trace_errors=@();notes='Read-only observation. No uninstall command executed by helper. No raw command lines, paths, usernames, keys or IPs.'}
$roots=@('HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*','HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*','HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*')
foreach($entry in @(Get-ItemProperty $roots -ErrorAction SilentlyContinue|Where-Object {$_.DisplayName -in @('VoPreN','AmneziaVPN','Vopren')})){
    $report.entries+=@{name=$entry.DisplayName;version=$entry.DisplayVersion;modify=(Format-Command $entry.ModifyPath);uninstall=(Format-Command $entry.UninstallString);no_modify=$entry.NoModify;no_remove=$entry.NoRemove}
}
$report.service_running=[bool](Get-Service 'AmneziaVPN-service' -ErrorAction SilentlyContinue|Where-Object Status -eq Running)
$traceId='VoPreN-maint-'+[Guid]::NewGuid().ToString('N')
$subscriptions=@()
foreach($kind in @('Start','Stop')){
    try {
        $id="$traceId-$kind"
        $query="SELECT * FROM Win32_Process"+$kind+"Trace WHERE ProcessName = 'maintenancetool.exe' OR ProcessName = 'maintenancetool.tmp' OR ProcessName = 'cmd.exe' OR ProcessName = 'conhost.exe'"
        Register-CimIndicationEvent -Query $query -SourceIdentifier $id|Out-Null
        $subscriptions+=$id
    }catch{$report.trace_errors+=("$kind trace unavailable")}
}
$form=[Windows.Forms.Form]::new()
$form.Text='VoPreN — диагностика обслуживания'
$form.ClientSize=[Drawing.Size]::new(590,240)
$form.StartPosition='CenterScreen'
$label=[Windows.Forms.Label]::new();$label.SetBounds(16,15,558,105)
$label.Text="Откройте «Установленные приложения» и нажмите «Изменить» у VoPreN. Если мастер остался открыт, отмените его. НЕ подтверждайте удаление. Затем нажмите «Сохранить отчёт». VPN можно оставить подключённым."
$form.Controls.Add($label)
$open=[Windows.Forms.Button]::new();$open.Text='Открыть приложения Windows';$open.SetBounds(16,125,270,34);$form.Controls.Add($open)
$save=[Windows.Forms.Button]::new();$save.Text='Сохранить отчёт';$save.SetBounds(304,125,270,34);$form.Controls.Add($save)
$status=[Windows.Forms.Label]::new();$status.SetBounds(16,178,558,50);$form.Controls.Add($status)
function Collect {
    foreach($id in $subscriptions){
        foreach($e in @(Get-Event -SourceIdentifier $id -ErrorAction SilentlyContinue)){
            $p=$e.SourceEventArgs.NewEvent
            if($report.events.Count -lt 300){
                $report.events+=@{utc=$e.TimeGenerated.ToUniversalTime().ToString('o');kind=($id.Split('-')[-1]);name=[string]$p.ProcessName;pid=[int]$p.ProcessID;parent_pid=[int]$p.ParentProcessID;exit_status=$p.ExitStatus}
            }
            Remove-Event -EventIdentifier $e.EventIdentifier -ErrorAction SilentlyContinue
        }
    }
    $status.Text="Записей: $($report.events.Count); доступных подписок: $($subscriptions.Count)/2. Если 0/2, трассировка недоступна; данные реестра всё равно сохраняются."
}
$timer=[Windows.Forms.Timer]::new();$timer.Interval=250;$timer.Add_Tick({Collect})
$open.Add_Click({Start-Process 'ms-settings:appsfeatures'})
$save.Add_Click({
    try{Collect;$path=Join-Path $PSScriptRoot ('VoPreN-Maintenance-'+[DateTime]::Now.ToString('yyyyMMdd-HHmmss')+'.json');$report|ConvertTo-Json -Depth 7|Set-Content -LiteralPath $path -Encoding utf8;$status.Text='Сохранён: '+[IO.Path]::GetFileName($path)}
    catch{$status.Text='Не удалось записать отчёт.'}
})
try{$timer.Start();[void]$form.ShowDialog()}finally{$timer.Stop();$timer.Dispose();foreach($id in $subscriptions){Unregister-Event -SourceIdentifier $id -ErrorAction SilentlyContinue;Get-Event -SourceIdentifier $id -ErrorAction SilentlyContinue|Remove-Event -ErrorAction SilentlyContinue};$form.Dispose()}
