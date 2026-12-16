# VLESS domain policy prototype (Stage32)

This is an offline compiler for the domain-routing rule plan, not a working network engine or an installable profile. No production source, account configuration, WFP, DNS or routing table is changed. Run `node stage32/test-domain-policy.mjs` (Node 18+). Test includes 50,000 rules, exact and suffix boundaries, duplicate removal, Cyrillic TLD, explicit VPN precedence, shared-IP conceptual separation and unknown destinations. ASCII/ACE input except .рф; future integration must use existing Qt IDNA normalization. Suffix includes apex (Xray domain: semantics). No implicit selection of all Russian CDN dependencies.

## Source audit and next integration gate

Pinned upstream c71e65d9: XrayProtocol::start() passes m_xrayConfig through EnsureInboundAuth and sanitizeNativeConfig to xrayStartOwned; startTun2Socks then attaches the IP TUN. setupRouting installs DNS, Windows WFP peer traffic and IPv6 blocking. XrayClientConfig generator supplies one primary outbound, but imported profiles may contain chains/dialerProxy; do not rewrite them indiscriminately. Domain matching can occur in Xray via sniffing routeOnly, without changing the original destination. Unknown host, ECH/DoH and IP-only flows must not become implicit direct exceptions. A route-only hostname can still target a CDN IP chosen by VPN DNS; local DNS choice and address consistency need their own gate.

Windows direct outbound requires a verified physical-interface binding and firewall policy; merely enabling freedom or adding sockopt.interface is insufficient. Current Xray docs and upstream issue #7160 describe interface-binding failure/loop risk; verify exact bundled engine/version, weak-host settings, network transitions, local DNS and WFP before runtime integration. Do not loosen Kill Switch or globally exempt Xray process. Preserve the original VPN outbound, credentials and imported config; fail closed on unsupported profile shapes and invalid policy. Existing RC12 build stays independent.

References: https://xtls.github.io/en/config/routing.html ; https://xtls.github.io/en/config/inbound.html ; https://xtls.github.io/en/config/inbounds/tun.html ; https://github.com/XTLS/Xray-core/issues/7160 .

Next: pinned engine capability test with loopback fixtures and actual two distinct egress paths; validate Windows physical-interface selection and WFP constraints before wiring this compiler into a C++ implementation. No claim that the simulated policy test proves actual egress or that CDN resolution is fixed.
