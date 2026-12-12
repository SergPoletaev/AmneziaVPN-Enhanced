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
# Retain only maintenance roots and their descendants. Other process
# events are examined in memory, not written to the diagnostic.
function Select-MaintenanceEvents($Events,$Tracked) {
    foreach($e in @($Events|Sort-Object utc, @{Expression={if($_.kind -eq 'Start'){0}else{1}}})){
        $pidKey=[string]$e.pid
        $parentKey=[string]$e.parent_pid
        if($e.kind -eq 'Start'){
            # A reused PID must not inherit the former process's identity.
            $Tracked.Remove($pidKey)
            if($e.name -match '^maintenancetool(?:[._-][a-z0-9_-]+)*\.exe$|^maintenancetool\.tmp$' -or $Tracked.ContainsKey($parentKey)){
                $Tracked[$pidKey]=@{name=$e.name;running=$true}
                $e
            }
        }elseif($Tracked.ContainsKey($pidKey)){
            $Tracked[$pidKey].running=$false
            $e
        }
    }
}
if($SelfTest){
    $r=Format-Command '"C:\Program Files\AmneziaVPN\maintenancetool.exe" --uninstall --secret=value'
    if(!$r.parsed -or !$r.quoted -or $r.executable -ne 'maintenancetool.exe' -or $r.other_argument_count -ne 1 -or $r.known_flags[0] -ne '--uninstall' -or ($r|ConvertTo-Json).Contains('secret')){throw 'Command redaction failed'}
    $tracked=@{}
    $fixture=@(
        @{utc='01';kind='Start';name='maintenancetool.exe';pid=10;parent_pid=9}
        @{utc='02';kind='Start';name='tasklist.exe';pid=11;parent_pid=10}
        @{utc='03';kind='Start';name='conhost.exe';pid=12;parent_pid=11}
        @{utc='04';kind='Start';name='unrelated.exe';pid=20;parent_pid=1}
        @{utc='05';kind='Stop';name='tasklist.exe';pid=11;parent_pid=0;exit_status=0}
        @{utc='06';kind='Stop';name='maintenancetool.exe';pid=10;parent_pid=0;exit_status=5}
        @{utc='07';kind='Start';name='unrelated.exe';pid=10;parent_pid=1}
    )
    # Use PSCustomObject for reliable sorting by property names on PS 5.1.
    $selected=@(Select-MaintenanceEvents @($fixture|ForEach-Object {[pscustomobject]$_}) $tracked)
    if($selected.Count -ne 5 -or @($selected|Where-Object name -eq 'unrelated.exe').Count -or $tracked.ContainsKey('10') -or $tracked['11'].running){throw 'Process-tree filtering failed'}
    Write-Host 'Maintenance command parser and process-tree self-tests passed'
    return
}
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
[Windows.Forms.Application]::EnableVisualStyles()
$report=[ordered]@{schema=2;utc=[DateTime]::UtcNow.ToString('o');entries=@();events=@();trace_errors=@();snapshots=@();application_events=@();notes='Read-only observation. Only maintenance process-tree events retained; no raw command lines, paths, usernames, keys or IPs.'}
$roots=@('HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*','HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*','HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*')
foreach($entry in @(Get-ItemProperty $roots -ErrorAction SilentlyContinue|Where-Object {$_.DisplayName -in @('VoPreN','AmneziaVPN','Vopren')})){
    $report.entries+=@{name=$entry.DisplayName;version=$entry.DisplayVersion;modify=(Format-Command $entry.ModifyPath);uninstall=(Format-Command $entry.UninstallString);no_modify=$entry.NoModify;no_remove=$entry.NoRemove}
}
$report.service_running=[bool](Get-Service 'AmneziaVPN-service' -ErrorAction SilentlyContinue|Where-Object Status -eq Running)
$script:tracked=@{}
$script:startTime=Get-Date
$script:lastRoot=$null
$traceId='VoPreN-maint-'+[Guid]::NewGuid().ToString('N')
$subscriptions=@()
foreach($kind in @('Start','Stop')){
    try {
        $id="$traceId-$kind"
        $query="SELECT * FROM Win32_Process"+$kind+"Trace"
        Register-CimIndicationEvent -Query $query -SourceIdentifier $id|Out-Null
        $subscriptions+=$id
    }catch{$report.trace_errors+=("$kind trace unavailable")}
}
$form=[Windows.Forms.Form]::new()
$form.Text='VoPreN — диагностика обслуживания'
$form.ClientSize=[Drawing.Size]::new(590,265)
$form.StartPosition='CenterScreen'
$label=[Windows.Forms.Label]::new();$label.SetBounds(16,15,558,105)
$label.Text="Откройте приложения Windows и нажмите «Изменить» у VoPreN. После исчезновения окна подождите не менее 15 секунд. Если мастер остался открыт, отмените его. Затем сохраните отчёт. НЕ подтверждайте удаление. VPN можно оставить подключённым."
$form.Controls.Add($label)
$open=[Windows.Forms.Button]::new();$open.Text='Открыть приложения Windows';$open.SetBounds(16,125,270,34);$form.Controls.Add($open)
$save=[Windows.Forms.Button]::new();$save.Text='Сохранить отчёт';$save.SetBounds(304,125,270,34);$form.Controls.Add($save)
$status=[Windows.Forms.Label]::new();$status.SetBounds(16,178,558,50);$form.Controls.Add($status)
function Collect {
    $batch=@()
    foreach($id in $subscriptions){
        foreach($e in @(Get-Event -SourceIdentifier $id -ErrorAction SilentlyContinue)){
            $p=$e.SourceEventArgs.NewEvent
            $batch+=[pscustomobject]@{utc=$e.TimeGenerated.ToUniversalTime().ToString('o');kind=($id.Split('-')[-1]);name=[string]$p.ProcessName;pid=[int]$p.ProcessID;parent_pid=[int]$p.ParentProcessID;exit_status=$p.ExitStatus}
            Remove-Event -EventIdentifier $e.EventIdentifier -ErrorAction SilentlyContinue
        }
    }
    foreach($e in @(Select-MaintenanceEvents $batch $script:tracked)){
        if($e.kind -eq 'Start' -and $e.name -match '^maintenancetool'){$script:lastRoot=Get-Date}
        if($report.events.Count -lt 500){$report.events+=$e}
    }
    $elapsed=if($script:lastRoot){[int]((Get-Date)-$script:lastRoot).TotalSeconds}else{0}
    $status.Text="Записей: $($report.events.Count); трассировка: $($subscriptions.Count)/2. С запуска мастера: $elapsed с."
}
function Snapshot {
    $rows=@()
    foreach($key in @($script:tracked.Keys)){
        $p=Get-Process -Id ([int]$key) -ErrorAction SilentlyContinue
        $same=$p -and ($p.ProcessName -eq [IO.Path]::GetFileNameWithoutExtension($script:tracked[$key].name))
        $window=$null
        if($same){try{$window=($p.MainWindowHandle -ne 0)}catch{}}
        $rows+=@{pid=[int]$key;name=$script:tracked[$key].name;running=[bool]$same;window_observed=$window;stop_event_received=(!$script:tracked[$key].running)}
    }
    $report.snapshots+=@{utc=[DateTime]::UtcNow.ToString('o');processes=$rows;client_running=[bool](Get-Process -Name AmneziaVPN,VoPreN -ErrorAction SilentlyContinue);service_running=[bool](Get-Service 'AmneziaVPN-service' -ErrorAction SilentlyContinue|Where-Object Status -eq Running)}
    $report.application_events=@()
    try{
        foreach($e in @(Get-WinEvent -FilterHashtable @{LogName='Application';Id=1000,1001,1002;StartTime=$script:startTime} -MaxEvents 100 -ErrorAction SilentlyContinue)){
            # Only classify matching events; never export message text.
            if($e.Message -match '(?i)maintenancetool'){
                $report.application_events+=@{utc=$e.TimeCreated.ToUniversalTime().ToString('o');event_id=$e.Id;provider=$e.ProviderName}
            }
        }
    }catch{$report.trace_errors+='Application log query failed'}
}
$timer=[Windows.Forms.Timer]::new();$timer.Interval=250;$timer.Add_Tick({Collect})
$open.Add_Click({Start-Process 'ms-settings:appsfeatures'})
$save.Add_Click({
    try{
        Collect
        if($script:lastRoot -and ((Get-Date)-$script:lastRoot).TotalSeconds -lt 15){$status.Text='После запуска мастера должно пройти не менее 15 секунд. Повторите сохранение.';return}
        Snapshot
        $path=Join-Path $PSScriptRoot ('VoPreN-Maintenance-'+[DateTime]::Now.ToString('yyyyMMdd-HHmmss')+'.json');$report|ConvertTo-Json -Depth 7|Set-Content -LiteralPath $path -Encoding utf8;$status.Text='Сохранён: '+[IO.Path]::GetFileName($path)}
    catch{$status.Text='Не удалось записать отчёт.'}
})
try{$timer.Start();[void]$form.ShowDialog()}finally{$timer.Stop();$timer.Dispose();foreach($id in $subscriptions){Unregister-Event -SourceIdentifier $id -ErrorAction SilentlyContinue;Get-Event -SourceIdentifier $id -ErrorAction SilentlyContinue|Remove-Event -ErrorAction SilentlyContinue};$form.Dispose()}
