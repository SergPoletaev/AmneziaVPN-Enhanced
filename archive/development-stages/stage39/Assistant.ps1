param([switch]$SelfTest)
$ErrorActionPreference='Stop'
. (Join-Path $PSScriptRoot 'Common.ps1')
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
[Windows.Forms.Application]::EnableVisualStyles()
$form=[Windows.Forms.Form]::new()
$form.Text='VoPreN RC14 — проверка готовности (без установки)'
$form.StartPosition='CenterScreen'
$form.ClientSize=[Drawing.Size]::new(780,470)
$form.MinimumSize=[Drawing.Size]::new(796,510)
$form.Font=[Drawing.Font]::new('Segoe UI',10)
$intro=[Windows.Forms.Label]::new()
$intro.SetBounds(18,12,740,62)
$intro.Text='Только чтение. Не отключает VPN, не меняет службы и сеть. RC14 предназначена исключительно для отдельной тестовой Windows. Ключ подписки сюда не вводить.'
$form.Controls.Add($intro)
$status=[Windows.Forms.TextBox]::new()
$status.Multiline=$true;$status.ReadOnly=$true;$status.ScrollBars='Vertical'
$status.SetBounds(18,82,740,230);$status.Anchor='Top,Bottom,Left,Right'
$form.Controls.Add($status)
function Button([string]$title,[int]$x,[int]$width){
    $b=[Windows.Forms.Button]::new();$b.Text=$title;$b.SetBounds($x,330,$width,42)
    $b.Anchor='Bottom,Left';$form.Controls.Add($b);return $b
}
$check=Button 'Проверить готовность' 18 234
$save=Button 'Сохранить отчёт' 266 234
$folder=Button 'Открыть папку' 514 244
$note=[Windows.Forms.Label]::new()
$note.SetBounds(18,385,740,60);$note.Anchor='Bottom,Left,Right'
$note.Text='Если Windows Sandbox / Hyper-V недоступны, оставьте рабочую AmneziaVPN. Наличие Hyper-V не означает, что RC14 можно ставить в основной ОС.'
$form.Controls.Add($note)
$script:result=$null
function Refresh-View {
    $c=Get-Checks
    $script:result=New-Report $c
    $status.Text=@(
        "Официальный EXE SHA-256: $($c.original_ok)"
        "Authenticode: $($c.original_signature)"
        "RC14 SHA-256: $($c.candidate_ok)"
        "Состояние установки: $($c.state.kind); бренд: $($c.state.brand)"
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
if($SelfTest){if($form.Controls.Count -ne 6){throw 'UI construction failed'};$form.Dispose();return}
try{Refresh-View;[void]$form.ShowDialog()}finally{$form.Dispose()}
