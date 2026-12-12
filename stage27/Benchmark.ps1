param([switch]$SelfTest,[string]$FixtureUrl='')
$ErrorActionPreference='Stop'
. (Join-Path $PSScriptRoot 'Benchmark-Core.ps1')
if($SelfTest){
    if($env:GITHUB_ACTIONS -ne 'true' -or $env:RUNNER_ENVIRONMENT -ne 'github-hosted' -or $env:RUNNER_OS -ne 'Windows' -or $env:GITHUB_REPOSITORY -ne 'SergPoletaev/AmneziaVPN-Enhanced'){throw 'CI self-test only'}
    $uri=[Uri]$FixtureUrl
    if($uri.Scheme -ne 'http' -or $uri.Host -ne '127.0.0.1'){throw 'Local fixture only'}
    try{
        Start-BenchmarkChrome
        $r=Test-Page $FixtureUrl
        $r|ConvertTo-Json -Depth 8|Out-Host
        if($r -is [array] -or @($r.resources).Count -lt 3 -or (@($r.resources|ForEach-Object {$_.count}|Measure-Object -Sum)[0].Sum -ne $r.counts.total) -or @($r.documents|Where-Object {$_.status -eq 200}).Count -lt 1){throw 'Resource grouping or document status invalid'}
        if(!$r.load_event -or $r.issue -or $r.counts.ok -lt 2 -or $r.counts.http_errors -lt 1 -or $r.metrics.images_ok -lt 1){throw 'Chrome fixture result not complete'}
        if((Get-EgressComparison 'a' 'a' 'b') -ne 'direct_reference' -or (Get-EgressComparison 'b' 'a' 'b') -ne 'vpn_reference' -or (Get-EgressComparison 'a' 'a' 'a') -ne 'references_not_distinct'){throw 'Reference comparison error'}
        Write-Host 'Chrome CDP public-resource counting, intentional 404 and image loading passed.'
    }finally{Stop-BenchmarkChrome}
    return
}
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
[Windows.Forms.Application]::EnableVisualStyles()
$form=[Windows.Forms.Form]::new()
$form.Text='VoPreN — испытание маршрутизации'
$form.ClientSize=[Drawing.Size]::new(760,610)
$form.StartPosition='CenterScreen'
$form.Font=[Drawing.Font]::new('Segoe UI',10)
$form.AutoScroll=$true
function Label([string]$t,[int]$x,[int]$y,[int]$w,[int]$h){$c=[Windows.Forms.Label]::new();$c.Text=$t;$c.SetBounds($x,$y,$w,$h);$form.Controls.Add($c);$c}
function Combo([string[]]$items,[int]$x,[int]$y,[int]$w){$c=[Windows.Forms.ComboBox]::new();$c.DropDownStyle='DropDownList';$c.Items.AddRange($items);$c.SelectedIndex=0;$c.SetBounds($x,$y,$w,32);$form.Controls.Add($c);$c}
function Button([string]$t,[int]$x,[int]$y,[int]$w){$c=[Windows.Forms.Button]::new();$c.Text=$t;$c.SetBounds($x,$y,$w,36);$form.Controls.Add($c);$c}
[void](Label 'Используется отдельный профиль Chrome. Настройки VPN и системные маршруты не меняются. Не вводите пароли. Сначала эталон без VPN, затем весь трафик через VPN, затем режим «Напрямую».' 16 12 728 64)
[void](Label 'Режим (выставите в VoPreN вручную)' 16 88 420 24)
$mode=Combo @('1. VPN выключен','2. Всё через VPN','3. Раздельный: напрямую','4. Раздельный: повторное подключение') 16 116 410
[void](Label 'Протокол' 446 88 160 24)
$protocol=Combo @('VLESS','AmneziaWG','WireGuard') 446 116 298
[void](Label 'Выбранные публичные сайты (без входа в аккаунт)' 16 159 700 24)
$sites=[Windows.Forms.CheckedListBox]::new();$sites.CheckOnClick=$true;$sites.SetBounds(16,186,728,185);$form.Controls.Add($sites)
$urls=@('https://ya.ru/','https://www.ozon.ru/','https://www.avito.ru/','https://www.gosuslugi.ru/','https://www.sberbank.ru/','https://vk.com/','https://www.wildberries.ru/','https://mail.ru/','https://rutube.ru/','https://github.com/','https://www.youtube.com/','https://chatgpt.com/')
foreach($url in $urls){[void]$sites.Items.Add($url,$true)}
$run=Button 'Выполнить проверку' 16 384 240
$open=Button 'Открыть папку отчёта' 270 384 240
$status=Label 'Готово. Начните с режима 1.' 16 434 728 80
[void](Label 'Отчёт содержит публичные имена хостов, количество ресурсов, ошибки, время и признаки выбранного маршрута. Не содержит IP-адресов, cookies, заголовков, URL-параметров или содержимого страниц. Маршрут Windows — косвенный признак, не доказательство обхода VPN.' 16 520 728 76)
$script:busy=$false
$script:refs=@{}
$script:phaseProtocol=$null
$script:out=Join-Path $PSScriptRoot ('VoPreN-Routing-Benchmark-'+[DateTime]::Now.ToString('yyyyMMdd-HHmmss')+'.jsonl')
function Write-Result($obj){
    $line=ConvertTo-Json -InputObject $obj -Depth 12 -Compress
    [IO.File]::AppendAllText($script:out,$line+[Environment]::NewLine,[Text.UTF8Encoding]::new($false))
}
$form.Add_FormClosing({param($sender,$e) if($script:busy){$e.Cancel=$true}})
$open.Add_Click({Start-Process explorer.exe -ArgumentList ('"'+$PSScriptRoot+'"')})
$run.Add_Click({
    if($script:busy){return}
    $index=$mode.SelectedIndex
    $proto=[string]$protocol.SelectedItem
    $chosen=@($sites.CheckedItems|ForEach-Object {[string]$_})
    if(!$chosen.Count){$status.Text='Выберите хотя бы один сайт.';return}
    if($index -ne 0 -and $script:phaseProtocol -ne $proto){$status.Text='Для этого протокола сначала выполните режим 1 в текущем окне.';return}
    if($index -ge 2 -and !($script:refs.ContainsKey('tunnel_done'))){$status.Text='Сначала выполните режим 2.';return}
    if([Windows.Forms.MessageBox]::Show('Режим VoPreN уже выставлен? Во время теста не переключайте VPN. Будут открыты только выбранные публичные сайты и два сервиса определения IP.','Подтверждение','YesNo','Question') -ne 'Yes'){return}
    $script:busy=$true;$run.Enabled=$false;$mode.Enabled=$false;$protocol.Enabled=$false;$sites.Enabled=$false
    try{
        if($index -eq 0){
            $script:refs=@{};$script:phaseProtocol=$proto
            $script:DirectInterfaces=@(Get-NetRoute -DestinationPrefix @('0.0.0.0/0','::/0') -ErrorAction SilentlyContinue|Select-Object -ExpandProperty InterfaceIndex -Unique)
        }
        $phase=@('baseline','full_tunnel','direct_exceptions','reconnected')[$index]
        $egress=@{}
        foreach($endpoint in @('https://api.ipify.org/','https://checkip.amazonaws.com/')){
            $hostName=Get-PublicHost $endpoint
            $ip=Get-Egress $endpoint
            if(!$script:refs.ContainsKey($hostName)){$script:refs[$hostName]=@{}}
            $ref=$script:refs[$hostName]
            if($index -eq 0){$ref.direct=$ip}
            if($index -eq 1){$ref.vpn=$ip}
            $egress[$hostName]=if($index -lt 2){if($ip){'reference_recorded'}else{'unavailable'}}else{Get-EgressComparison $ip $ref.direct $ref.vpn}
        }
        if($index -eq 1){$script:refs.tunnel_done=$true}
        Write-Result ([ordered]@{schema=2;kind='phase';utc=[DateTime]::UtcNow.ToString('o');protocol=$proto;phase=$phase;egress=$egress;reference_check='same endpoints compared in memory; changed exit not proof of selected VPN server'})
        Start-BenchmarkChrome
        $i=0
        foreach($url in $chosen){
            $i++;$status.Text="Проверка $i из $($chosen.Count): $(Get-PublicHost $url)"
            [Windows.Forms.Application]::DoEvents()
            $result=Test-Page $url
            Write-Result ([ordered]@{schema=2;kind='page';utc=[DateTime]::UtcNow.ToString('o');protocol=$proto;phase=$phase;result=$result})
        }
        $status.Text="Режим завершён: $phase. Отчёт сохранён. Не закрывайте окно между режимами; выберите следующий."
    }catch{$status.Text='Ошибка запуска или записи отчёта. Проверьте наличие Chrome и доступ к папке.'}
    finally{Stop-BenchmarkChrome;$script:busy=$false;$run.Enabled=$true;$mode.Enabled=$true;$protocol.Enabled=$true;$sites.Enabled=$true}
})
try{[void]$form.ShowDialog()}finally{Stop-BenchmarkChrome;$form.Dispose()}
