param([switch]$SelfTest)
$ErrorActionPreference='Stop'
. (Join-Path $PSScriptRoot 'network-evidence.ps1')
. (Join-Path $PSScriptRoot 'routing-core.ps1')
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
[Windows.Forms.Application]::EnableVisualStyles()
$form=[Windows.Forms.Form]::new()
$form.Text='RC8 — проверка раздельного туннелирования'
$form.StartPosition='CenterScreen'
$form.ClientSize=[Drawing.Size]::new(820,645)
$form.MinimumSize=[Drawing.Size]::new(836,684)
$form.Font=[Drawing.Font]::new('Segoe UI',10)
$form.AutoScroll=$true
$form.AutoScaleMode='Dpi'
function Label([string]$text,[int]$x,[int]$y,[int]$w,[int]$h){$c=[Windows.Forms.Label]::new();$c.Text=$text;$c.SetBounds($x,$y,$w,$h);$form.Controls.Add($c);return $c}
function Field([string]$text,[int]$y){$c=[Windows.Forms.TextBox]::new();$c.Text=$text;$c.SetBounds(300,$y,500,27);$form.Controls.Add($c);return $c}
function Choice([string[]]$items,[int]$x,[int]$y,[int]$w){$c=[Windows.Forms.ComboBox]::new();$c.DropDownStyle='DropDownList';$c.Items.AddRange($items);$c.SelectedIndex=0;$c.SetBounds($x,$y,$w,28);$form.Controls.Add($c);return $c}
function Button([string]$text,[int]$x,[int]$y,[int]$w){$c=[Windows.Forms.Button]::new();$c.Text=$text;$c.SetBounds($x,$y,$w,36);$form.Controls.Add($c);return $c}
[void](Label 'Не меняет VPN и маршруты. Сначала замер без VPN, затем весь трафик через одну локацию VPN, далее оба режима раздельного туннеля. Не закрывайте окно между замерами.' 18 10 782 62)
[void](Label 'Адрес для прямого выхода' 18 77 280 28)
$direct=Field 'https://api.ipify.org/' 77
[void](Label 'Адрес для VPN-выхода' 18 115 280 28)
$vpn=Field 'https://checkip.amazonaws.com/' 115
[void](Label 'LAN IPv4:порт (необязательно)' 18 153 280 28)
$lan=Field '' 153
[void](Label 'HTTPS-сервисы увидят ваш внешний IP. Пустое поле = пропуск. В отчёт не попадают IP и URL. В списках RC8: в режиме исключений внесите первый адрес, в режиме только VPN — второй. Используйте именно эти домены.' 18 192 782 72)
[void](Label 'Протокол / режим / фаза' 18 267 782 25)
$proto=Choice @('VLESS','AWG','WG','other') 18 295 110
$mode=Choice @('Весь трафик','Исключения напрямую','Только указанные через VPN') 138 295 310
$phase=Choice @('До подключения','Подключено','После отключения','Повторное подключение') 458 295 342
[void](Label 'Количество правил (по интерфейсу клиента)' 18 336 390 25)
$count=[Windows.Forms.NumericUpDown]::new();$count.Maximum=1000000;$count.SetBounds(420,333,155,28);$form.Controls.Add($count)
[void](Label 'Время подключения, сек. (0 = не измерено)' 18 370 390 25)
$seconds=[Windows.Forms.NumericUpDown]::new();$seconds.Maximum=3600;$seconds.DecimalPlaces=1;$seconds.SetBounds(420,367,155,28);$form.Controls.Add($seconds)
$measure=Button 'Снять показания' 18 411 245
$folder=Button 'Открыть папку отчёта' 273 411 245
$status=Label 'Готово.' 18 456 782 48
$log=[Windows.Forms.TextBox]::new();$log.Multiline=$true;$log.ReadOnly=$true;$log.ScrollBars='Vertical';$log.SetBounds(18,508,782,120);$form.Controls.Add($log)
$script:refs=@{}
$script:session=[Guid]::NewGuid().ToString('N')
$script:path=Join-Path $PSScriptRoot ('RC8-Routing-'+$script:session+'.jsonl')
$measure.Add_Click({
    $measure.Enabled=$false
    try{
        $protocol=[string]$proto.SelectedItem
        $modeKey=@('all','direct_exceptions','vpn_only')[$mode.SelectedIndex]
        $phaseKey=@('baseline','connected','disconnected','reconnected')[$phase.SelectedIndex]
        $urls=[ordered]@{direct=$direct.Text.Trim();vpn=$vpn.Text.Trim()}
        foreach($url in $urls.Values){if($url){[void](Get-EchoUri $url)}}
        if($urls.direct -and $urls.direct -eq $urls.vpn){throw 'Use two distinct destinations'}
        if($urls.direct -or $urls.vpn){
            if([Windows.Forms.MessageBox]::Show('Отправить HTTPS-запросы указанным сервисам? Они увидят внешний IP текущего соединения.','Проверка выхода','YesNo','Question') -ne 'Yes'){return}
        }
        $status.Text='Сбор показаний...';$status.Refresh()
        $record=[ordered]@{schema=1;utc=[DateTime]::UtcNow.ToString('o');protocol=$protocol;mode=$modeKey;phase=$phaseKey;declared_rule_count=[int]$count.Value;declared_connect_seconds=if($seconds.Value -gt 0){[double]$seconds.Value}else{$null};snapshot=(& (Join-Path $PSScriptRoot 'route-snapshot.ps1') -Mode $modeKey -Phase $phaseKey -Protocol $protocol -RuleCount ([int]$count.Value)|ConvertFrom-Json);probes=[ordered]@{};lan=$null;release_approved=$false}
        foreach($role in $urls.Keys){
            $url=$urls[$role]
            $raw=Invoke-Echo $url
            $key=$protocol+'|'+$role+'|'+$url
            if(!$script:refs.ContainsKey($key)){$script:refs[$key]=@{direct=$null;vpn=$null}}
            $refs=$script:refs[$key]
            if($modeKey -eq 'all' -and $phaseKey -eq 'baseline'){
                $refs.direct=$raw;$refs.vpn=$null
            }
            if($modeKey -eq 'all' -and $phaseKey -in @('connected','reconnected')){$refs.vpn=$raw}
            $expected=Get-ExpectedExit $modeKey $phaseKey $role
            $record.probes[$role]=[ordered]@{status=$raw.status;family=$raw.family;dns_ok=$raw.dns_ok;elapsed_ms=$raw.elapsed_ms;expected=$expected;vs_direct=(Get-ReferenceComparison $raw $refs.direct);vs_vpn=(Get-ReferenceComparison $raw $refs.vpn);result=(Compare-RouteProbe $raw $refs.direct $refs.vpn $expected)}
        }
        $record.lan=Get-LanObservation $lan.Text
        [IO.File]::AppendAllText($script:path,((ConvertTo-Json -InputObject $record -Depth 12 -Compress)+[Environment]::NewLine),[Text.UTF8Encoding]::new($false))
        $log.AppendText(('{0} / {1}: direct={2}; vpn={3}; IPv4={4}; IPv6={5}' -f $modeKey,$phaseKey,$record.probes.direct.result,$record.probes.vpn.result,$record.snapshot.ipv4.total,$record.snapshot.ipv6.total)+[Environment]::NewLine)
        $status.Text='Записано. matches_expected = совпал ожидаемый выход; opposite_exit = противоположный; different_exit = иной IP, нужна проверка.'
    }catch{$status.Text='Замер не завершён. Проверьте адреса, LAN и доступ к папке отчёта.'}
    finally{$measure.Enabled=$true}
})
$folder.Add_Click({Start-Process explorer.exe -ArgumentList ('"'+$PSScriptRoot+'"')})
if($SelfTest){if($form.Controls.Count -lt 15){throw 'Missing controls'};$form.Dispose();return}
try{[void]$form.ShowDialog()}finally{$form.Dispose()}
