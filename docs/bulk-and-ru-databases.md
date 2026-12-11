# Stage 4 — large lists and RU database integration

RC1 compiled and packaged in [run 48681325644](https://github.com/SergPoletaev/AmneziaVPN-Enhanced/actions/runs/48681325644). The unsigned artifact is for a clean disposable VM only and expires 2026-12-18. It does not contain production Premium configuration.

## Bulk import

The original controller scans the entire vector for every imported row. The indexed merge preserves existing order, appends new keys in incoming QMap order, and deduplicates addresses on existing rows. Expected row lookup cost changes from quadratic to approximately linear (not a claim about total import or connection time). Replace performs one settings-map write and one notification rather than clearing the live map before importing. No route mode or connection setting is changed. Qt regression tests cover merge, replacement, repeat imports and 1k/10k/50k rows. The cheap bulk-audit mode integrates pinned sources and compiles the isolated helper tests without Conan, Windows compilation or artifacts. Repository and controller wiring require subsequent full Windows CI.

## Russian datasets

Source reviewed: [lib4u/amnezia-tunneling-ru](https://github.com/lib4u/amnezia-tunneling-ru), generated from v2fly/domain-list-community and v2fly/geoip. Published endpoints:
- https://github.com/lib4u/amnezia-tunneling-ru/releases/download/latest/amnezia.json
- https://github.com/lib4u/amnezia-tunneling-ru/releases/download/latest/amnezia-ip.json
- https://github.com/lib4u/amnezia-tunneling-ru/releases/download/latest/amnezia-ip-lite.json

The public JSON schema uses hostname and ip. The full IP list uses IPv4 CIDRs in hostname. Do not assume the domain list has only domains or trust third-party resolved IP addresses blindly. A future native database manager should validate format, bound size, reject unsafe broad/special ranges, preserve separately owned manual exceptions, preview additions/removals and maintain a last-known-good snapshot. Apply only to the direct/exclusion mode with an explicit disconnected-state check; no auto-switch of tunnel mode or silent routing changes. Downloads may occur while connected, but application must be separate. Native domain mode must distinguish apex and suffix matching. No automatic downloads or database changes are implemented in this stage.

## Remaining release gates

Real Windows install/uninstall and rollback; authorized self-hosted WG/AWG tests; real LAN/Kill Switch/DNS/IPv6 checks; legitimate Premium support with official public configuration from the provider; measurements of actual connection performance. Do not publish as stable or install on an existing client. Do not extract private provider credentials or weaken authorization.
