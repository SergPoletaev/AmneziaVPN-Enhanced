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
- Operator-confirmed Windows 11 installation in `C:\\Program Files\\VoPreN`.
- Operator-confirmed removal through Windows 11 Settings → Apps; no residual application components were observed.
- Operator-confirmed recognition of the existing Premium configuration. This confirms configuration recognition only; it is not a claim that every Premium subscription or server is verified.
- The release build metadata keeps `premium_verified=false` and `runtime_verified=false` until the exact final CI smoke evidence is available. Synthetic CI fixtures are not represented as a real production subscription.
- The exact final CI runtime report and installer checksum are distributed alongside the build artifact.

## Source and license
The project is based on the pinned AmneziaVPN 5.1.1.10 upstream revision in `manifest.json`. The build carries `source-changes.patch` and its SHA-256 in `build-info.json`; apply the patch to the pinned upstream source revision to reproduce the integrated source changes. Upstream attribution and GNU GPL v3 licensing are retained.
