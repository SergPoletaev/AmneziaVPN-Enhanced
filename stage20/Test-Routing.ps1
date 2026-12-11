$ErrorActionPreference='Stop'
. (Join-Path $PSScriptRoot 'routing-core.ps1')
function Probe([string]$ip,[int]$family=4,[string]$status='ok'){return @{status=$status;address=$ip;family=$family}}
$d=Probe '192.0.2.1';$v=Probe '192.0.2.2';$x=Probe '192.0.2.3'
$cases=@(
    @{c=$d;d=$d;v=$v;e='direct';r='matches_expected'},
    @{c=$v;d=$d;v=$v;e='vpn';r='matches_expected'},
    @{c=$v;d=$d;v=$v;e='direct';r='opposite_exit'},
    @{c=$d;d=$d;v=$v;e='vpn';r='opposite_exit'},
    @{c=$x;d=$d;v=$v;e='vpn';r='different_exit'},
    @{c=$null;d=$d;v=$v;e='vpn';r='unavailable'},
    @{c=$v;d=$null;v=$v;e='vpn';r='no_direct_reference'},
    @{c=$v;d=$d;v=$null;e='vpn';r='no_tunnel_reference'},
    @{c=$d;d=$d;v=$d;e='vpn';r='references_not_distinct'},
    @{c=(Probe '2001:db8::1' 6);d=$d;v=$v;e='vpn';r='no_direct_reference'}
)
foreach($case in $cases){if((Compare-RouteProbe $case.c $case.d $case.v $case.e) -ne $case.r){throw 'Unexpected comparison'}}
foreach($mode in @('all','direct_exceptions','vpn_only')){
    foreach($phase in @('baseline','connected','disconnected','reconnected')){
        foreach($role in @('direct','vpn')){
            $e=if($phase -in @('baseline','disconnected')){'direct'}elseif($mode -eq 'all'){'vpn'}else{$role}
            if((Get-ExpectedExit $mode $phase $role) -ne $e){throw 'Unexpected routing expectation'}
        }
    }
}
& (Join-Path $PSScriptRoot 'Routing-Assistant.ps1') -SelfTest
Write-Host '10 comparison cases, 24 mode/phase/role cases, WinForms construction passed. No traffic probes performed by CI.'
