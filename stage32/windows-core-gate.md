# Combined Windows core and wire DNS gate

Previous stable lifecycle gate 49013143002 passed seven new cases and all 43 prior real-core cases. Combine the explicit-interface and persistent-mapping experiments in a single disposable Windows core build. A third patch prevents synthetic DNS lookups from returning real IP addresses on pool exhaustion or static-host matches; real lookups remain unchanged. It is gated by the existing experimental store variable and never enabled in RC12.

Actual DNS packets now traverse the core's loopback dokodemo-door TCP/UDP inbound and DNS outbound, rather than just calling LookupIP. Test A records, case normalization, static host isolation, exhausted pool, AAAA/HTTPS query handling, real resolver and whole core restart. Test uses a four-entry synthetic pool and no external services. Windows job also runs existing socket, persistence, DNS and HTTP routing tests; Linux-only dual-loopback mapped egress is intentionally excluded.

Remaining before production integration: physical interface and WFP, trusted DNS transport / OS resolver and tun2socks interception, DoH/IPv6 policy, durable crash recovery and capacity, privacy of journal, actual VLESS path and rollback. No host or installer changes. 
