# Enhanced RC4 — Windows x64 — TEST VM ONLY

**Not an official AmneziaVPN release. Unsigned. Do not install on your working PC or over an existing VPN client.** RC3–RC7 did not include production settings; RC8 includes the upstream public production profile, not subscriber credentials. This is a packaging and runtime-test candidate, not a stable release.

The native routing fixes and optional domain engine passed CI run [48667560142](https://github.com/SergPoletaev/AmneziaVPN-Enhanced/actions/runs/48667560142): LocalSocketController and four domain test suites. The packaging run must independently pass the same gates. No real network routing, service install, uninstall, or Premium test has been performed.

## Test procedure

1. Use a clean disposable Windows x64 VM with a checkpoint and network access. Verify the SHA-256 in SHA256SUMS.txt. Do not disable Windows security controls to force installation.
2. Install only in the clean VM; verify the new guard, then start the client and service. Check that they launch, stop, and uninstall without errors. Restore the VM checkpoint after testing.
3. Use an authorized self-hosted WG/AWG configuration for connectivity. For RC3–RC7 do not enter a Premium token. RC8 may be tested with the operator's legitimate subscription only after CI passes and an isolated rollback-safe test environment is available. Native mode is the baseline; test the optional domain mode separately.
4. Check direct/VPN rules in both split modes, large CIDR lists (1k/10k/50k), rule changes, reconnects, DNS, LAN, IPv6, QUIC, Kill Switch, crash cleanup, and failure behavior. Measure connect time and route changes against the official baseline in a separate VM snapshot.
5. Test *.ru, *.su, *.рф and exact/nested domains; test shared-IP and unknown-host behavior. DoH/ECH, IPv6 and unsupported protocols remain limitations. Report rather than assume success.
6. Verify uninstall and checkpoint rollback. For any production replacement, a separately validated migration, rollback and legitimate Premium-compatible configuration are required.

The IFW guard refuses installation if an existing Amnezia executable, maintenance tool, active client, or matching service is detected, or if the service query is inconclusive. It is not an isolation boundary; the candidate retains the upstream service and application identities. The guard itself has not yet been executed in a Windows VM.

RU cache refresh and managed deletion/synchronization are included in RC4. Existing RC2 imports without ownership metadata remain manual; broader ASM parity is not implemented. Test cache refresh, validation and merge separately; do not assume geographic accuracy. Official Amnezia and ASM remain unchanged. No automatic installation or release publication.

## Source

GPLv3. The repository's exact integration commit is in build-info.json. The upstream base is amnezia-vpn/amnezia-client commit c71e65d9cd04cbfcd58de4f3df22d63808996c63; source-changes.patch contains the full tracked diff against that base. Use the original upstream submodules and the integration repository's manifest, scripts and CI workflow to reproduce the candidate. The package is not signed by Amnezia or by this project.

RC3 packaging passed [48696030921](https://github.com/SergPoletaev/AmneziaVPN-Enhanced/actions/runs/48696030921). A separate [installer lifecycle smoke](installer-smoke.md) tests the exact new artifact; RC4 runtime result is not yet verified.

RC4 includes a candidate fix for Windows STOP error 109 and IFW cancellation spelling. The packaging workflow now runs installation and lifecycle smoke on a fresh independent runner. A successful smoke does not establish tunnel or Premium functionality.

RC5 adds explicit selected/applied RU profile status, pending update cancellation, hash-bound deferred updates and routing-edit guards. Local read-only network snapshot helper is provided in stage10/network-snapshot.ps1; actual tunnel, DNS, LAN and Premium tests require an authorized external test environment. See docs/rc5-functional-test.md.

RC6 is still an unsigned VM-only test package, not a stable release. It includes the IFW refusal-log fix, strict extended installation gate, a synthetic real-repository backup roundtrip, and a CI-only route probe (separate EXE in the artifact, not intended for user execution). The probe calls the installed service via Qt Remote Objects and verifies actual Windows route creation/deletion of 1,000 and 10,000 benchmark-range routes on a disposable hosted runner. No traffic is sent to those addresses. No real VPN handshake, Premium, DNS/IPv6/Kill Switch or migration is proven by that test. The 50k workload remains an isolated model test.

RC6 initial attempt [48791925789](https://github.com/SergPoletaev/AmneziaVPN-Enhanced/actions/runs/48791925789) passed Linux audit but stopped before Qt setup on Windows at Stage 12 git diff --cached --check (exit 2). The new probe was copied byte-for-byte from the outer checkout while the candidate uses core.autocrlf=false. Normalize imported probe CRLF to LF and print full Git diagnostics on failures; retain the strict whitespace check. The original exact offending line was not logged. No functionality or test gate is removed, and no compiler ran in the failed attempt.

RC6 retry [48794059887](https://github.com/SergPoletaev/AmneziaVPN-Enhanced/actions/runs/48794059887) passed source integration, Windows compilation and all eight existing CTest suites. The new backup test was never launched: workflow incorrectly searched deploy/build/client/tests, while the MSVC build log confirms both new EXEs are in deploy/build/client/Release. Correct both locations and run the roundtrip with a bounded process and explicit QtTest text/XML result. Package/upload precedes the new test so a later failure retains the unapproved candidate rather than discarding the completed build; smoke still requires compile job success. No actual backup test pass or live route result was observed in that attempt.

RC6 build [48800996082](https://github.com/SergPoletaev/AmneziaVPN-Enhanced/actions/runs/48800996082) succeeded, including all eight CTest suites and the new explicit repository backup roundtrip. Installer artifact 16534897005, installer SHA256 8da86723b91295d2ba35186f6502ff3090103cdc22c57978c8798da01fa9326e. Runtime confirmed both service sentinels, strict unchanged directory including existing InstallationLog.txt, clean install and service/IPC start/stop/restart. Live route harness returned no RPC result with stale-looking exit 0 and failed deleting the still-locked probe in Program Files; client launch and uninstall were not reached. Root cause of missing RPC result is not yet proven. Retry reuses exact compiled package, invokes probe outside installed directory with explicit working directory/PATH, redirects both streams, waits on actual process, records each exit and RPC result and still checks real route counts. The live-route gate remains strict; no recompilation or claims of tunnel/Premium success.

RC6 runtime retry [48806383473](https://github.com/SergPoletaev/AmneziaVPN-Enhanced/actions/runs/48806383473) PASSED on exact artifact 16534897005. All strict installer/IPC/synthetic setting gates passed. Live Windows routing RPC: 1,000 add 171 ms/delete 228 ms, 10,000 add 1747 ms/delete 1672 ms. Actual route counts matched and no test routes remained. Evidence artifact 16534109386. No authorized tunnel, full Premium API or real migration tested. Stage13 local test assistant does not change the RC6 binary, and records only redacted observations, not automatic release approval.

RC7 adds only the subscription classification correction and explicit offline gateway suite (see premium-integration-audit.md). Same installer protections and extended runtime gate as RC6. Public CI provides no production profile, and the successful synthetic tests, if completed, do not establish Premium connectivity.

RC7 build, 17 offline subscription cases, backup roundtrip and full runtime gate PASS: 48818074254. Artifact 16544740332, installer SHA256 eb630c35b96528f8e02886d8b256db94be9164f06e6b0952ed9605c9d20cb705. Runtime evidence 16544378459. No real tunnel/Premium verified. No additional build triggered for this record.

RC8: public RSA SPKI fingerprint and storage counts are checked before configuring and in the compiled offline Qt test; no subscription credentials or live API traffic in CI. The separate Stage15 diagnostic passed account_info with the original VPN on. Full-client authentication, failover, AWG handshake, migration and rollback on a real PC remain unverified. The existing installer preflight remains mandatory; the candidate is not an upgrade for an installed client.
