param([switch]$SelfTest,[string]$FixtureUrl='')
$ErrorActionPreference='Stop'
. (Join-Path $PSScriptRoot 'Benchmark-Core.ps1')
if($SelfTest){
    if($env:GITHUB_ACTIONS -ne 'true' -or $env:RUNNER_ENVIRONMENT -ne 'github-hosted' -or $env:RUNNER_OS -ne 'Windows' -or $env:GITHUB_REPOSITORY -ne 'SergPoletaev/AmneziaVPN-Enhanced'){throw 'CI self-test only'}
    $sample=Summarize-Timing @([pscustomobject]@{duration_ms=10},[pscustomobject]@{duration_ms=30},[pscustomobject]@{duration_ms=$null}) 'duration_ms'
    if($sample.samples -ne 2 -or $sample.median_ms -ne 20 -or $sample.max_ms -ne 30){throw 'Timing summary invalid'}
    if($null -ne (Get-TimingField @{dnsStart=-1;dnsEnd=-1} 'dnsStart' 'dnsEnd')){throw 'Unavailable DNS reported as zero'}
    if((Get-PageClassification @{challenge_visible=$true;ready='complete'} @() $null) -ne 'verification_page'){throw 'Challenge classification failed'}
    if((Get-PageClassification @{ready='complete'} @(@{status=403;main_document=$true}) $null) -ne 'access_restricted'){throw 'Access classification failed'}
    if((Get-PageClassification @{ready='complete'} @(@{status=404;main_document=$false}) $null) -ne 'loaded_no_challenge_detected'){throw 'Resource error treated as main document error'}
    if((Get-PageClassification $null @() 'load_timeout') -ne 'incomplete_or_network_error'){throw 'Timeout classification failed'}
    $uri=[Uri]$FixtureUrl
    if($uri.Scheme -ne 'http' -or $uri.Host -ne '127.0.0.1'){throw 'Local fixture only'}
    try{
        Start-BenchmarkChrome
        $r=Test-Page $FixtureUrl
        $r|ConvertTo-Json -Depth 8|Out-Host
        if($r -is [array] -or @($r.resources).Count -lt 3 -or (@($r.resources|ForEach-Object {$_.count}|Measure-Object -Sum)[0].Sum -ne $r.counts.total) -or @($r.documents|Where-Object {$_.status -eq 200}).Count -lt 1){throw 'Resource grouping or document status invalid'}
        if($r.classification -ne 'loaded_no_challenge_detected' -or !$r.eligible_for_page_comparison){throw 'Ordinary fixture misclassified'}
        if(!$r.load_event -or $r.issue -or $r.counts.ok -lt 2 -or $r.counts.http_errors -lt 1 -or $r.metrics.images_ok -lt 1){throw 'Chrome fixture result not complete'}
        if((Get-EgressComparison 'a' 'a' 'b') -ne 'direct_reference' -or (Get-EgressComparison 'b' 'a' 'b') -ne 'vpn_reference' -or (Get-EgressComparison 'a' 'a' 'a') -ne 'references_not_distinct'){throw 'Reference comparison error'}
        if($r.transfer.measured_requests -lt 1 -or $r.transfer.encoded_bytes -le 0 -or @($r.transfer.http_protocols|Where-Object {$_.protocol -eq 'http/1.0' -or $_.protocol -eq 'http/1.1'}).Count -lt 1){throw 'Transfer/protocol metrics invalid'}
        if((Get-SuiteKey @('b','a') 2) -ne (Get-SuiteKey @('a','b') 2) -or (Get-SuiteKey @('a','b') 1) -eq (Get-SuiteKey @('a','b') 2)){throw 'Suite comparison invalid'}
        $identity=Get-ClientIdentity
        if(!$identity.ContainsKey('version') -or !$identity.ContainsKey('client_sha256')){throw 'Identity schema invalid'}
        if(@($r.resources|Where-Object {$_.timings.duration_ms.samples -gt 0 -and $_.encoded_bytes -gt 0}).Count -lt 1){throw 'No completed per-resource timings'}
        $challenge=Test-Page ([Uri]::new($uri,'verification.html').AbsoluteUri)
        if($challenge.classification -ne 'verification_page' -or $challenge.eligible_for_page_comparison){throw 'Actual verification fixture not classified'}
    }finally{Stop-BenchmarkChrome -Strict}
    Write-Host 'Chrome CDP ordinary and verification pages, resource timings, comparison guards and isolated profile cleanup passed.'
    # Explicit success only after every assertion and strict cleanup.
    exit 0
}
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
[Windows.Forms.Application]::EnableVisualStyles()
$form=[Windows.Forms.Form]::new()
$form.Text='VoPreN Routing Benchmark 5 — RC19 / RC18 / RC17'
$form.ClientSize=[Drawing.Size]::new(760,790)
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
$urls=@('https://ya.ru/','https://www.ozon.ru/','https://www.avito.ru/','https://www.gosuslugi.ru/','https://www.sberbank.ru/','https://vk.com/','https://vk.ru/','https://www.wildberries.ru/','https://mail.ru/','https://rutube.ru/','https://github.com/','https://www.youtube.com/','https://chatgpt.com/')
foreach($url in $urls){[void]$sites.Items.Add($url,$true)}
[void](Label 'Версия VoPreN (укажите вручную)' 16 380 330 24)
$version=Combo @('RC19','RC18','RC17','RC16','RC15','RC14','RC11','Другая / оригинальная') 16 406 410
[void](Label 'Повторов на сайт' 446 380 298 24)
$repeat=Combo @('1','2','3') 446 406 298
[void](Label 'Маршрутизация (отметка оператора)' 16 443 728 24)
$policy=Combo @('Не указано','Обычная','Динамические домены и маски') 16 468 410
$focus=[Windows.Forms.CheckBox]::new();$focus.Text='Отдельный замер';$focus.SetBounds(446,468,298,32);$form.Controls.Add($focus)
$familyProbe=[Windows.Forms.CheckBox]::new();$familyProbe.Text='Дополнительно: DNS и IPv4/IPv6 (медленнее)';$familyProbe.SetBounds(16,505,728,30);$form.Controls.Add($familyProbe)
$run=Button 'Выполнить проверку' 16 550 240
$open=Button 'Открыть папку отчёта' 270 550 240
$status=Label 'Готово. Начните с режима 1 или выберите отдельный замер.' 16 600 728 80
[void](Label 'Отчёт содержит публичные имена хостов, количество ресурсов, ошибки, время и признаки выбранного маршрута. Не содержит IP-адресов, cookies, заголовков, URL-параметров или содержимого страниц. Маршрут Windows — косвенный признак, не доказательство обхода VPN.' 16 686 728 88)
$script:busy=$false
$script:refs=@{}
$script:phaseProtocol=$null
$script:suiteKey=$null
$script:clientLabel=$null
$script:clientIdentity=$null
$script:suiteId=$null
$script:done=@{}
$script:runIdentity=$null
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
    $label=[string]$version.SelectedItem
    $repeats=[int][string]$repeat.SelectedItem
    $key=Get-SuiteKey $chosen $repeats
    $identity=Get-ClientIdentity
    $focused=$focus.Checked
    $policyLabel=@('unspecified','static','dynamic')[$policy.SelectedIndex]
    if(!$chosen.Count){$status.Text='Выберите хотя бы один сайт.';return}
    if(!$focused -and $index -ne 0 -and $script:phaseProtocol -ne $proto){$status.Text='Для этого протокола сначала выполните режим 1 в текущем окне.';return}
    if(!$focused -and $index -ne 0 -and ($key -ne $script:suiteKey -or $label -ne $script:clientLabel -or $identity.client_sha256 -ne $script:clientIdentity.client_sha256)){$status.Text='Изменились сайты, повторы или клиент. Начните новый цикл с режима 1.';return}
    if(!$focused -and $index -ge 2 -and !$script:done.ContainsKey('full_tunnel')){$status.Text='Сначала полностью выполните режим 2.';return}
    if(!$focused -and $index -eq 3 -and !$script:done.ContainsKey('direct_exceptions')){$status.Text='Сначала полностью выполните режим 3.';return}
    if([Windows.Forms.MessageBox]::Show('Режим VoPreN уже выставлен? Во время теста не переключайте VPN. Будут открыты только выбранные публичные сайты и два сервиса определения IP.','Подтверждение','YesNo','Question') -ne 'Yes'){return}
    $script:busy=$true;$run.Enabled=$false;$mode.Enabled=$false;$protocol.Enabled=$false;$sites.Enabled=$false;$version.Enabled=$false;$repeat.Enabled=$false;$focus.Enabled=$false;$policy.Enabled=$false;$familyProbe.Enabled=$false
    try{
        if($index -eq 0 -or $focused){
            $script:refs=@{};$script:phaseProtocol=$proto;$script:suiteKey=$key;$script:clientLabel=$label;$script:clientIdentity=$identity;$script:suiteId=[Guid]::NewGuid().ToString('N');$script:done=@{}
            $script:DirectInterfaces=if($index -eq 0){@(Get-NetRoute -DestinationPrefix @('0.0.0.0/0','::/0') -ErrorAction SilentlyContinue|Select-Object -ExpandProperty InterfaceIndex -Unique)}else{@()}
        }
        $phase=@('baseline','full_tunnel','direct_exceptions','reconnected')[$index]
        $script:runIdentity=[Guid]::NewGuid().ToString('N')
        foreach($later in @('baseline','full_tunnel','direct_exceptions','reconnected')[$index..3]){$script:done.Remove($later)}
        $egress=@{}
        foreach($endpoint in @('https://api.ipify.org/','https://checkip.amazonaws.com/')){
            $hostName=Get-PublicHost $endpoint
            $ip=Get-Egress $endpoint
            if(!$script:refs.ContainsKey($hostName)){$script:refs[$hostName]=@{}}
            $ref=$script:refs[$hostName]
            if($index -eq 0){$ref.direct=$ip}
            if($index -eq 1){$ref.vpn=$ip}
            $egress[$hostName]=if($focused -and $index -ne 0){if($ip){'no_reference'}else{'unavailable'}}elseif($index -eq 0){if($ip){'reference_recorded'}else{'unavailable'}}else{Get-EgressComparison $ip $ref.direct $ref.vpn}
        }
        Write-Result ([ordered]@{schema=2;benchmark_version=5;focused=$focused;policy_label=$policyLabel;suite_id=$script:suiteId;phase_run_id=$script:runIdentity;client_label=$label;client=$identity;repeats=$repeats;sites=@($chosen|ForEach-Object {Get-PublicHost $_});kind='phase';utc=[DateTime]::UtcNow.ToString('o');protocol=$proto;phase=$phase;egress=$egress;reference_check='same endpoints compared in memory; changed exit not proof of selected VPN server'})
        Start-BenchmarkChrome
        $i=0
        for($sample=1;$sample -le $repeats;$sample++){
            foreach($url in $chosen){
                $i++;$status.Text="Проверка $i из $($chosen.Count*$repeats): $(Get-PublicHost $url)"
                [Windows.Forms.Application]::DoEvents()
                $result=Test-Page $url
                if($familyProbe.Checked){
                    $status.Text="DNS / IPv4 / IPv6: $(Get-PublicHost $url)"
                    [Windows.Forms.Application]::DoEvents()
                    try{$result.endpoint_probe=Measure-PublicEndpoint $url}catch{$result.endpoint_probe=@{state='probe_failed'}}
                }
                Write-Result ([ordered]@{schema=2;benchmark_version=5;focused=$focused;policy_label=$policyLabel;suite_id=$script:suiteId;phase_run_id=$script:runIdentity;client_label=$label;sample=$sample;kind='page';utc=[DateTime]::UtcNow.ToString('o');protocol=$proto;phase=$phase;result=$result})
            }
        }
        Write-Result ([ordered]@{schema=2;benchmark_version=5;focused=$focused;policy_label=$policyLabel;suite_id=$script:suiteId;phase_run_id=$script:runIdentity;kind='phase_complete';client_label=$label;protocol=$proto;phase=$phase;page_count=$i;utc=[DateTime]::UtcNow.ToString('o')})
        $script:done[$phase]=$true
        $status.Text="Режим завершён: $phase. Отчёт сохранён. Не закрывайте окно между режимами; выберите следующий."
    }catch{$status.Text='Ошибка запуска или записи отчёта. Проверьте наличие Chrome и доступ к папке.'}
    finally{Stop-BenchmarkChrome;$script:busy=$false;$run.Enabled=$true;$mode.Enabled=$true;$protocol.Enabled=$true;$sites.Enabled=$true;$version.Enabled=$true;$repeat.Enabled=$true;$focus.Enabled=$true;$policy.Enabled=$true;$familyProbe.Enabled=$true}
})
try{[void]$form.ShowDialog()}finally{Stop-BenchmarkChrome;$form.Dispose()}
