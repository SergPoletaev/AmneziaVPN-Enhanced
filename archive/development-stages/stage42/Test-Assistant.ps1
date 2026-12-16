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
    $cases=0
    foreach($state in @('clean','occupied','enhanced','unknown')){
        foreach($rollback in @($true,$false)){
            foreach($candidate in @($true,$false)){
                foreach($recovery in @($true,$false)){
                    foreach($official in @($true,$false)){
                        $c=[pscustomobject]@{rollback_ok=$rollback;candidate_ok=$candidate;recovery_ok=$recovery;original_ok=$official;state=[pscustomobject]@{kind=$state}}
                        $ok=(Get-Readiness $c)-eq 'files_verified_vm_only'
                        $expected=$rollback -and $candidate -and $recovery -and $state -ne 'unknown'
                        if($ok -ne $expected){throw 'Readiness decision mismatch'}
                        $cases++
                    }
                }
            }
        }
    }
    if($cases -ne 64){throw 'Decision case count mismatch'}
    $c=Get-Checks
    $r=New-Report $c
    if($r.working_pc_approved -ne $false -or $r.premium_verified -ne $false){throw 'Incorrect approval'}
    & (Join-Path $PSScriptRoot 'Assistant.ps1') -SelfTest
    Write-Host 'RC14 readiness: hash, 64 decision combinations, read-only report and GUI PASS'
} finally {Remove-Item -LiteralPath $fixture -Recurse -Force}
