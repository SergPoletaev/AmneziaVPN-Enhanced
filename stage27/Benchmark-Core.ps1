# Windows PowerShell 5.1 / PowerShell 7. No external browser or runtime download.
$ErrorActionPreference='Stop'
$script:Browser=$null
$script:Profile=$null
$script:Port=0
$script:Socket=$null
$script:Sequence=0
$script:Requests=@{}
$script:Navigation=$null
$script:RouteCache=@{}
$script:DirectInterfaces=@()
function Get-SuiteKey([string[]]$urls,[int]$repeats){
    return (($urls | Sort-Object -Unique) -join '|')+';'+$repeats
}
function Get-ClientIdentity {
    try {
        $service=Get-CimInstance Win32_Service -Filter "Name='AmneziaVPN-service'" -ErrorAction Stop
        if(!$service){return @{brand='unknown';version='unknown';client_sha256=$null}}
        $path=$service.PathName.Trim('"')
        if([IO.Path]::GetFileName($path) -ine 'AmneziaVPN-service.exe'){return @{brand='unknown';version='unknown';client_sha256=$null}}
        $exe=Join-Path (Split-Path -Parent $path) 'AmneziaVPN.exe'
        $v=[Diagnostics.FileVersionInfo]::GetVersionInfo($exe)
        $brand=if($v.ProductName -in @('VoPreN','Vopren','AmneziaVPN')){$v.ProductName}else{'unknown'}
        $version=if($v.ProductVersion -match '^[0-9A-Za-z. +_-]{1,64}$'){$v.ProductVersion}else{'unknown'}
        return @{brand=$brand;version=$version;client_sha256=(Get-FileHash -LiteralPath $exe -Algorithm SHA256).Hash.ToLowerInvariant()}
    }catch{return @{brand='unknown';version='unknown';client_sha256=$null}}
}
function Find-Chrome {
    $paths=@()
    foreach($root in @($env:ProgramFiles,[Environment]::GetEnvironmentVariable('ProgramFiles(x86)'),$env:LOCALAPPDATA)){
        if($root){$paths+=Join-Path $root 'Google\Chrome\Application\chrome.exe'}
    }
    foreach($key in @('HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\App Paths\chrome.exe','HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\App Paths\chrome.exe')){
        if(Test-Path -LiteralPath $key){$paths+=(Get-Item -LiteralPath $key).GetValue('')}
    }
    $found=$paths|Where-Object {$_ -and (Test-Path -LiteralPath $_ -PathType Leaf)}|Select-Object -First 1
    if(!$found){throw 'Chrome not found'}
    return $found
}
function Start-BenchmarkChrome {
    if($script:Browser){throw 'Browser already started'}
    $script:Profile=Join-Path ([IO.Path]::GetTempPath()) ('VoPreN-Benchmark-'+[Guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $script:Profile|Out-Null
    $exe=Find-Chrome
    $args=@('--headless=new','--remote-debugging-port=0','--remote-debugging-address=127.0.0.1',('--user-data-dir="'+$script:Profile+'"'),'--no-first-run','--no-default-browser-check','--disable-background-networking','--disable-sync','--disable-extensions','about:blank')
    $script:Browser=Start-Process -FilePath $exe -ArgumentList $args -PassThru
    $file=Join-Path $script:Profile 'DevToolsActivePort'
    $watch=[Diagnostics.Stopwatch]::StartNew()
    do {
        $script:Browser.Refresh()
        if($script:Browser.HasExited){throw 'Isolated Chrome exited'}
        if(Test-Path -LiteralPath $file){
            $lines=@(Get-Content -LiteralPath $file -ErrorAction SilentlyContinue)
            if($lines.Count -ge 2 -and $lines[0] -match '^\d+$'){
                $script:Port=[int]$lines[0];break
            }
        }
        Start-Sleep -Milliseconds 150
    }while($watch.Elapsed.TotalSeconds -lt 20)
    if($script:Port -le 0){throw 'Chrome debugging endpoint unavailable'}
}
function Stop-Page {
    if($script:Socket){$script:Socket.Dispose();$script:Socket=$null}
}
function Stop-BenchmarkChrome {
    param([switch]$Strict)
    Stop-Page
    $cleanupFailure=$null
    if($script:Browser){
        try{
            $script:Browser.Refresh()
            if(!$script:Browser.HasExited){
                # Terminate only the isolated process we launched, never other Chrome instances.
                # Use a process handle, not a native invocation that modifies LASTEXITCODE.
                $killer=Start-Process -FilePath "$env:SystemRoot\System32\taskkill.exe" -ArgumentList @('/PID',"$($script:Browser.Id)",'/T','/F') -WindowStyle Hidden -PassThru
                try{
                    if(!$killer.WaitForExit(10000)){
                        $killer.Kill()
                        [void]$killer.WaitForExit(3000)
                        throw 'Isolated Chrome shutdown command timed out'
                    }
                    # taskkill can report a nonzero status if Chrome exited
                    # concurrently. Judge the postcondition, not that status.
                    if(!$script:Browser.WaitForExit(5000)){throw 'Isolated Chrome still running'}
                }finally{$killer.Dispose()}
            }
        }catch{$cleanupFailure=$_.Exception.Message}
        finally{$script:Browser.Dispose();$script:Browser=$null}
    }
    if($script:Profile -and (Split-Path $script:Profile -Leaf) -match '^VoPreN-Benchmark-[0-9a-f]{32}$'){
        # Chromium subprocesses may release profile files just after exit.
        for($attempt=0;$attempt -lt 20;$attempt++){
            if(!(Test-Path -LiteralPath $script:Profile)){break}
            try{Remove-Item -LiteralPath $script:Profile -Recurse -Force -ErrorAction Stop}catch{}
            if(!(Test-Path -LiteralPath $script:Profile)){break}
            Start-Sleep -Milliseconds 200
        }
        if(Test-Path -LiteralPath $script:Profile){$cleanupFailure='Isolated Chrome profile not removed'}
    }
    $script:Profile=$null;$script:Port=0
    if($cleanupFailure){
        if($Strict){throw $cleanupFailure}
        Write-Warning $cleanupFailure
    }
}
function Get-RouteHint([string]$ip){
    if(!$ip){return 'unknown'}
    if($script:RouteCache.ContainsKey($ip)){return $script:RouteCache[$ip]}
    $hint='unknown'
    try{
        $parsed=[Net.IPAddress]::Parse($ip)
        if([Net.IPAddress]::IsLoopback($parsed)){$hint='loopback_or_proxy'}
        else{
            $routes=@(Find-NetRoute -RemoteIPAddress $ip -ErrorAction Stop|Where-Object {$_.PSObject.Properties['DestinationPrefix']})
            if($routes.Count -eq 1){
                $idx=[int]$routes[0].InterfaceIndex
                if($script:DirectInterfaces.Count -eq 0){$hint='no_baseline'}
                elseif($idx -in $script:DirectInterfaces){$hint='baseline_interface'}
                else{$hint='different_interface'}
            }
        }
    }catch{}
    $script:RouteCache[$ip]=$hint
    return $hint
}
function Get-PublicHost([string]$url){
    try{$u=[Uri]$url;if($u.Scheme -in @('http','https')){return $u.IdnHost.ToLowerInvariant()}}catch{}
    return ''
}
function Get-TimingDelta($begin,$end){
    if($null -eq $begin -or $null -eq $end){return $null}
    $v=([double]$end-[double]$begin)*1000
    if($v -ge 0 -and $v -le 120000){return [Math]::Round($v,1)}
    return $null
}
function Get-TimingField($timing,[string]$begin,[string]$end){
    if(!$timing -or $null -eq $timing.$begin -or $null -eq $timing.$end){return $null}
    $a=[double]$timing.$begin;$b=[double]$timing.$end
    if($a -lt 0 -or $b -lt $a -or $b-$a -gt 120000){return $null}
    return [Math]::Round($b-$a,1)
}
function Summarize-Timing($rows,[string]$field){
    $v=@($rows|ForEach-Object {$_.$field}|Where-Object {$null -ne $_}|Sort-Object)
    if(!$v.Count){return @{samples=0;median_ms=$null;max_ms=$null}}
    $mid=[int][Math]::Floor($v.Count/2)
    $median=if($v.Count%2){$v[$mid]}else{([double]$v[$mid-1]+[double]$v[$mid])/2}
    return @{samples=$v.Count;median_ms=[Math]::Round($median,1);max_ms=$v[-1]}
}
function Track-Event($m) {
    if(!$m.method){return}
    $p=$m.params
    switch($m.method){
        'Network.requestWillBeSent' {
            $hostName=Get-PublicHost $p.request.url
            if(!$hostName){return}
            $key=[string]$p.requestId
            if($p.redirectResponse -and $script:Requests.ContainsKey($key)){
                $old=$script:Requests[$key];$old.status=[int]$p.redirectResponse.status
                $old.remote_ip=[string]$p.redirectResponse.remoteIPAddress
                $old.finished=$true
                $old.is_redirect=$true
                $old.duration_ms=Get-TimingDelta $old.start_timestamp $p.timestamp
                $script:Requests[$key+'-redirect-'+$script:Requests.Count]=$old
            }
            $script:Requests[$key]=[ordered]@{host=$hostName;kind=[string]$p.type;frame_id=[string]$p.frameId;is_redirect=$false;status=0;finished=$false;failed=$false;canceled=$false;route='unknown';remote_ip='';ttfb_ms=$null;http_protocol='unknown';encoded_bytes=$null;start_timestamp=$p.timestamp;duration_ms=$null;dns_ms=$null;connect_ms=$null;tls_ms=$null;response_wait_ms=$null;download_ms=$null;response_timestamp=$null}
        }
        'Network.responseReceived' {
            $key=[string]$p.requestId
            if(!$script:Requests.ContainsKey($key)){return}
            $entry=$script:Requests[$key]
            $entry.kind=[string]$p.type
            $entry.status=[int]$p.response.status
            $entry.remote_ip=[string]$p.response.remoteIPAddress
            $entry.response_timestamp=$p.timestamp
            $entry.dns_ms=Get-TimingField $p.response.timing 'dnsStart' 'dnsEnd'
            $entry.connect_ms=Get-TimingField $p.response.timing 'connectStart' 'connectEnd'
            $entry.tls_ms=Get-TimingField $p.response.timing 'sslStart' 'sslEnd'
            $entry.response_wait_ms=Get-TimingField $p.response.timing 'sendEnd' 'receiveHeadersStart'
            if([string]$p.response.protocol -match '^(http/1\.[01]|h2|h3(?:-[0-9]+)?|quic)$'){$entry.http_protocol=[string]$p.response.protocol}
            if($p.response.timing -and $p.response.timing.receiveHeadersEnd -ge 0){
                $entry.ttfb_ms=[Math]::Round([double]$p.response.timing.receiveHeadersEnd,1)
            }
        }
        'Network.loadingFinished' {
            $key=[string]$p.requestId
            if($script:Requests.ContainsKey($key)){
                $entry=$script:Requests[$key];$entry.finished=$true
                $entry.duration_ms=Get-TimingDelta $entry.start_timestamp $p.timestamp
                $entry.download_ms=Get-TimingDelta $entry.response_timestamp $p.timestamp
                if($null -ne $p.encodedDataLength -and [double]$p.encodedDataLength -ge 0){$entry.encoded_bytes=[double]$p.encodedDataLength}
            }
        }
        'Network.loadingFailed' {
            $key=[string]$p.requestId
            if($script:Requests.ContainsKey($key)){
                $entry=$script:Requests[$key];$entry.finished=$true
                $entry.duration_ms=Get-TimingDelta $entry.start_timestamp $p.timestamp
                $entry.canceled=[bool]$p.canceled
                $entry.failed=!$entry.canceled
                # Keep Chromium error category only, not full request URLs or headers.
                if([string]$p.errorText -match '^net::ERR_[A-Z0-9_]+$'){$entry.error=[string]$p.errorText}
            }
        }
        'Page.loadEventFired' {$script:Navigation=[DateTime]::UtcNow}
    }
}
function Receive-Cdp([int]$seconds=20){
    $buf=New-Object byte[] 65536
    $stream=[IO.MemoryStream]::new()
    $cts=[Threading.CancellationTokenSource]::new([TimeSpan]::FromSeconds($seconds))
    try{
        do{
            $part=$script:Socket.ReceiveAsync([ArraySegment[byte]]::new($buf),$cts.Token).GetAwaiter().GetResult()
            if($part.MessageType -eq [Net.WebSockets.WebSocketMessageType]::Close){throw 'Chrome CDP closed'}
            $stream.Write($buf,0,$part.Count)
            if($stream.Length -gt 16MB){throw 'Unexpected CDP message size'}
        }while(!$part.EndOfMessage)
        $m=ConvertFrom-Json -InputObject ([Text.Encoding]::UTF8.GetString($stream.ToArray()))
        Track-Event $m
        return $m
    }finally{$cts.Dispose();$stream.Dispose()}
}
function Send-Cdp([string]$method,$parameters=@{},[int]$timeout=20){
    $script:Sequence++
    $id=$script:Sequence
    $bytes=[Text.Encoding]::UTF8.GetBytes((ConvertTo-Json -InputObject @{id=$id;method=$method;params=$parameters} -Compress -Depth 12))
    [void]$script:Socket.SendAsync([ArraySegment[byte]]::new($bytes),[Net.WebSockets.WebSocketMessageType]::Text,$true,[Threading.CancellationToken]::None).GetAwaiter().GetResult()
    $watch=[Diagnostics.Stopwatch]::StartNew()
    do {
        $remain=[Math]::Max(1,[int][Math]::Ceiling($timeout-$watch.Elapsed.TotalSeconds))
        $m=Receive-Cdp $remain
        if($m.id -eq $id){
            if($m.error){throw ('CDP command failed: '+$method)}
            return $m.result
        }
    }while($watch.Elapsed.TotalSeconds -lt $timeout)
    throw ('CDP command timeout: '+$method)
}
# Observational classification only. Never solve or bypass verification.
# Optional, bounded read-only address family measurements. No forced IPs,
# network settings, custom resolvers, credentials or redirects.
function Measure-PublicEndpoint([string]$url){
    $uri=[Uri]$url
    if($uri.Scheme -ne 'https' -or !$uri.IsDefaultPort -or $uri.UserInfo -or $uri.Query -or $uri.Fragment){throw 'Expected public HTTPS URL'}
    $hostName=$uri.IdnHost
    $result=[ordered]@{host=$hostName;dns=@{};https=@{}}
    foreach($family in @('A','AAAA')){
        $timer=[Diagnostics.Stopwatch]::StartNew()
        $answers=@();$state='no_answer'
        try{
            $answers=@(Resolve-DnsName -Name $hostName -Type $family -DnsOnly -QuickTimeout -ErrorAction Stop|Where-Object {$_.Type -eq $family -and $_.IPAddress}|Select-Object -ExpandProperty IPAddress -Unique)
            if($answers.Count){$state='answered'}
        }catch{$state='lookup_failed'}
        $result.dns[$family]=@{state=$state;answer_count=$answers.Count;wall_ms=[Math]::Round($timer.Elapsed.TotalMilliseconds)}
        # Record only aggregate interface hints, not IPs.
        $hints=@{}
        foreach($ip in @($answers|Select-Object -First 32)){
            $hint=Get-RouteHint $ip
            if(!$hints.ContainsKey($hint)){$hints[$hint]=0};$hints[$hint]++
        }
        $result.dns[$family].route_hints=$hints
    }
    foreach($family in @('4','6')){
        $format='%{http_code}|%{time_namelookup}|%{time_connect}|%{time_appconnect}|%{time_starttransfer}|%{time_total}'
        $raw=& curl.exe "-$family" --head --silent --noproxy '*' --connect-timeout 4 --max-time 9 --output NUL --write-out $format $url 2>$null
        $code=$LASTEXITCODE
        $v=([string]($raw -join '')).Split('|')
        $item=[ordered]@{curl_exit=$code;http_status=$null;dns_ms=$null;connect_ms=$null;tls_ms=$null;ttfb_ms=$null;total_ms=$null}
        if($v.Count -eq 6 -and $v[0] -match '^\d{3}$'){
            $item.http_status=[int]$v[0]
            foreach($pair in @(@('dns_ms',1),@('connect_ms',2),@('tls_ms',3),@('ttfb_ms',4),@('total_ms',5))){
                $number=0.0
                if([double]::TryParse($v[$pair[1]],[Globalization.NumberStyles]::Float,[Globalization.CultureInfo]::InvariantCulture,[ref]$number) -and $number -gt 0){$item[$pair[0]]=[Math]::Round($number*1000,1)}
            }
        }
        $result.https[$family]=$item
    }
    return $result
}
function Get-PageClassification($metrics,$documents,[string]$issue){
    if($metrics -and $metrics.challenge_visible -eq $true){return 'verification_page'}
    $main=@($documents|Where-Object {$_.main_document -eq $true -and $_.is_redirect -ne $true})
    if($main.Count -eq 1){
        $code=[int]$main[0].status
        if($code -in @(401,403,429)){return 'access_restricted'}
        if($code -ge 400){return 'http_error'}
    }
    if($issue){return 'incomplete_or_network_error'}
    if($metrics -and $metrics.ready -eq 'complete'){return 'loaded_no_challenge_detected'}
    return 'indeterminate'
}
function Test-Page([string]$Url){
    $script:Requests=@{};$script:Navigation=$null
    $script:MainFrameId=''
    $script:RouteCache=@{}
    $page=$null;$result=$null
    $watch=[Diagnostics.Stopwatch]::StartNew()
    $issue=$null;$metrics=$null
    try{
        $page=Invoke-RestMethod -Uri ("http://127.0.0.1:"+$script:Port+"/json/new?about:blank") -Method Put -TimeoutSec 5
        $ws=[Uri]$page.webSocketDebuggerUrl
        if($ws.Host -ne '127.0.0.1' -or $ws.Port -ne $script:Port){throw 'Unexpected CDP target'}
        $script:Socket=[Net.WebSockets.ClientWebSocket]::new()
        $cts=[Threading.CancellationTokenSource]::new([TimeSpan]::FromSeconds(5))
        try{[void]$script:Socket.ConnectAsync($ws,$cts.Token).GetAwaiter().GetResult()}finally{$cts.Dispose()}
        $null=Send-Cdp 'Page.enable'
        $null=Send-Cdp 'Network.enable'
        $null=Send-Cdp 'Network.setCacheDisabled' @{cacheDisabled=$true}
        $watch.Restart()
        $nav=Send-Cdp 'Page.navigate' @{url=$Url} 25
        $script:MainFrameId=[string]$nav.frameId
        if($nav.errorText){$issue='navigation_error'}
        while(!$script:Navigation -and !$issue -and $watch.Elapsed.TotalSeconds -lt 35){
            $null=Receive-Cdp ([Math]::Max(1,[int][Math]::Ceiling(35-$watch.Elapsed.TotalSeconds)))
        }
        if(!$script:Navigation -and !$issue){$issue='load_timeout'}
        if($script:Navigation -or $issue -eq 'load_timeout'){
            if($script:Navigation){Start-Sleep -Seconds 3}
            # Only a boolean leaves the browser, not page content.
            $expr='(()=>{const n=performance.getEntriesByType("navigation")[0];const t=(document.title+"\n"+(document.body?document.body.innerText.slice(0,5000):"")).toLowerCase();const challenge=/проверка (на робота|на бота|браузера)|подтвердите,? что вы не робот|проверяем,? что вы человек|verify (that )?you are (a )?human|checking your browser|confirm you are not a robot/.test(t);return {load_ms:n&&n.loadEventEnd>0?n.loadEventEnd:null,ttfb_ms:n&&n.responseStart>0?n.responseStart:null,dom_ms:n&&n.domContentLoadedEventEnd>0?n.domContentLoadedEventEnd:null,images:document.images.length,images_ok:Array.from(document.images).filter(i=>i.complete&&i.naturalWidth>0).length,ready:document.readyState,challenge_visible:challenge}})()'
            $ev=Send-Cdp 'Runtime.evaluate' @{expression=$expr;returnByValue=$true} 10
            $metrics=$ev.result.value
        }
    }catch{
        # Never persist raw exception text (it can include URLs).
        if(!$issue){$issue='browser_or_timeout'}
    }finally{
        Stop-Page
        if($page){try{$null=Invoke-RestMethod -Uri ("http://127.0.0.1:"+$script:Port+"/json/close/"+$page.id) -TimeoutSec 5}catch{}}
    }
    # Defer synchronous route lookups until after navigation timing capture.
    # Explicit objects prevent Group-Object from treating OrderedDictionary keys as absent properties.
    $elapsed=[Math]::Round($watch.Elapsed.TotalMilliseconds)
    $rows=@(foreach($entry in $script:Requests.Values){
        $entry.route=Get-RouteHint $entry.remote_ip
        $address=$null
        $entry.address_family=if([Net.IPAddress]::TryParse([string]$entry.remote_ip,[ref]$address)){if($address.AddressFamily -eq [Net.Sockets.AddressFamily]::InterNetwork){'IPv4'}else{'IPv6'}}else{'unknown'}
        [pscustomobject]$entry
    })
    $counts=@{
        total=$rows.Count
        ok=@($rows|Where-Object {$_.finished -and !$_.failed -and !$_.canceled -and $_.status -ge 200 -and $_.status -lt 400}).Count
        http_errors=@($rows|Where-Object {$_.status -ge 400}).Count
        network_errors=@($rows|Where-Object {$_.failed}).Count
        canceled=@($rows|Where-Object {$_.canceled}).Count
        pending=@($rows|Where-Object {!$_.finished}).Count
    }
    $resources=@($rows|Group-Object -Property { $_.host }, { $_.kind }, { $_.route }|ForEach-Object {
        $g=@($_.Group)
        $timings=@{}
        foreach($field in @('duration_ms','dns_ms','connect_ms','tls_ms','response_wait_ms','download_ms')){
            $timings[$field]=Summarize-Timing $g $field
        }
        $completed=@($g|Where-Object {$null -ne $_.encoded_bytes})
        $groupBytes=if($completed.Count){[double](($completed|Measure-Object encoded_bytes -Sum).Sum)}else{$null}
        [ordered]@{host=$g[0].host;kind=$g[0].kind;route_hint=$g[0].route;count=$g.Count;timings=$timings;encoded_bytes=$groupBytes;ok=@($g|Where-Object {$_.finished -and !$_.failed -and !$_.canceled -and $_.status -ge 200 -and $_.status -lt 400}).Count;pending=@($g|Where-Object {!$_.finished}).Count;statuses=@($g|Group-Object status|ForEach-Object {[ordered]@{code=[int]$_.Name;count=$_.Count}});http_errors=@($g|Where-Object {$_.status -ge 400}).Count;network_errors=@($g|Where-Object {$_.failed}).Count;errors=@($g|ForEach-Object {$_.error}|Where-Object {$_}|Select-Object -Unique)}
    })
    $documents=@($rows|Where-Object {$_.kind -eq 'Document'}|ForEach-Object {[ordered]@{host=$_.host;status=$_.status;main_document=([bool]$script:MainFrameId -and $_.frame_id -eq $script:MainFrameId);is_redirect=$_.is_redirect;route_hint=$_.route;finished=$_.finished;error=$_.error}})
    $transfers=@($rows|Where-Object {$null -ne $_.encoded_bytes})
    $bytes=if($transfers.Count){[double](($transfers|Measure-Object -Property encoded_bytes -Sum).Sum)}else{$null}
    $http=@($rows|Group-Object http_protocol|ForEach-Object {@{protocol=$_.Name;count=$_.Count}})
    $families=@($rows|Group-Object address_family|ForEach-Object {@{family=$_.Name;count=$_.Count;pending=@($_.Group|Where-Object {!$_.finished}).Count;network_errors=@($_.Group|Where-Object {$_.failed}).Count}})
    $classification=Get-PageClassification $metrics $documents $issue
    return [ordered]@{site=(Get-PublicHost $Url);documents=$documents;classification=$classification;address_families=$families;eligible_for_page_comparison=($classification -eq 'loaded_no_challenge_detected');issue=$issue;load_event=[bool]$script:Navigation;wall_ms=$elapsed;metrics=$metrics;counts=$counts;resources=$resources;transfer=@{encoded_bytes=$bytes;measured_requests=$transfers.Count;http_protocols=$http}}
}
function Get-Egress([string]$url){
    try{
        $out=& curl.exe --silent --show-error --fail --noproxy '*' --connect-timeout 6 --max-time 12 $url 2>$null
        if($LASTEXITCODE -ne 0){return $null}
        $ip=[Net.IPAddress]::Parse(($out|Out-String).Trim())
        return $ip.ToString()
    }catch{return $null}
}
function Get-EgressComparison($current,$direct,$vpn){
    if(!$current){return 'unavailable'}
    if(!$direct -or !$vpn){return 'missing_reference'}
    if($direct -eq $vpn){return 'references_not_distinct'}
    if($current -eq $direct){return 'direct_reference'}
    if($current -eq $vpn){return 'vpn_reference'}
    return 'different_exit'
}
