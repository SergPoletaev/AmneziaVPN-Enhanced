# VoPreN 1.0.0 RC12 — experimental Windows candidate

Includes RC11 UI and installer identity, Stage31 provider/support separation, green selected states, scroll jumps, and native asynchronous IP, quality and browser benchmark diagnostics. Returns to pre-Stage28 VLESS routing code (RC10 baseline); Stage28 regression research remains separate. This is not a verified fix for Russian CDN coverage or dynamic VLESS domain routing.

Isolated gate 49000593863 passed EgressProbeTest (6 QtTest cases), QualityProbeTest (8), BrowserReportTest (5), existing QML gate, browser JS and Maintenance Observer v2 self-tests. New dialog runtime check is required in the full build before compiling the client. Browser companion is included separately in the artifact, needs explicit Chrome installation, manual measurement and JSONL import. No headless browser, profile access, native messaging or automated CAPTCHA bypass. Real speed endpoint and actual tunnel still require host verification.

Maintenance Observer v2 is included for read-only diagnosis. Actual Windows Settings modify/uninstall failure not fixed or reproduced in CI; existing maintenance safeguards remain. Full lifecycle smoke checks registered commands, startup and independent CLI cleanup, not interactive applet confirmation.

Unsigned VM-only candidate. Do not install over the existing client or bypass protections. Preserve exact RC11 installer and recovery files. Do not approve production or host migration until independent lifecycle and exact RC11-to-RC12 rollback rehearsal pass. No real Premium account, tunnel, DNS leak or host performance verification by CI. No full DNS/WebRTC diagnostics yet.

Repository rename deferred until stable release.
