$ErrorActionPreference='Stop'
. (Join-Path $PSScriptRoot 'Common.ps1')
$fixture=Join-Path $env:RUNNER_TEMP ('rc14-readiness-'+[Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $fixture|Out-Null
try {
    $file=Join-Path $fixture 'marker.txt'
    [IO.File]::WriteAllText($file,'synthetic')
    $hash=(Get-FileHash -LiteralPath $file -Algorithm SHA256).Hash
    if(!(Test-PinnedFile $file $hash)){throw 'Valid hash rejected'}
    if(Test-PinnedFile $file ('0'*64)){throw 'Bad hash accepted'}
    if(Test-PinnedFile (Join-Path $fixture 'missing') $hash){throw 'Missing file accepted'}
    foreach($state in @('clean','occupied','enhanced','unknown')){
        foreach($original in @($true,$false)){
            foreach($candidate in @($true,$false)){
                foreach($signature in @('Valid','UnknownError','not_verified')){
                    $c=[pscustomobject]@{original_ok=$original;candidate_ok=$candidate;original_signature=$signature;state=[pscustomobject]@{kind=$state}}
                    $ok=(Get-Readiness $c)-eq 'files_verified_vm_only'
                    $expected=$original -and $candidate -and $signature -eq 'Valid' -and $state -ne 'unknown'
                    if($ok -ne $expected){throw 'Readiness decision mismatch'}
                }
            }
        }
    }
    $c=Get-Checks
    $r=New-Report $c
    if($r.working_pc_approved -ne $false -or $r.premium_verified -ne $false){throw 'Incorrect approval'}
    & (Join-Path $PSScriptRoot 'Assistant.ps1') -SelfTest
    Write-Host 'RC14 readiness: hash, 48 decision combinations, read-only report and GUI PASS'
} finally {Remove-Item -LiteralPath $fixture -Recurse -Force}
