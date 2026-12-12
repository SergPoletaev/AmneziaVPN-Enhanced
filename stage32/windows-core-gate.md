# Combined Windows core and wire DNS gate

Previous stable lifecycle gate 49013143002 passed seven new cases and all 43 prior real-core cases. Combine the explicit-interface and persistent-mapping experiments in a single disposable Windows core build. A third patch prevents synthetic DNS lookups from returning real IP addresses on pool exhaustion or static-host matches; real lookups remain unchanged. It is gated by the existing experimental store variable and never enabled in RC12.

Actual DNS packets now traverse the core's loopback dokodemo-door TCP/UDP inbound and DNS outbound, rather than just calling LookupIP. Test A records, case normalization, static host isolation, exhausted pool, AAAA/HTTPS query handling, real resolver and whole core restart. Test uses a four-entry synthetic pool and no external services. Windows job also runs existing socket, persistence, DNS and HTTP routing tests; Linux-only dual-loopback mapped egress is intentionally excluded.

Remaining before production integration: physical interface and WFP, trusted DNS transport / OS resolver and tun2socks interception, DoH/IPv6 policy, durable crash recovery and capacity, privacy of journal, actual VLESS path and rollback. No host or installer changes. 

## First Windows run 49013442186
All three patches applied; explicit binding, persistent mapping, prior HTTP/DNS and eight of nine wire-DNS subtests passed. Real lookup failed because the fixture's catch-all FakeDNS match excluded the fallback-only real resolver under disableFallbackIfMatch. This is the same ordering constraint already handled in mapped_egress_test.go. Fix adds explicit catch-all to the real resolver, retains finalQuery and strict synthetic isolation, extends real lookups for known, unknown, exhausted and static names and verifies unchanged synthetic capacity/mapping. No production configuration is enabled.
