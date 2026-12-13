param([Parameter(Mandatory)][string]$ServiceExe,
      [Parameter(Mandatory)][string]$Probe,
      [Parameter(Mandatory)][string]$Evidence)
$ErrorActionPreference='Stop'
if ($env:GITHUB_ACTIONS -ne 'true' -or $env:RUNNER_ENVIRONMENT -ne 'github-hosted' -or
    $env:RUNNER_OS -ne 'Windows' -or $env:GITHUB_REPOSITORY -ne 'SergPoletaev/AmneziaVPN-Enhanced') {throw 'Disposable runner only'}
$ServiceExe=(Resolve-Path -LiteralPath $ServiceExe).Path
$Probe=(Resolve-Path -LiteralPath $Probe).Path
$Evidence=(Resolve-Path -LiteralPath $Evidence).Path
$python=(Get-Command python.exe -ErrorAction Stop).Source
$dnsWorker=(Resolve-Path -LiteralPath (Join-Path $PSScriptRoot 'dns_probe.py')).Path
# Before mutating network state, validate the exact Python worker and loopback IO.
& $python -I -u $dnsWorker --self-test
if ($LASTEXITCODE -ne 0) {throw 'DNS worker preflight failed'}
$installed=Join-Path $env:ProgramFiles 'AmneziaVPN\AmneziaVPN-service.exe'
if ($ServiceExe -ne $installed) {throw 'Unexpected service path'}
$service='AmneziaVPN-service'
$record=Get-CimInstance Win32_Service -Filter "Name='AmneziaVPN-service'"
if (!$record -or $record.PathName.Trim('"') -ne $ServiceExe -or $record.State -ne 'Running') {throw 'Unexpected installed service state'}
if (Get-NetAdapter -Name VoPreNDomains -IncludeHidden -ErrorAction SilentlyContinue) {throw 'Existing native adapter'}
$store=Join-Path $Evidence 'service-store'
New-Item -ItemType Directory -Path $store | Out-Null
$acl=[Security.AccessControl.DirectorySecurity]::new()
$acl.SetSecurityDescriptorSddlForm('O:BAG:BAD:P(A;OICI;FA;;;SY)(A;OICI;FA;;;BA)')
Set-Acl -LiteralPath $store -AclObject $acl
function Snapshot {
    $routes=@(Get-NetRoute -AddressFamily IPv4 -PolicyStore ActiveStore | Where-Object DestinationPrefix -in @('0.0.0.0/0','0.0.0.0/1','128.0.0.0/1','198.18.0.0/15','169.254.254.2/32','198.19.254.253/32') | ForEach-Object { "$($_.DestinationPrefix)|$($_.InterfaceIndex)|$($_.NextHop)|$($_.RouteMetric)" } | Sort-Object)
    $dns=@(Get-DnsClientServerAddress -AddressFamily IPv4 | Where-Object {$_.ServerAddresses.Count -gt 0} | ForEach-Object {"$($_.InterfaceIndex)|$($_.ServerAddresses -join ',')"} | Sort-Object)
    return (@($routes)+@($dns)) -join ';'
}
$before=Snapshot
$process=$null
$probeProcess=$null
$watchdog=$null
$fixtureError=$null
$oldEnable=$env:VOPREN_RC13_LAB_ENABLE
$oldStore=$env:VOPREN_RC13_LAB_STORE
$oldPath=$env:PATH
try {
    Stop-Service -Name $service
    (Get-Service $service).WaitForStatus('Stopped',[TimeSpan]::FromSeconds(30))
    if (Get-Process -Name 'AmneziaVPN-service' -ErrorAction SilentlyContinue) {throw 'Previous service remains'}
    # Use exact installed executable's console mode, not a mock service.
    # Env applies only to the new process; no registry/global setting changes.
    $env:VOPREN_RC13_LAB_ENABLE='1'
    $env:VOPREN_RC13_LAB_STORE=$store
    $env:PATH="$(Split-Path -Parent $ServiceExe);$oldPath"
    $process=Start-Process -FilePath $ServiceExe -ArgumentList 'rc13-lab' -WorkingDirectory (Split-Path -Parent $ServiceExe) -PassThru -RedirectStandardOutput (Join-Path $Evidence 'service-console.stdout.txt') -RedirectStandardError (Join-Path $Evidence 'service-console.stderr.txt')
    $env:VOPREN_RC13_LAB_ENABLE=$oldEnable
    $env:VOPREN_RC13_LAB_STORE=$oldStore
    # Independent local watchdog; removes the dynamic session by terminating
    # only the exact console fixture if the probe/runner loses connectivity.
    $watchdogCode='Start-Sleep -Seconds 210; $p=Get-Process -Id '+$process.Id+' -ErrorAction SilentlyContinue; if ($p -and $p.Path -eq '''+$ServiceExe.Replace("'","''")+''') {Stop-Process -Id $p.Id -Force}'
    $encoded=[Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($watchdogCode))
    $watchdog=Start-Process -FilePath "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe" -ArgumentList "-NoProfile -NonInteractive -EncodedCommand $encoded" -PassThru
    Start-Sleep -Seconds 2
    if ($process.HasExited) {throw "Installed console service exited before IPC probe: $($process.ExitCode)"}
    Write-Host "Installed console service PID=$($process.Id)"
    $workerArgs=@(('"' + $python + '"'), ('"' + $dnsWorker + '"'))
    $probeProcess=Start-Process -FilePath $Probe -ArgumentList $workerArgs -PassThru -RedirectStandardOutput (Join-Path $Evidence 'service-probe.stdout.txt') -RedirectStandardError (Join-Path $Evidence 'service-probe.stderr.txt')
    # Two cycles contain multiple independently bounded RPC and DNS calls.
    # Keep the outer watchdog beyond their combined legitimate latency.
    if (!$probeProcess.WaitForExit(180000)) {
        $probeProcess.Kill($true)
        [void]$probeProcess.WaitForExit(5000)
        throw 'Native service probe exceeded total deadline; see last recorded RPC/DNS phase'
    }
    $probeProcess.Refresh()
    if ($probeProcess.ExitCode -ne 0) {throw "Native service probe exit $($probeProcess.ExitCode)"}
    if (Test-Path -LiteralPath (Join-Path $store 'mapping.lock')) {throw 'Persistent store still locked'}
    if (!(Test-Path -LiteralPath (Join-Path $store 'mapping.jsonl'))) {throw 'No mapping journal'}
    if ((Snapshot) -ne $before -or (Get-NetAdapter -Name VoPreNDomains -IncludeHidden -ErrorAction SilentlyContinue)) {throw 'Routes or DNS not restored after normal stop'}
    Write-Host 'Service-owned session restored routes and DNS before service process termination'
} catch {
    $fixtureError=$_.Exception.Message
    Write-Warning $fixtureError
} finally {
    $env:VOPREN_RC13_LAB_ENABLE=$oldEnable
    $env:VOPREN_RC13_LAB_STORE=$oldStore
    $env:PATH=$oldPath
    if ($probeProcess -and !$probeProcess.HasExited) { $probeProcess.Kill($true); [void]$probeProcess.WaitForExit(5000) }
    if ($process -and !$process.HasExited) {
        Stop-Process -Id $process.Id -Force
        if (!$process.WaitForExit(10000)) {throw 'Disposable console fixture did not exit; watchdog retained'}
    }
    if ($watchdog -and !$watchdog.HasExited) {Stop-Process -Id $watchdog.Id -Force}
    foreach ($file in @('service-probe.stdout.txt','service-probe.stderr.txt')) {
        $log=Join-Path $Evidence $file
        if (Test-Path -LiteralPath $log) {Get-Content -LiteralPath $log | Out-Host}
    }
    Start-Service -Name $service
    (Get-Service $service).WaitForStatus('Running',[TimeSpan]::FromSeconds(30))
}
$restored=((Snapshot) -eq $before -and !(Get-NetAdapter -Name VoPreNDomains -IncludeHidden -ErrorAction SilentlyContinue))
[ordered]@{network_restored=$restored; fixture_error=$fixtureError; service_running=((Get-Service $service).Status -eq 'Running')} |
    ConvertTo-Json | Set-Content -LiteralPath (Join-Path $Evidence 'service-probe-restoration.json') -Encoding utf8
if (!$restored) {throw "Post-fixture network restoration failed; prior error: $fixtureError"}
Write-Host 'Installed service restarted and network baseline preserved'
if ($fixtureError) {throw $fixtureError}
