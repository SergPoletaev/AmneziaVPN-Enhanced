# RC14 recovery gate closed


## RC14 independent offline recovery — PASS (2026-12-13)

Run 49150699630, job 151196671457: 160 policy decision cases passed; active Wintun OPER=1 MEDIA=1, process present, recovery refused; after forced service exit dormant Wintun OPER=2 MEDIA=0 HARDWARE=0, routes=0 addresses=0 unsafe=0. Actual RC14 persistent denial remained before independent recovery. Downloaded evidence artifact 16692230040 and checked service-crash-report.json: portable_recovery_requested, portable_live_owner_refused, portable_abandoned_recovered, portable_idempotent, crash_fail_closed_verified, mappings_recovered, orderly_stop_restored all true; error=null. service-probe-restoration.json network_restored=true, service_running=true; smoke passed and clean_lifecycle_passed=true, exact installer SHA256 bd5779112bb182c1ec41cdb29c1506fb2f725a352f9f88386838777bf4bdebdf. Recovery artifact 16691163212, EXE SHA256 8a3def57c53520e2eac76f5cbe219795753f669283eb2fc2e4a1010c07030a08. Readiness artifact 16689579696 from successful official rollback run 49147361877. Both artifact ZIP manifests independently verified (all nine original files). No new VPN build or test trigger. Recovery remains limited to exact RC14 durable WFP fence, not general network repair. Real subscription/public egress and LAN not tested. RC14 remains VM ONLY; do not remove working VPN or activate laboratory VLESS on physical PC. Next milestone is one practical acceptance session in compatible isolated Windows, not repeat of passed CI.

[Recovery artifact](https://github.com/SergPoletaev/AmneziaVPN-Enhanced/actions/runs/49150699630/artifacts/16691163212)
[Read-only readiness helper](https://github.com/SergPoletaev/AmneziaVPN-Enhanced/actions/runs/49147361877/artifacts/16689579696)
