param([switch]$SelfTest)
$ErrorActionPreference='Stop'
. (Join-Path $PSScriptRoot 'Common.ps1')
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
[Windows.Forms.Application]::EnableVisualStyles()
$form=[Windows.Forms.Form]::new()
$form.Text='VoPreN Offline Assistant 4 — RC15 / RC16 Pilot'
$form.StartPosition='CenterScreen'
$form.ClientSize=[Drawing.Size]::new(780,610)
$form.MinimumSize=[Drawing.Size]::new(796,650)
$form.Font=[Drawing.Font]::new('Segoe UI',10)
$intro=[Windows.Forms.Label]::new()
$intro.SetBounds(18,12,740,62)
$intro.Text='Только чтение. Не отключает VPN, не меняет службы и сеть. RC16 — неподписанный кандидат, не Stable. Ключ подписки сюда не вводить.'
$form.Controls.Add($intro)
$status=[Windows.Forms.TextBox]::new()
$status.Multiline=$true;$status.ReadOnly=$true;$status.ScrollBars='Vertical'
$status.SetBounds(18,82,740,260);$status.Anchor='Top,Bottom,Left,Right'
$form.Controls.Add($status)
function Button([string]$title,[int]$x,[int]$width,[int]$y=355){
    $b=[Windows.Forms.Button]::new();$b.Text=$title;$b.SetBounds($x,$y,$width,42)
    $b.Anchor='Bottom,Left';$form.Controls.Add($b);return $b
}
$check=Button 'Проверить готовность' 18 234
$save=Button 'Сохранить отчёт' 266 234
$folder=Button 'Папка комплекта' 514 244
$chooseRC15=Button 'Выбрать RC15.exe' 18 234 407
$chooseRC16=Button 'Выбрать RC16.exe' 266 234 407
$chooseOfficial=Button 'Официальный EXE' 514 244 407
$benchmark=Button 'Routing Benchmark 4' 18 234 459
$guide=Button 'Офлайн-инструкция' 266 492 459
$note=[Windows.Forms.Label]::new()
$note.SetBounds(18,515,740,75);$note.Anchor='Bottom,Left,Right'
$note.Text='RC15 и официальный установщик храните локально. Перед заменой прочитайте офлайн-инструкцию. Проверка файлов не гарантирует сохранение подписки и не запускает установку.'
$form.Controls.Add($note)
$script:result=$null
function Refresh-View {
    $c=Get-Checks
    $script:result=New-Report $c
    $status.Text=@(
        "RC15 (откат) SHA-256: $($c.rollback_ok)"
        "Официальный EXE SHA-256 (дополнительно): $($c.original_ok)"
        "Authenticode: $($c.original_signature)"
        "RC16 Pilot SHA-256: $($c.candidate_ok)"
        "Состояние установки: $($c.state.kind); бренд: $($c.state.brand); базовая версия: $($c.state.version)"
        "Основная служба запущена: $($c.state.main_running); туннельная служба: $($c.state.tunnel_present)"
        "Windows Sandbox: $($c.isolation.sandbox)"
        "Hyper-V: $($c.isolation.hyperv)"
        "Виртуализация в прошивке: $($c.isolation.virtualization_firmware); гипервизор: $($c.isolation.hypervisor_present)"
        "Итог: $($script:result.readiness)"
        "Испытания RC15 → RC16 → RC15: PASS по отчётам. Завершение CI прервано. Реальный Premium RC16 не проверен."
    ) -join [Environment]::NewLine
}
$check.Add_Click({try{Refresh-View}catch{[void][Windows.Forms.MessageBox]::Show('Не удалось проверить состояние. Ничего не изменено.')}})
$save.Add_Click({
    try{
        Refresh-View
        [IO.File]::AppendAllText($script:ReportPath,((ConvertTo-Json -InputObject $script:result -Compress)+[Environment]::NewLine),[Text.UTF8Encoding]::new($false))
        [void][Windows.Forms.MessageBox]::Show('Отчёт сохранён. Ключей, адресов и конфигураций в нём нет.')
    }catch{[void][Windows.Forms.MessageBox]::Show('Не удалось сохранить отчёт.')}
})
$folder.Add_Click({Start-Process explorer.exe -ArgumentList ('"'+$PSScriptRoot+'"')})
function Select-Installer([string]$title,[string]$current){
    $dialog=[Windows.Forms.OpenFileDialog]::new()
    try {
        $dialog.Title=$title
        $dialog.Filter='Установщик (*.exe)|*.exe'
        $dialog.CheckFileExists=$true
        $dialog.Multiselect=$false
        $dialog.RestoreDirectory=$true
        if(Test-Path -LiteralPath $current -PathType Leaf){$dialog.FileName=$current}
        if($dialog.ShowDialog() -eq [Windows.Forms.DialogResult]::OK){return $dialog.FileName}
        return $current
    }finally{$dialog.Dispose()}
}
$chooseRC15.Add_Click({$script:RollbackPath=Select-Installer 'Выберите установщик RC15' $script:RollbackPath;Refresh-View})
$chooseRC16.Add_Click({$script:CandidatePath=Select-Installer 'Выберите установщик RC16 Pilot' $script:CandidatePath;Refresh-View})
$chooseOfficial.Add_Click({$script:OriginalPath=Select-Installer 'Выберите оригинальный установщик AmneziaVPN' $script:OriginalPath;Refresh-View})
$benchmark.Add_Click({
    $path=Join-Path $PSScriptRoot 'Benchmark\START-BENCHMARK.cmd'
    if(Test-Path -LiteralPath $path -PathType Leaf){Start-Process -FilePath $path -WorkingDirectory (Split-Path -Parent $path)}
    else{[void][Windows.Forms.MessageBox]::Show('Benchmark отсутствует. Распакуйте полный комплект.')}
})
$guide.Add_Click({
    $path=Join-Path $PSScriptRoot 'README-RU.txt'
    if(Test-Path -LiteralPath $path -PathType Leaf){Start-Process notepad.exe -ArgumentList ('"'+$path+'"')}
})
if($SelfTest){if($form.Controls.Count -ne 11){throw 'UI construction failed'};$form.Dispose();return}
try{Refresh-View;[void]$form.ShowDialog()}finally{$form.Dispose()}
