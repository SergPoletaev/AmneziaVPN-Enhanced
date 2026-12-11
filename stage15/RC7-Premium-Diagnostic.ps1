$ErrorActionPreference='Stop'
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
[Windows.Forms.Application]::EnableVisualStyles()
$form=[Windows.Forms.Form]::new()
$form.Text='AmneziaVPN Enhanced RC7 — диагностика Premium'
$form.StartPosition='CenterScreen'
$form.ClientSize=[Drawing.Size]::new(790,560)
$form.MinimumSize=[Drawing.Size]::new(806,599)
$form.Font=[Drawing.Font]::new('Segoe UI',10)
$form.AutoScroll=$true
function L([string]$t,[int]$x,[int]$y,[int]$w,[int]$h){$c=[Windows.Forms.Label]::new();$c.Text=$t;$c.SetBounds($x,$y,$w,$h);$form.Controls.Add($c);return $c}
function B([string]$t,[int]$x,[int]$y,[int]$w){$c=[Windows.Forms.Button]::new();$c.Text=$t;$c.SetBounds($x,$y,$w,36);$form.Controls.Add($c);return $c}
[void](L 'Без установки, изменения маршрутов, служб и настроек официального клиента. Ввод ключа локальный; в отчёт попадают только статусы и счётчики.' 18 12 750 52)
[void](L 'Ключ Premium (vpn://)' 18 76 750 24)
$key=[Windows.Forms.TextBox]::new();$key.UseSystemPasswordChar=$true;$key.MaxLength=1048576;$key.SetBounds(18,102,750,28);$form.Controls.Add($key)
[void](L 'Публичный RSA-ключ шлюза — необязательно, только из доверенного источника.' 18 142 750 30)
$profileLabel=L 'Не задан. В RC7 публичный ключ шлюза отсутствует.' 18 174 500 35
$choose=B 'Выбрать PEM…' 580 166 188
$inspect=B 'Проверить формат' 18 225 235
$connect=B 'Проверить доступность' 263 225 245
$account=B 'Запросить подписку' 518 225 250
$account.Enabled=$false
$save=B 'Сохранить отчёт' 18 272 235
$clear=B 'Очистить ключ' 263 272 245
$status=L 'Готово. Сначала проверьте доступность и формат.' 18 320 750 50
$out=[Windows.Forms.TextBox]::new();$out.Multiline=$true;$out.ReadOnly=$true;$out.ScrollBars='Vertical';$out.SetBounds(18,374,750,166);$form.Controls.Add($out)
$script:pem=''
$script:reports=[Collections.Generic.List[object]]::new()
$script:ready=$false
function Invoke-Check([string]$action) {
 $inspect.Enabled=$false;$connect.Enabled=$false;$account.Enabled=$false;$choose.Enabled=$false;$save.Enabled=$false;$clear.Enabled=$false
 $proc=$null
 try{
  if($action -eq 'inspect'){$script:ready=$false}
  $status.Text='Выполняется проверка…';$status.Refresh()
  $data=[ordered]@{action=$action;key=if($action -eq 'connectivity'){''}else{$key.Text};public_pem=if($action -eq 'connectivity'){''}else{$script:pem}}
  $info=[Diagnostics.ProcessStartInfo]::new();$info.FileName=Join-Path $PSScriptRoot 'Premium-Diagnostic-Core.exe'
  $info.WorkingDirectory=$PSScriptRoot;$info.UseShellExecute=$false;$info.CreateNoWindow=$true
  $info.RedirectStandardInput=$true;$info.RedirectStandardOutput=$true;$info.RedirectStandardError=$true
  # Use primitive strings only and explicit BOM-free UTF-8 bytes. Windows PowerShell
  # Get-Content can attach ETS properties to strings, which ConvertTo-Json may serialize.
  $json=ConvertTo-Json -InputObject $data -Compress -Depth 3
  $check=ConvertFrom-Json -InputObject $json -ErrorAction Stop
  foreach($field in @('action','key','public_pem')){if($check.$field -isnot [string]){throw 'Invalid local JSON field type'}}
  $bytes=[Text.UTF8Encoding]::new($false).GetBytes($json)
  $proc=[Diagnostics.Process]::Start($info)
  $stdout=$proc.StandardOutput.ReadToEndAsync();$stderr=$proc.StandardError.ReadToEndAsync()
  $pipe=$proc.StandardInput.BaseStream
  try{$pipe.Write($bytes,0,$bytes.Length);$pipe.Flush()}finally{$pipe.Close()}
  if(!$proc.WaitForExit(25000)){$proc.Kill();[void]$proc.WaitForExit(5000);throw 'Timeout'}
  if($proc.ExitCode -ne 0){throw 'Core failed'}
  $raw=$stdout.GetAwaiter().GetResult()|ConvertFrom-Json -ErrorAction Stop
  # Explicit allowlist; do not include exception text, stderr or input.
  $report=[ordered]@{utc=[DateTime]::UtcNow.ToString('o');schema=1;status=$raw.status;key_recognized=$raw.key_recognized;gateway_key_ready=$raw.gateway_key_ready;request_started=$raw.request_started;reply_decrypted=$raw.reply_decrypted;api_status=$raw.api_status;country_count=$raw.country_count;expiry_field_present=$raw.expiry_field_present;dns_ok=$raw.dns_ok;tcp_ok=$raw.tcp_ok;elapsed_ms=$raw.elapsed_ms}
  $script:reports.Add($report);$out.AppendText(($report|ConvertTo-Json -Compress)+[Environment]::NewLine)
  if($action -eq 'inspect'){$script:ready=($raw.status -eq 'ready_for_explicit_account_request')}
  switch($raw.status){
   'gateway_public_key_missing_or_invalid' {$status.Text='Формат Premium распознан. Доверенный ключ шлюза отсутствует или некорректен; запрос НЕ отправлен.'}
   'invalid_input' {$script:ready=$false;$status.Text='Ядро не приняло входной JSON. Запрос не отправлен.'}
   'unsupported_or_invalid_key' {$status.Text='Формат ключа не распознан как поддерживаемый современный Premium.'}
   'connectivity_checked' {$status.Text="DNS: $($raw.dns_ok); TCP: $($raw.tcp_ok). Это не проверка авторизации."}
   'ready_for_explicit_account_request' {$status.Text='Формат ключа и RSA PEM корректны. Подлинность PEM должна быть подтверждена вами.'}
   'account_info_received' {$status.Text="Получен расшифрованный ответ с данными аккаунта. Локаций: $($raw.country_count). Туннель не проверен."}
   'api_rejected' {$status.Text="Шлюз вернул ошибку API: $($raw.api_status)."}
   default {$status.Text="Результат: $($raw.status). Сохраните отчёт."}
  }
 }catch{$script:ready=$false;$status.Text='Ошибка запуска или получения диагностического результата. Ключ в отчёт не записан.'}
 finally{
  if($proc){$proc.Dispose()}
  $inspect.Enabled=$true;$connect.Enabled=$true;$choose.Enabled=$true;$save.Enabled=$true;$clear.Enabled=$true;$account.Enabled=$script:ready
 }
}
$key.Add_TextChanged({$script:ready=$false;$account.Enabled=$false})
$choose.Add_Click({
 $d=[Windows.Forms.OpenFileDialog]::new();$d.Filter='Public PEM (*.pem)|*.pem|All files (*.*)|*.*'
 try{
  if($d.ShowDialog($form) -ne 'OK'){return}
  $script:pem='';$script:ready=$false;$account.Enabled=$false
  if((Get-Item -LiteralPath $d.FileName).Length -gt 32768){throw 'Size'}
  $script:pem=[IO.File]::ReadAllText($d.FileName,[Text.UTF8Encoding]::new($false))
  $profileLabel.Text='PEM выбран локально. Требуется проверка формата.'
 }catch{$profileLabel.Text='Не удалось прочитать PEM.'}finally{$d.Dispose()}
})
$inspect.Add_Click({Invoke-Check 'inspect'})
$connect.Add_Click({Invoke-Check 'connectivity'})
$account.Add_Click({
 if(!$script:ready){return}
 if([Windows.Forms.MessageBox]::Show('Запрос будет отправлен в зашифрованном конверте libagw на штатный прямой шлюз Amnezia. Продолжайте только если вы подтвердили происхождение PEM. Не используется импорт конфигурации или подключение VPN.','Подтверждение запроса','YesNo','Warning') -eq 'Yes'){Invoke-Check 'account'}
})
$clear.Add_Click({$key.Clear();$script:ready=$false;$account.Enabled=$false})
$save.Add_Click({
 $d=[Windows.Forms.SaveFileDialog]::new();$d.Filter='JSON (*.json)|*.json';$d.FileName='RC7-Premium-Diagnostic.json'
 try{if($d.ShowDialog($form) -ne 'OK'){return}
  if([IO.Path]::GetExtension($d.FileName) -ne '.json'){throw 'JSON only'}
  $stream=[IO.File]::Open($d.FileName,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write)
  try{$w=[IO.StreamWriter]::new($stream,[Text.UTF8Encoding]::new($false));try{$w.Write((ConvertTo-Json -InputObject $script:reports.ToArray() -Depth 5))}finally{$w.Dispose()}}finally{$stream.Dispose()}
  $status.Text='Обезличенный отчёт сохранён.'
 }catch{$status.Text='Выберите новый JSON-файл.'}finally{$d.Dispose()}
})
$form.Add_FormClosed({$key.Clear();$script:pem=''})
[void]$form.ShowDialog()
$form.Dispose()
