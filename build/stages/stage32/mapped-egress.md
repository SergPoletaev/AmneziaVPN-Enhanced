# Stage32 mapped-domain egress prototype
The Windows gate 49011548680 passed all eight scenarios. Explicit interface failures now propagate in the disposable patched core; no production client change.

The next experiment joins prior DNS and routing checks into a single actual-core path. The fixture uses FakeDNS on an isolated 198.18.0.0/24 pool, metadata-only reverse mapping (no HTTP/TLS-based direct override), ordered real DNS resolvers with finalQuery, and ForceIPv4 for the local fixture outbounds. Two HTTP listeners share a port on separate loopback IPv4 addresses; correct DNS answer and correct endpoint must both be observed. Unknown real IPs use a VPN-labelled fixture and unallocated fake IPs are blocked. This is a Linux local fixture, not proof of physical egress. No production profile or external DNS is touched. Synthetic pool reuse, stale browser DNS, DoH/QUIC, WFP, physical binding and reconnect still require explicit gates; the candidate is not ready for installation.

The code in runtime/mapped_egress_test.go is a runnable experimental configuration, not a generated deployable VPN profile. Do not enable fake DNS on host or change the user's resolver from this test.
