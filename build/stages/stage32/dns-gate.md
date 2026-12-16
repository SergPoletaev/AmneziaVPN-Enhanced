# Stage32 DNS separation gate

Previous real core routing gate 49008776743 passed all 15 HTTP cases, 44 policy checks and browser comparator. This next gate adds 15 DNS cases using the exact same core and real TCP loopback DNS listeners with different synthetic answers. No requests to real external DNS or sites.

The pinned app/dns/dns.go builds matched clients in rule order, including overlaps, and can try a second matching server after failure. disableFallbackIfMatch by itself is not sufficient. infra/conf/dns.go supports finalQuery; the fixture uses ordered VPN overrides, direct matches, skipFallback for matched entries, finalQuery for each and a VPN default. Tests explicitly check server receipt counters and failures for overlapping VPN-only *.ru, unknown VPN and direct names. If the gate fails, do not loosen assertions. This tests DNS selection inside Xray, not interception of Windows/Chrome DNS, resolver physical egress, encrypted DNS, IPv6 or address association. Production integration needs DNS provenance, trusted upstream selection and actual tunnel validation. Do not enable domain bypass merely because these tests pass.

Next: test direct dialing failure propagation and physical-interface binding in a separate isolated Windows gate; do not alter RC12. 
