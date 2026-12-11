# Compare exit addresses locally; never write raw IPs to report.
function Compare-RouteProbe($Current,$Direct,$Tunnel,[string]$Expected){
    if(!$Current -or $Current.status -ne 'ok'){return 'unavailable'}
    if(!$Direct -or $Direct.status -ne 'ok' -or $Direct.family -ne $Current.family){return 'no_direct_reference'}
    if(!$Tunnel -or $Tunnel.status -ne 'ok' -or $Tunnel.family -ne $Current.family){return 'no_tunnel_reference'}
    if($Direct.address -eq $Tunnel.address){return 'references_not_distinct'}
    $actual=if($Current.address -eq $Direct.address){'direct'}elseif($Current.address -eq $Tunnel.address){'vpn'}else{'different_exit'}
    if($actual -eq 'different_exit'){return $actual}
    if($actual -eq $Expected){return 'matches_expected'}
    return 'opposite_exit'
}
function Get-ExpectedExit([string]$Mode,[string]$Phase,[string]$Role){
    if($Phase -in @('baseline','disconnected')){return 'direct'}
    if($Mode -eq 'all'){return 'vpn'}
    return $Role
}
function Get-ReferenceComparison($Current,$Reference){
    if(!$Current -or $Current.status -ne 'ok'){return 'unavailable'}
    if(!$Reference -or $Reference.status -ne 'ok' -or $Reference.family -ne $Current.family){return 'no_reference'}
    if($Current.address -eq $Reference.address){return 'same'}
    return 'different'
}
