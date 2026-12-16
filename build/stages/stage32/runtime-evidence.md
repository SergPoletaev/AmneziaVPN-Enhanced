# Stage32 runtime evidence and Windows blockers

RC12 build 49005261677 passed audit, compile and smoke; exact VM-only installer artifact 16631135726. RC12 is not a verified routing fix and still requires migration/rollback rehearsal before host deployment.

## Exact dependencies
Pinned desktop Amnezia source c71e65d9 uses amnezia-xray-bindings 1.5.0 and tun2socks 2.6.0. The bindings go.mod replaces github.com/xtls/xray-core with github.com/amnezia-vpn/amnezia-xray-core v1.260728.0. Runtime test uses this replacement and the bindings' dependency lock inputs, not latest upstream Xray. Go 1.27.1 matches Conan recipe.

## Runtime test scope
Run node stage32/generate-runtime-fixture.mjs then go test -mod=mod -v -count=1 ./... inside stage32/runtime. The generated rules are passed to actual core.LoadConfig/New/Start, an authenticated-free loopback SOCKS fixture (not installed or exposed) and two loopback HTTP endpoints with distinct responses. All requests target one synthetic IP, differing only in HTTP Host. The two freedom outbounds redirect exclusively to local fixtures; this proves router dispatch if tests pass, not remote VLESS, Windows physical interface, DNS, QUIC or a real VPN exit. No production profiles or secrets.

## Source-confirmed blockers
- service/server/xray.cpp already registers a socket callback with IP_UNICAST_IF/IPV6_UNICAST_IF; default interface comes from getGatewayAndIface and both setsockopt return values are ignored. The pinned core's transport/internet/system_dialer.go logs external controller and applyOutboundSocketOptions failures but continues both TCP and UDP. Merely adding sockopt.interface is therefore not fail-closed. Before any deployment, ensure interface identity, address family, binding success, and failure propagation; do not apply broad global firewall exceptions.
- app/dispatcher/default.go routeOnly changes RouteTarget while preserving Target for non-fake DNS traffic. A sniffed Host/SNI is not proof that the original IP belongs to that domain. Direct egress needs trustworthy destination association (e.g. direct-domain resolution/validation with approved local DNS, or a proven controlled fake-DNS mapping), otherwise keep VPN. Avoid rewriting the VPN-only destination or using arbitrary sniffed strings to bypass the tunnel.
- WindowsFirewall::enablePeerTraffic installs IP-range blocks and IP exclusions. Domain-aware outbounds require a narrowly scoped policy compatible with WFP and Kill Switch. No production change made by this gate.

Next runtime gate: physical interface verification and binding failure, DNS provenance/address association and WFP lifecycle. Do not ship Stage32 until these are resolved. No change to current RC12 binary.
