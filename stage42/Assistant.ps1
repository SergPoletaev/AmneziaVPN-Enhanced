param([switch]$SelfTest)
$ErrorActionPreference='Stop'
. (Join-Path $PSScriptRoot 'Common.ps1')
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
[Windows.Forms.Application]::EnableVisualStyles()
$form=[Windows.Forms.Form]::new()
$form.Text='VoPreN Offline Assistant 2 — RC11 / RC14'
$form.StartPosition='CenterScreen'
$form.ClientSize=[Drawing.Size]::new(780,555)
$form.MinimumSize=[Drawing.Size]::new(796,595)
$form.Font=[Drawing.Font]::new('Segoe UI',10)
$intro=[Windows.Forms.Label]::new()
$intro.SetBounds(18,12,740,62)
$intro.Text='Только чтение. Не отключает VPN, не меняет службы и сеть. RC14 предназначена исключительно для отдельной тестовой Windows. Ключ подписки сюда не вводить.'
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
$choose=Button 'Папка установщиков...' 18 234 407
$benchmark=Button 'Routing Benchmark 3' 266 234 407
$recovery=Button 'Аварийное восстановление' 514 244 407
$note=[Windows.Forms.Label]::new()
$note.SetBounds(18,465,740,75);$note.Anchor='Bottom,Left,Right'
$note.Text='Рабочую RC11 не удалять. RC14 только для отдельной тестовой Windows. Оригинальный подписанный установщик — дополнительный резерв. Папка восстановления открывается без запуска EXE.'
$form.Controls.Add($note)
$script:result=$null
function Refresh-View {
    $c=Get-Checks
    $script:result=New-Report $c
    $status.Text=@(
        "RC11 (откат) SHA-256: $($c.rollback_ok)"
        "Аварийный EXE SHA-256: $($c.recovery_ok)"
        "Официальный EXE SHA-256 (дополнительно): $($c.original_ok)"
        "Authenticode: $($c.original_signature)"
        "RC14 SHA-256: $($c.candidate_ok)"
        "Состояние установки: $($c.state.kind); бренд: $($c.state.brand); версия: $($c.state.version)"
        "Основная служба запущена: $($c.state.main_running); туннельная служба: $($c.state.tunnel_present)"
        "Windows Sandbox: $($c.isolation.sandbox)"
        "Hyper-V: $($c.isolation.hyperv)"
        "Виртуализация в прошивке: $($c.isolation.virtualization_firmware); гипервизор: $($c.isolation.hypervisor_present)"
        "Итог: $($script:result.readiness)"
        "Рабочий ПК: установка не разрешена. Premium: не проверено."
    ) -join [Environment]::NewLine
}
$check.Add_Click({try{Refresh-View}catch{[void][Windows.Forms.MessageBox]::Show('Не удалось проверить состояние. Ничего не изменено.')}})
$save.Add_Click({
    try{
        if(!$script:result){Refresh-View}
        [IO.File]::AppendAllText($script:ReportPath,((ConvertTo-Json -InputObject $script:result -Compress)+[Environment]::NewLine),[Text.UTF8Encoding]::new($false))
        [void][Windows.Forms.MessageBox]::Show('Отчёт сохранён. Ключей, адресов и конфигураций в нём нет.')
    }catch{[void][Windows.Forms.MessageBox]::Show('Не удалось сохранить отчёт.')}
})
$folder.Add_Click({Start-Process explorer.exe -ArgumentList ('"'+$PSScriptRoot+'"')})
$choose.Add_Click({
    $dialog=[Windows.Forms.FolderBrowserDialog]::new()
    try {
        $dialog.Description='Выберите папку, где сохранены установщики RC11 и RC14'
        $dialog.SelectedPath=$script:InstallerDir
        if($dialog.ShowDialog() -eq [Windows.Forms.DialogResult]::OK){
            $script:InstallerDir=$dialog.SelectedPath
            Refresh-View
        }
    }finally{$dialog.Dispose()}
})
$benchmark.Add_Click({
    $path=Join-Path $PSScriptRoot 'Benchmark\START-BENCHMARK.cmd'
    if(Test-Path -LiteralPath $path -PathType Leaf){Start-Process -FilePath $path -WorkingDirectory (Split-Path -Parent $path)}
    else{[void][Windows.Forms.MessageBox]::Show('Benchmark отсутствует. Распакуйте полный комплект.')}
})
$recovery.Add_Click({
    $path=Join-Path $PSScriptRoot 'Recovery'
    if(Test-Path -LiteralPath $path -PathType Container){Start-Process explorer.exe -ArgumentList ('"'+$path+'"')}
    else{[void][Windows.Forms.MessageBox]::Show('Папка Recovery отсутствует. Распакуйте полный комплект.')}
})
if($SelfTest){if($form.Controls.Count -ne 9){throw 'UI construction failed'};$form.Dispose();return}
try{Refresh-View;[void]$form.ShowDialog()}finally{$form.Dispose()}
