$ErrorActionPreference='Stop'
. (Join-Path $PSScriptRoot 'network-evidence.ps1')
function Assert($condition,[string]$message){if(!$condition){throw $message}}
Assert ((Get-EchoUri 'https://example.com/ip').Host -eq 'example.com') 'HTTPS parser'
foreach($bad in @('http://example.com','https://user:password@example.com/','https://example.com/?token=secret','https://example.com/#secret','https://localhost/')){
    $failed=$false;try{Get-EchoUri $bad|Out-Null}catch{$failed=$true};Assert $failed 'Unsafe URL accepted'
}
Assert ((Parse-EchoAddress ' 203.0.113.2 ') -eq '203.0.113.2') 'IPv4 parse'
Assert ((Parse-EchoAddress '2001:db8::1') -eq '2001:db8::1') 'IPv6 parse'
Assert ((Compare-Echo '203.0.113.2' '203.0.113.2') -eq 'same') 'same'
Assert ((Compare-Echo '203.0.113.2' '203.0.113.3') -eq 'changed') 'changed'
Assert ((Compare-Echo '' '203.0.113.3') -eq 'no_baseline') 'missing baseline'
Assert ((Compare-Echo '203.0.113.2' '') -eq 'unavailable') 'unavailable'
$raw=@{status='ok';address='203.0.113.2';family=4;dns_ok=$true;elapsed_ms=3;secret='synthetic-secret'}
$json=New-PublicObservation $raw '203.0.113.3'|ConvertTo-Json
Assert ($json -notmatch '203\.0\.113|synthetic-secret|address') 'Redaction'
Assert ((Invoke-Echo '').status -eq 'not_requested') 'Empty field must not use network'
Assert ((Get-LanObservation '').status -eq 'not_requested') 'Empty LAN field'
foreach($bad in @('8.8.8.8:53','192.168.1.1:0','192.168.1.1:65536','bad')){
    $failed=$false;try{Get-LanObservation $bad|Out-Null}catch{$failed=$true};Assert $failed 'Invalid LAN accepted'
}
foreach($file in @('RC6-Test-Assistant.ps1','network-evidence.ps1')){
    $tokens=$null;$errors=$null
    [void][Management.Automation.Language.Parser]::ParseFile((Join-Path $PSScriptRoot $file),[ref]$tokens,[ref]$errors)
    Assert ($errors.Count -eq 0) ('Syntax error: '+$file)
}
'Offline evidence checks passed. No external requests, GUI interaction or VPN tunnel tested.'
