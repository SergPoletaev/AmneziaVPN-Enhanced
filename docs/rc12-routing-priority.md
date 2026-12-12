# RC12+ routing priority (2026-12-12)

Primary gate: Russian site functionality with VPN on, while foreign VPN-only traffic remains tunneled. Pause cosmetic work. RC10/RC11 benchmark reports demonstrate unresolved split and reconnect degradation, not exact CDN causality. Stage28 bundled snapshot and gateway changes and regressed the independent direct egress probe; keep it out of RC12. Do not reapply it wholesale.

## Next network development block

1. Use the exact RC12 candidate and identical VLESS server, normal Chrome, same page actions and cache conditions. Compare VPN-off, full, direct-exceptions and reconnect. Test Yandex Maps/Images, VK Video, Ozon, Avito; confirm VPN-only destinations and LAN separately. No host installation before existing candidate gates and rollback. Do not automate captcha or weaken TLS.
2. Compare actual observed host dependencies offline using `stage31/browser/analyze.mjs`. Run `node analyze.mjs observations.jsonl > comparison.json` and `node test-analyze.mjs` in that folder. It exposes observed host differences, HTTP errors, incomplete samples and missing phases; no DNS or route inference, no automatic exceptions. Review reports before sharing.
3. Correlate selected destinations with local DNS answers, actual Windows best route/interface and WFP policy at the same time. Separate rule coverage, DNS/CDN selection and route/firewall mismatch. Do not add arbitrary shared CDNs or widen direct fallback to make tests green.
4. For VLESS, evaluate a domain-aware Xray routing path as a separate isolated prototype: explicit direct outbound for approved domain rules, default VPN for unknown and VPN-only destinations, verified outbound binding/loop prevention, DNS policy, shared-IP separation, and WFP compatibility. Existing tun2socks receives IP packets; domain sniffing cannot identify all flows (ECH, QUIC, DoH). No generic direct fallback. Do not change native AWG/WG simultaneously. Compare against RC10 legacy path before integration. If reliable domain identification is unavailable, report the limitation and keep traffic in VPN rather than silently bypassing it.
5. Require regression cases for direct and VPN-only destinations, reconnect, IPv6, DNS/DoH, QUIC, overlapping rules, shared IP and failure cleanup, then one consolidated build. Production success is manual functional completion vs working VPN-off baseline plus verified egress, not HTTP 200, load event or route count alone.

No additional full build requested by this document or offline analysis module. The RC12 repair run is separate. No claim of a networking fix yet.
