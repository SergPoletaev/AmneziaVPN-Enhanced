$ErrorActionPreference='Stop'
. (Join-Path $PSScriptRoot 'Common.ps1')
$fixture=Join-Path $env:RUNNER_TEMP ('rc11-helper-'+[Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $fixture|Out-Null
try{
    $file=Join-Path $fixture 'data.txt'
    [IO.File]::WriteAllText($file,'synthetic')
    $hash=(Get-FileHash -LiteralPath $file -Algorithm SHA256).Hash
    if(!(Test-PinnedFile $file $hash)){throw 'Good hash rejected'}
    if(Test-PinnedFile $file ('0'*64)){throw 'Bad hash accepted'}
    if(Test-PinnedFile (Join-Path $fixture 'missing') $hash){throw 'Missing file accepted'}
    foreach($state in @('clean','occupied','enhanced','unknown')){
        foreach($original in @($true,$false)){
            foreach($candidate in @($true,$false)){
                $c=[pscustomobject]@{original_ok=$original;candidate_ok=$candidate;state=[pscustomobject]@{kind=$state}}
                foreach($target in @('original','candidate')){
                    $ready=(Get-Decision $c $target) -eq 'ready'
                    $expected=$state -eq 'clean' -and $original -and ($target -eq 'original' -or $candidate)
                    if($ready -ne $expected){throw 'Incorrect action decision'}
                }
            }
        }
    }
    $script:ReportPath=Join-Path $fixture 'report.jsonl'
    $check=Get-Checks
    if($check.state.kind -eq 'unknown'){throw 'Live read-only inspection failed'}
    Write-Event 'check' $check
    $report=ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($script:ReportPath))
    if($report.event -ne 'check' -or $report.working_pc_approved -ne $false){throw 'Report check failed'}
    & (Join-Path $PSScriptRoot 'Assistant.ps1') -SelfTest
    Write-Host 'Hash verification, 32 action decisions, local inspection, report and WinForms construction passed.'
}finally{Remove-Item -LiteralPath $fixture -Recurse -Force}
