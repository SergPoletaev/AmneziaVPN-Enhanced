# Domain routing: integration decision and acceptance gates

Status: optional PR 3383 integration and TLD parser tests passed Windows CI [48667560142](https://github.com/SergPoletaev/AmneziaVPN-Enhanced/actions/runs/48667560142). Runtime acceptance remains open. Only a clean-VM test installer may be built; no stable release or production installation.

## Pinned alternatives

- [PR 3382](https://github.com/amnezia-vpn/amnezia-client/pull/3382), head d5eb73026d7baf2d845fc6936a4a6a4d5b7fe627: DNS observer and dynamic IP routes.
- [PR 3383](https://github.com/amnezia-vpn/amnezia-client/pull/3383), head 8b7ac179191fbc282664557bcf0b4fc89ea53b51: opt-in Windows Xray domain engine with native WG/AWG transport.

Do not combine these alternatives blindly. They overlap the daemon, firewall, settings, routing and UI layers. PR 3383 is stacked on PR 3380; do not reapply its prerequisite commits.

## Source findings

1. PR 3382: client/daemon/wildcardsite.cpp canonicalize() uses IDNA and label checks, without requiring a dot in the suffix. matchesLabels() and matches() permit the apex as well as subdomains. Full TLD patterns still need Qt and end-to-end verification. PR description specifies 512 learned routes per pattern and 2048 overall, a limitation for broad country zones. Shared-IP separation is inherently unavailable through OS IP routes. Browser DoH can bypass DNS observation.
2. PR 3383: client/core/utils/domainRouting.cpp validDomain() rejects any name without a dot; parseRule() strips '*.' before calling it. Thus *.ru, *.su and *.рф (IDNA xn--p1ai) are rejected by this validation path. domainCondition() generates an anchored expression for subdomains and excludes the apex. The proposed fix must accept a valid single DNS label only in wildcard context, not loosen exact-domain validation.
3. PR 3383 author reports isolated core tests and successful compilation on 5.1.0.6, but not real combined remote WG/AWG + TUN + WFP acceptance. IPv4 TCP/UDP only, intercepted IPv6 blocked, remote ICMP unsupported; DoH plus ECH can hide a hostname. It cannot be represented as a transparent full-protocol replacement yet.

## Proposed direction

Native routing remains default. Evaluate PR 3383 as an explicit optional Windows mode, because the user's requirement includes domain identity even when services share IPs. PR 3382 is an alternative, not a simultaneous second route engine. Decision remains contingent on integration and runtime tests.

## Required tests before release

- Accept *.ru, *.su, *.рф and *.xn--p1ai; normalize case/IDNA.
- Match nested subdomains on label boundaries; reject lookalike suffixes, malformed names, CIDR-like patterns and single-label exact names. Specify apex semantics explicitly.
- Cover direct vs VPN rules with overlapping wildcard/exact/network/application entries and shared IPs. Never silently route a VPN-only connection directly because domain identification fails.
- Preserve local network access and native tunnel endpoint, DNS paths, and kill-switch behavior. Test IPv6, DoH, QUIC, reconnect, network transitions, crash cleanup and conflict with existing proxy.
- Test real Yandex Maps, Images, VK Video, Ozon and Avito against VPN-off baseline; preserve VPN routing for ChatGPT/OpenRouter/YouTube and LAN access for scrcpy.
- Keep Premium authorization and configuration handling unchanged; no production secrets in CI or repo. Confirm legitimate subscription compatibility on an actual client before claiming it.
- Avoid intermediate release builds; group source changes before explicit CI request.
