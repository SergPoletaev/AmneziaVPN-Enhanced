param([Parameter(Mandatory)][string]$BuildDirectory)
$ErrorActionPreference='Stop'
$exe=Get-Item -LiteralPath (Join-Path $BuildDirectory 'client/Release/test_gateway_service_import.exe') -ErrorAction Stop
# Do not request live tests or consume subscription slots in public CI.
$functions=@(
    'enhancedUnconfiguredLegacyEndpoints','enhancedModernSubscriptionClassification','enhancedProductionPublicProfile',
    'importsCompressedGatewayConfig','substitutesWireguardPrivateKey','keepsAwg3RangeValuesAsStrings',
    'storesServiceMetadataFromResponse','rejectsEmptyConfigField','rejectsConfigWithoutContainers',
    'rejectsUnsupportedFormatVersion','rejectsNonGatewayConfigSource','updatesStoredServerInPlace',
    'preservesCredentialsOnUpdate','keepsNameOverriddenByUserOnUpdate','clearsSubscriptionExpiredFlagOnUpdate',
    'rejectsUpdateOfUnknownServer','rejectsUnsupportedFormatVersionOnUpdate','rejectsNonGatewaySourceOnUpdate'
)
$report=Join-Path $env:RUNNER_TEMP 'enhanced-subscription-offline.txt'
$xml=Join-Path $env:RUNNER_TEMP 'enhanced-subscription-offline.xml'
$arguments=$functions+@('-o',"$report,txt",'-o',"$xml,xml")
$p=Start-Process -FilePath $exe.FullName -WorkingDirectory $exe.DirectoryName -ArgumentList $arguments -PassThru
try {
    if(!$p.WaitForExit(180000)){ $p.Kill(); [void]$p.WaitForExit(10000); throw 'Offline gateway suite timed out' }
    $p.Refresh()
    if(Test-Path -LiteralPath $report){Get-Content -LiteralPath $report|Out-Host}
    if($p.ExitCode -ne 0 -or !(Test-Path -LiteralPath $xml)){throw "Offline gateway suite failed: $($p.ExitCode)"}
    [xml]$results=Get-Content -LiteralPath $xml -Raw
    foreach($name in $functions){
        $result=@($results.TestCase.TestFunction|Where-Object name -eq $name)
        if($result.Count -ne 1 -or @($result[0].Incident|Where-Object type -eq 'pass').Count -ne 1 -or @($result[0].Incident|Where-Object type -ne 'pass').Count -ne 0){throw "Missing explicit PASS: $name"}
    }
    Write-Host "Offline subscription import/update: $($functions.Count) explicit PASS results. Live Gateway and Premium are NOT verified."
}finally{$p.Dispose()}
