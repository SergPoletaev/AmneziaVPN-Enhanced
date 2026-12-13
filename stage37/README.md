# RC14 app-scoped persistent WFP fence


## Scoped WFP lifetime proof — PASS (2026-12-13)

Run 49140488288 (evidence 16687367554) completed successfully, including cleanup. Logs of job 151164021663 report baseline, persistent_block, active_permit, forced_owner_exit, block_after_crash, replacement_permit, block_after_orderly_exit, cleaned, baseline_restored and passed=true; error=null. The test was limited to one IPv4 loopback TCP port. No VPN fail-closed claim.

Stage37 extends the design to app identity scoped persistent IPv4/IPv6 blocks and atomic dynamic permissions. The only target is the dedicated vopren_fence_marker.exe; unrelated Python control traffic must remain unaffected. Test real TCP and UDP in each family, new socket denial and existing flow reauthorization after forced permission-owner death, no payload reaching an independent echo server, stale/active permit cleanup refusal, replacement permission, orderly revocation and exact transactional cleanup. This is a reusable application-scoped lab policy, not a whole-device VPN guard; no system-wide firewall mutation, no VPN build, no external endpoints. Windows compilation and runtime are pending. A failure on established flows is a substantive result requiring a different WFP enforcement strategy, not an excuse to weaken the assertion. Production service integration, authenticated recovery, service/uninstall and BFE/reboot behavior remain open. Premium/live websites/LAN remain unverified.
