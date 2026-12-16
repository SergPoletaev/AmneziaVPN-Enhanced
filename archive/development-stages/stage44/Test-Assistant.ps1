$ErrorActionPreference='Stop'
. (Join-Path $PSScriptRoot 'Common.ps1')
$fixture=Join-Path $env:RUNNER_TEMP ('rc15-readiness-'+[Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $fixture|Out-Null
try {
    $file=Join-Path $fixture 'marker.txt'
    [IO.File]::WriteAllText($file,'synthetic')
    $hash=(Get-FileHash -LiteralPath $file -Algorithm SHA256).Hash
    if(!(Test-PinnedFile $file $hash)){throw 'Valid hash rejected'}
    if(Test-PinnedFile $file ('0'*64)){throw 'Bad hash accepted'}
    if(Test-PinnedFile (Join-Path $fixture 'missing') $hash){throw 'Missing file accepted'}
    # Different directories and renamed EXEs must still verify by content.
    $left=Join-Path $fixture 'left';$right=Join-Path $fixture 'right'
    New-Item -ItemType Directory $left,$right|Out-Null
    $script:RollbackPath=Join-Path $left 'first.exe';$script:CandidatePath=Join-Path $right 'second.exe'
    [IO.File]::WriteAllText($script:RollbackPath,'rollback');[IO.File]::WriteAllText($script:CandidatePath,'candidate')
    $script:RollbackHash=(Get-FileHash $script:RollbackPath).Hash
    $script:CandidateHash=(Get-FileHash $script:CandidatePath).Hash
    $selected=Get-Checks
    if(!$selected.rollback_ok -or !$selected.candidate_ok){throw 'Independent installer paths failed'}
    $script:RollbackPath=Join-Path $left 'missing.exe'
    if((Get-Checks).rollback_ok){throw 'Missing selected installer accepted'}
    $cases=0
    foreach($state in @('clean','occupied','enhanced','unknown')){
        foreach($rollback in @($true,$false)){
            foreach($candidate in @($true,$false)){
                foreach($official in @($true,$false)){
                        $c=[pscustomobject]@{rollback_ok=$rollback;candidate_ok=$candidate;original_ok=$official;state=[pscustomobject]@{kind=$state}}
                        $ok=(Get-Readiness $c)-eq 'files_verified_manual_pilot'
                        $expected=$rollback -and $candidate -and $state -in @('clean','enhanced')
                        if($ok -ne $expected){throw 'Readiness decision mismatch'}
                        $cases++
                }
            }
        }
    }
    if($cases -ne 32){throw 'Decision case count mismatch'}
    $c=Get-Checks
    $r=New-Report $c
    if($r.working_pc_approved -ne $false -or $r.premium_verified -ne $false){throw 'Incorrect approval'}
    & (Join-Path $PSScriptRoot 'Assistant.ps1') -SelfTest
    Write-Host 'RC15 readiness: independent paths, hash, 32 decision combinations, read-only report and GUI PASS'
} finally {Remove-Item -LiteralPath $fixture -Recurse -Force}
