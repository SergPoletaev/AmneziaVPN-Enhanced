# RC13 official migration rehearsal


## RC13 combined AWG/Xray runtime — PASS (2026-12-13)

Exact candidate artifact 16676211596, installer SHA256 db2e46676b8e5f675012866bc9cdb96c270a93893cd2ecfb1f10ac7b71ae5e18. Native service gate 49130162157 (evidence 16682762695) and combined AWG overlay gate 49134195258 (evidence 16684532756) completed successfully, including post-job cleanup. Logs of job 151144063534 explicitly show both split modes, direct and encrypted AWG HTTP markers from expected sources, UDP/TCP synthetic DNS, owner cleared after each cycle, network/process restoration and passed=true, error=null. Previous 1k/10k/50k route and raw Wintun results on same artifact remain valid. The direct marker is local, and this is the exact compiler plus service IPC, not full GUI orchestration or external public egress. No claim of leak-proof crash recovery, LAN, real Premium or host approval.

Next gate: official signed AmneziaVPN 5.1.1.10 -> exact RC13 -> official 5.1.1.10 on a disposable hosted Windows runner. Reuse previously passed Stage17 migration rehearsal (48855770828), pinned official asset SHA256 and signature; retarget only candidate identity, and add restoration hash check for official service binary as well as client. Synthetic registry marker only, no account or private credentials, no compilation or network fixture repetition. Do not treat this as proof of subscription restoration, a recommendation to replace the operator's current VPN, or a test of newer official versions. Current migration result pending.


## RC13 official rollback verified — 2026-12-13

Run 49136234272, evidence 16685791264, completed SUCCESS. Job 151150524114 reports signed official installer and both installer hashes verified; synthetic registry marker survived all three phases; original client and service binaries restored by hash; service running; passed=true; rollback_error=null. Same RC13 installer SHA256 db2e46676b8e5f675012866bc9cdb96c270a93893cd2ecfb1f10ac7b71ae5e18. No real subscription restore or host approval.

Next: extend the already successful AWG/Xray simultaneous fixture with the service's real 30-second exclusive owner lease. Both modes must carry packets, second owner deliberately stops heartbeat (hung client simulation, not service crash), token must expire and overlay adapter disappear without explicit stop, replacement owner must reject old token heartbeat and ignore stale stop, actual direct/encrypted markers must pass again, underlying AWG transport and final route/DNS/process restoration must pass. No VPN compilation, no default route mutation, no real provider traffic. The test is not a fail-closed crash test: whole-service crash, dynamic WFP loss, full GUI, LAN, real Premium and external egress remain open.
