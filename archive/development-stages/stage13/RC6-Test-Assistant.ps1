# RC6 local test assistant. Requires Windows PowerShell 5.1 or PowerShell 7 + WinForms.
$ErrorActionPreference='Stop'
. (Join-Path $PSScriptRoot 'network-evidence.ps1')
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
[Windows.Forms.Application]::EnableVisualStyles()
$form=[Windows.Forms.Form]::new()
$form.Text='AmneziaVPN Enhanced — заключительные испытания'
$form.StartPosition='CenterScreen'
$form.ClientSize=[Drawing.Size]::new(850,675)
$form.MinimumSize=[Drawing.Size]::new(866,714)
$form.Font=[Drawing.Font]::new('Segoe UI',10)
$form.AutoScroll=$true
$form.AutoScaleMode=[Windows.Forms.AutoScaleMode]::Dpi
function Label([string]$text,[int]$x,[int]$y,[int]$w,[int]$h) {
    $c=[Windows.Forms.Label]::new();$c.Text=$text;$c.SetBounds($x,$y,$w,$h);$form.Controls.Add($c);return $c
}
function Field([int]$y) {
    $c=[Windows.Forms.TextBox]::new();$c.SetBounds(302,$y,528,26);$form.Controls.Add($c);return $c
}
function Button([string]$text,[int]$x,[int]$y,[int]$w) {
    $c=[Windows.Forms.Button]::new();$c.Text=$text;$c.SetBounds($x,$y,$w,36);$form.Controls.Add($c);return $c
}
[void](Label 'Локальная проверка сети. Не устанавливает VPN, не меняет маршруты и не отправляет отчёт. Используйте отдельную тестовую Windows-среду.' 18 12 810 54)
[void](Label 'HTTPS-сервис прямого выхода (IP в ответе)' 18 72 280 42)
$direct=Field 75
[void](Label 'HTTPS-сервис выхода через VPN (IP в ответе)' 18 115 280 42)
$vpn=Field 118
[void](Label 'LAN: приватный IPv4:порт (необязательно)' 18 158 280 42)
$lan=Field 161
[void](Label 'Вводите только свои или разрешённые тестовые адреса. По нажатию «Снять показания» будут отправлены HTTPS-запросы и, при указании LAN, одна TCP-попытка. Пустое поле = пропуск.' 18 202 810 55)
[void](Label 'Программа / режим / фаза' 18 262 280 26)
$client=[Windows.Forms.ComboBox]::new();$client.DropDownStyle='DropDownList';$client.Items.AddRange(@('Official','Enhanced RC6'));$client.SelectedIndex=1;$client.SetBounds(302,260,155,28);$form.Controls.Add($client)
$mode=[Windows.Forms.ComboBox]::new();$mode.DropDownStyle='DropDownList';$mode.Items.AddRange(@('Весь трафик','Напрямую','Только через VPN'));$mode.SelectedIndex=0;$mode.SetBounds(465,260,170,28);$form.Controls.Add($mode)
$phase=[Windows.Forms.ComboBox]::new();$phase.DropDownStyle='DropDownList';$phase.Items.AddRange(@('До подключения','Подключён','После отключения','Обрыв туннеля'));$phase.SelectedIndex=0;$phase.SetBounds(643,260,187,28);$form.Controls.Add($phase)
$measure=Button 'Снять показания' 18 306 180
$export=Button 'Сохранить JSON' 208 306 180
$backup=Button 'Сравнить резервные копии' 398 306 246
$clear=Button 'Новый сеанс' 654 306 176
$portable=Button 'Экспорт правил для отката' 18 349 310
$status=Label 'Готово. Никакие сетевые запросы ещё не выполнялись.' 18 391 810 38
$log=[Windows.Forms.TextBox]::new();$log.Multiline=$true;$log.ReadOnly=$true;$log.ScrollBars='Vertical';$log.Font=[Drawing.Font]::new('Consolas',10);$log.SetBounds(18,433,812,221);$form.Controls.Add($log)
$script:baselines=@{}
$script:records=[Collections.Generic.List[object]]::new()
$script:backupResult=$null
function Append-Log([string]$text){$log.AppendText($text+[Environment]::NewLine)}
$measure.Add_Click({
    $measure.Enabled=$false;$export.Enabled=$false;$clear.Enabled=$false;$backup.Enabled=$false
    try {
        $status.Text='Проверка сети…';$status.Refresh()
        $clientKey=@('official','enhanced_rc6')[$client.SelectedIndex]
        $modeKey=@('all','direct_exceptions','vpn_only')[$mode.SelectedIndex]
        $phaseKey=@('baseline','connected','disconnected','interrupted')[$phase.SelectedIndex]
        # Validate both URLs before sending any request.
        foreach($field in @($direct,$vpn)){if($field.Text.Trim()){[void](Get-EchoUri $field.Text)}}
        $record=[ordered]@{utc=[DateTime]::UtcNow.ToString('o');client=$clientKey;mode=$modeKey;phase=$phaseKey;system=(Get-SystemObservation);probes=[ordered]@{}}
        foreach($role in @('direct','vpn')){
            $field=if($role -eq 'direct'){$direct}else{$vpn}
            $raw=Invoke-Echo $field.Text
            $key=$clientKey+'|'+$modeKey+'|'+$role+'|'+$field.Text.Trim()
            if($phaseKey -eq 'baseline') {
                $script:baselines.Remove($key)
                if($raw.status -eq 'ok'){$script:baselines[$key]=$raw.address}
            }
            $record.probes[$role]=New-PublicObservation $raw $script:baselines[$key]
        }
        $record.lan=Get-LanObservation $lan.Text
        $script:records.Add($record)
        Append-Log ($record | ConvertTo-Json -Depth 6)
        $status.Text="Записей: $($script:records.Count). same = IP совпал; changed = IP изменился. Это не доказательство handshake."
    } catch {
        $status.Text='Не удалось завершить измерение. Проверьте формат адресов и сетевое соединение.'
    } finally {
        $measure.Enabled=$true;$export.Enabled=$true;$clear.Enabled=$true;$backup.Enabled=$true
    }
})
$backup.Add_Click({
    $dialog=[Windows.Forms.OpenFileDialog]::new()
    $dialog.Filter='Amnezia backup (*.backup)|*.backup|All files (*.*)|*.*'
    try {
        $dialog.Title='Исходная резервная копия'
        if($dialog.ShowDialog($form) -ne 'OK'){return}
        $first=$dialog.FileName
        $dialog.Title='Резервная копия после восстановления'
        if($dialog.ShowDialog($form) -ne 'OK'){return}
        $second=$dialog.FileName
        if($first -eq $second){throw 'Choose two distinct files'}
        $script:backupResult=(& (Join-Path $PSScriptRoot 'backup-check.ps1') -Backup $first -CompareWith $second | ConvertFrom-Json)
        Append-Log ($script:backupResult | ConvertTo-Json -Depth 8)
        $status.Text='Сравнение выполнено локально. Содержимое резервных копий не включено в отчёт.'
    } catch {$status.Text='Не удалось сравнить резервные копии.'}
    finally {$dialog.Dispose()}
})
$export.Add_Click({
    $dialog=[Windows.Forms.SaveFileDialog]::new()
    $dialog.Filter='JSON (*.json)|*.json';$dialog.FileName='RC6-local-evidence.json';$dialog.OverwritePrompt=$true
    try {
        if($dialog.ShowDialog($form) -ne 'OK'){return}
        if([IO.Path]::GetExtension($dialog.FileName) -ne '.json'){throw 'JSON only'}
        $report=[ordered]@{schema=1;observations=$script:records.ToArray();backup_comparison=$script:backupResult;handshake_verified=$false;premium_verified=$false;release_approved=$false}
        $json=$report | ConvertTo-Json -Depth 12
        # Never overwrite existing files (including any user backup with a JSON extension).
        $stream=[IO.File]::Open($dialog.FileName,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write)
        try {$writer=[IO.StreamWriter]::new($stream,[Text.UTF8Encoding]::new($false));try{$writer.Write($json)}finally{$writer.Dispose()}}finally{$stream.Dispose()}
        $status.Text='Отчёт сохранён локально.'
    } catch {$status.Text='Не удалось сохранить: выберите новый файл JSON.'} finally {$dialog.Dispose()}
})
$portable.Add_Click({
    if([Windows.Forms.MessageBox]::Show('Экспортируются только переносимые IPv4-правила и точные домены с сохранёнными IP. Маски и динамическая доменная база не переносятся. Файл содержит адреса правил: храните его локально. Импорт выполняется вручную в нужном режиме официального клиента после создания резервной копии. Продолжить?','Экспорт для отката','YesNo','Warning') -ne 'Yes'){return}
    $open=[Windows.Forms.OpenFileDialog]::new()
    $save=[Windows.Forms.SaveFileDialog]::new()
    try{
        $open.Filter='Amnezia backup (*.backup)|*.backup|All files (*.*)|*.*'
        $open.Title='Резервная копия Enhanced'
        if($open.ShowDialog($form) -ne 'OK'){return}
        $choice=[Windows.Forms.MessageBox]::Show('Да — список «Напрямую». Нет — список «Только через VPN». Отмена — выход.','Режим экспорта','YesNoCancel','Question')
        if($choice -eq 'Cancel'){return}
        $which=if($choice -eq 'Yes'){'direct'}else{'vpn_only'}
        $save.Filter='JSON (*.json)|*.json'
        $save.FileName="portable-$which.json"
        if($save.ShowDialog($form) -ne 'OK'){return}
        $stats=(& (Join-Path $PSScriptRoot 'export-portable-rules.ps1') -Backup $open.FileName -Mode $which -Output $save.FileName)|ConvertFrom-Json
        Append-Log ($stats|ConvertTo-Json -Depth 5)
        $status.Text="Экспортировано: $($stats.manual_exported+$stats.managed_exported); пропущено: $($stats.manual_skipped+$stats.managed_skipped). Проверьте перед импортом."
    }catch{$status.Text='Экспорт не выполнен. Проверьте формат резервной копии и выберите новый JSON-файл.'}
    finally{$open.Dispose();$save.Dispose()}
})
$clear.Add_Click({
    if([Windows.Forms.MessageBox]::Show('Очистить текущий сеанс? Несохранённые показания будут потеряны.','Новый сеанс','YesNo','Question') -eq 'Yes'){
        $script:baselines.Clear();$script:records.Clear();$script:backupResult=$null;$log.Clear();$status.Text='Новый сеанс.'
    }
})
[void]$form.ShowDialog()
$form.Dispose()
