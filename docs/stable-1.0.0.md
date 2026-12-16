# VoPreN 1.0.0 Stable — release notes

## Release scope
This release freezes the current Windows x64 feature set. No experimental native VLESS domain-routing service path or persistent WFP fence is enabled. The normal upstream VLESS/Xray and AWG/WireGuard protocol paths remain available.

## Routing behavior
- Dynamic domain, wildcard-subdomain, IP and CIDR rules are supported on Windows for AmneziaWG/WireGuard.
- Both routing modes are available: selected sites through VPN, or everything through VPN except selected sites.
- Dynamic domain routing for VLESS/Xray is intentionally disabled. The client reports the unsupported combination instead of silently falling back.
- The optional fast domain-routing trial is off by default and applies only to domain-only AWG/WG lists.
- Domain-engine limitations: IPv6 destinations and remote ICMP/ping are unsupported; encrypted DNS that hides hostnames may prevent domain matching; app rules match executable paths, not child processes.

## Installer and updates
- Windows x64 installer; unsigned. Windows SmartScreen may warn because no code-signing certificate is applied.
- Clean install only. The installer refuses to proceed over an existing AmneziaVPN, VoPreN or AmneziaWG installation/service.
- Automatic application updates are disabled. Updates are manual through this repository's Releases page.
- No automatic rollback is implemented or planned. If a build has a problem, uninstall it and choose the desired installer.

## Verification provenance
- Operator-confirmed installation and launch on Windows 11.
- Operator-confirmed recognition of the Premium configuration and successful real VPN connection using the installed VoPreN 1.0.0 Stable build.
- Earlier operator validation confirmed clean uninstall behavior with no residual application components.
- The archived CI build metadata records `premium_verified=false` and `runtime_verified=false` because those fields describe what the automated CI fixture itself verified at build time. They are not a representation of the later operator-confirmed Premium recognition and real VPN connection; the artifact metadata is intentionally not rewritten after the fact.
- The final CI runtime smoke report and installer checksum are retained with the build artifact.

## Source and license
The project is based on the pinned AmneziaVPN 5.1.1.10 upstream revision in `manifest.json`. The build carries `source-changes.patch` and its SHA-256 in `build-info.json`; apply the patch to the pinned upstream source revision to reproduce the integrated source changes. Upstream attribution and GNU GPL v3 licensing are retained.
