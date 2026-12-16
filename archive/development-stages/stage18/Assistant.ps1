param([switch]$SelfTest)
$ErrorActionPreference='Stop'
. (Join-Path $PSScriptRoot 'Common.ps1')
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
[Windows.Forms.Application]::EnableVisualStyles()
$form=[Windows.Forms.Form]::new()
$form.Text='AmneziaVPN Enhanced — автономное испытание RC8'
$form.StartPosition='CenterScreen'
$form.ClientSize=[Drawing.Size]::new(790,620)
$form.MinimumSize=[Drawing.Size]::new(806,659)
$form.Font=[Drawing.Font]::new('Segoe UI',10)
$form.AutoScroll=$true
function L([string]$t,[int]$x,[int]$y,[int]$w,[int]$h){$c=[Windows.Forms.Label]::new();$c.Text=$t;$c.SetBounds($x,$y,$w,$h);$form.Controls.Add($c);return $c}
function B([string]$t,[int]$x,[int]$y,[int]$w){$c=[Windows.Forms.Button]::new();$c.Text=$t;$c.SetBounds($x,$y,$w,36);$form.Controls.Add($c);return $c}
function Warn([string]$s){[void][Windows.Forms.MessageBox]::Show($s,'RC8 — автономное испытание','OK','Warning')}
function Confirm([string]$s){return [Windows.Forms.MessageBox]::Show($s,'Подтверждение','YesNo','Warning',[Windows.Forms.MessageBoxDefaultButton]::Button2) -eq 'Yes'}
[void](L 'Работает без интернета. Не вводите сюда Premium-ключ. Оба установщика должны лежать рядом с помощником. Сохраните папку до завершения испытания.' 18 12 750 53)
$status=L 'Выполните проверку.' 18 70 750 86
$hint=L '' 18 158 750 100
$refresh=B 'Проверить готовность' 18 266 240
$apps=B 'Установленные приложения' 268 266 245
$rc=B 'Запустить установщик RC8' 523 266 245
$restore=B 'Вернуться к оригиналу' 18 311 240
$folder=B 'Открыть папку отчёта' 268 311 245
[void](L 'Отметьте результаты вручную, только после реальной проверки в клиенте:' 18 365 750 25)
$observations=[ordered]@{'premium_import_ok'='Premium-ключ принят';'locations_ok'='Получен список локаций';'tunnel_ok'='VPN подключён, интернет работает';'chat_ok'='ChatGPT доступен';'reconnect_ok'='Повторное подключение работает';'test_failed'='Испытание не удалось'}
$buttons=@()
$i=0
foreach($entry in $observations.GetEnumerator()){
    $x=18+($i%2)*380;$y=395+[int][Math]::Floor($i/2)*42
    $b=B $entry.Value $x $y 366
    $b.Tag=$entry.Key
    $b.Add_Click({param($sender,$eventArgs) try{Write-Event ([string]$sender.Tag) (Get-Checks);$sender.Enabled=$false;Update-View}catch{Warn 'Не удалось записать отметку. Проверьте доступ к папке.'}})
    $buttons+=$b;$i++
}
[void](L 'После перезагрузки снова откройте START.cmd. При сбое интерфейса используйте RESTORE-ORIGINAL.cmd. Отчёт создаётся автоматически; в нём нет ключей, IP-адресов или конфигураций.' 18 540 750 63)
$script:runningInstaller=$null
function Update-View {
    $c=Get-Checks
    $a=if($c.original_ok){'OK'}else{'НЕТ / НЕ СОВПАДАЕТ'}
    $b=if($c.candidate_ok){'OK'}else{'НЕТ / НЕ СОВПАДАЕТ'}
    $state=$c.state
    $labels=@{clean='Свободно';occupied='Есть клиент / остатки / процесс';enhanced='Обнаружен RC8 (маркер службы)';unknown='Не удалось проверить'}
    $status.Text=@("Оригинальный установщик SHA-256: $a","RC8 SHA-256: $b","Система: $($labels[$state.kind]); службы: $($state.services); процессы: $($state.processes); каталоги: $($state.directories)") -join [Environment]::NewLine
    $busy=$false
    if($script:runningInstaller){try{$script:runningInstaller.Refresh();$busy=!$script:runningInstaller.HasExited}catch{$busy=$true}}
    $rc.Enabled=(!$busy -and (Get-Decision $c 'candidate') -eq 'ready')
    $restore.Enabled=(!$busy -and $c.original_ok -and $state.kind -ne 'unknown')
    $apps.Enabled=(!$busy -and $c.original_ok -and $c.candidate_ok)
    if($busy){$hint.Text='Дождитесь закрытия установщика. Затем нажмите «Проверить готовность».'}
    elseif(!$c.original_ok -or !$c.candidate_ok){$hint.Text='Не начинайте переход: оба установщика должны пройти проверку. Для возврата достаточно правильного оригинального файла.'}
    elseif($state.kind -eq 'clean'){$hint.Text='Службы и каталоги не обнаружены. Можно восстановить оригинал. RC8 остаётся неподписанным VM-only кандидатом; установка на рабочий ПК — только по вашему отдельному решению о риске, без обхода отказа установщика.'}
    elseif($state.kind -eq 'unknown'){$hint.Text='Состояние не подтверждено. Не устанавливайте поверх существующего клиента и не удаляйте службы вручную.'}
    else{$hint.Text='Если переход ещё не начат: отключите VPN, выйдите из трея, удалите оригинал через «Установленные приложения». Если нужен откат: так же удалите RC8. При остатках перезагрузитесь и снова проверьте.'}
}
$refresh.Add_Click({try{Update-View;Write-Event 'check' (Get-Checks)}catch{Warn 'Ошибка проверки или записи отчёта.'}})
$apps.Add_Click({try{if(!(Confirm 'Открыть настройки Windows? Удаление выполняете вы сами после отключения VPN и выхода из клиента.')){return};Write-Event 'apps_opened' (Get-Checks);Start-Process 'ms-settings:appsfeatures'}catch{Warn 'Откройте Параметры Windows — Приложения вручную.'}})
$rc.Add_Click({try{
    if(!(Confirm 'RC8 не подписан и предназначен для чистой тестовой VM. Рабочий ПК не утверждён для испытания. Возможна временная потеря сети; официальный установщик проверен. Осознанно запустить экспериментальный установщик? При отказе установщика не обходите блокировку.')){return}
    $script:runningInstaller=Start-PinnedInstaller 'candidate';Update-View
}catch{Warn 'Запуск не выполнен. Проверьте файлы, остатки клиента и разрешение Windows. Блокировки не обходите.'}})
$restore.Add_Click({try{
    $c=Get-Checks
    if(!$c.original_ok){Warn 'Оригинальный установщик не прошёл SHA-256.';return}
    if($c.state.kind -ne 'clean'){
        Warn 'Сначала отключите VPN, выйдите из трея и штатно удалите текущую AmneziaVPN через Параметры. Если клиент уже удалён, перезагрузитесь. После этого снова нажмите «Вернуться к оригиналу».'
        Start-Process 'ms-settings:appsfeatures';return
    }
    if(!(Confirm 'Запустить проверенный официальный установщик? После установки откройте AmneziaVPN и введите свой Premium-ключ.')){return}
    $script:runningInstaller=Start-PinnedInstaller 'original';Update-View
}catch{Warn 'Не удалось запустить официальный установщик. Используйте RESTORE-ORIGINAL.cmd.'}})
$folder.Add_Click({Start-Process explorer.exe -ArgumentList ('"'+$PSScriptRoot+'"')})
if($SelfTest){if($form.Controls.Count -lt 12){throw 'Missing controls'};$form.Dispose();return}
try{
    Update-View
    Write-Event 'check' (Get-Checks)
    if(Test-Path -LiteralPath $script:ReportPath){
        foreach($line in @(Get-Content -LiteralPath $script:ReportPath -Tail 200)){
            try{$row=ConvertFrom-Json -InputObject $line;foreach($button in $buttons){if($row.event -eq $button.Tag){$button.Enabled=$false}}}catch{}
        }
    }
    [void]$form.ShowDialog()
}finally{$form.Dispose()}
