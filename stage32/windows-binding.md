# Windows explicit interface error propagation experiment

The pinned Xray system dialer logs applyOutboundSocketOptions errors but continues TCP and UDP. This patch changes only a disposable source copy so that when an explicit interface is requested, socket option failure is returned to Go's socket control callback. No change to VoPreN's main client, dependencies, service, WFP or Kill Switch.

The independent Windows test first proves that the unmodified core sends a marker to loopback even with a nonexistent explicitly selected interface; then verifies the patched core returns an error without a live socket, while ordinary TCP/UDP loopback still works. This deliberately tests a binding failure, not successful physical-interface binding. It does not address the external Amnezia void callback (whose return type cannot propagate setsockopt failures), nor verify source routing with a real Ethernet and VPN. Keep these as separate blockers. No full Windows VoPreN rebuild.
