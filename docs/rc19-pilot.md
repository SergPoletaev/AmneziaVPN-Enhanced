# VoPreN RC19 — controlled pilot

RC19 carries forward the RC18 candidate and includes two Windows service-lifecycle corrections now verified on the isolated Windows runner:

- The main AmneziaVPN service now deactivates its Windows daemon while the owning LocalServer is still alive, avoiding the shutdown callback lifetime fault.
- Split Tunnel driver cleanup now opens the SCM service with DELETE/STOP/query rights, requests a bounded stop, closes handles, and deletes the service registration.

The isolated compiled-binary shutdown test passed: service stopped with Win32 exit code 0, no SCM 7031/7034 events or application faults, service process absent, and Split Tunnel driver service absent after teardown.

This is still a controlled pilot, not a Stable release. CI evidence is not proof of a real Premium connection or a user's complete Windows installation. Before installing on the main PC, preserve/export the existing Premium key and VPN configuration. The operator test must use a clean Windows environment without the official AmneziaVPN service installed, then verify installation, AWG encrypted traffic, reconnect, and complete uninstall cleanup.

No automatic rollback is provided or planned: if the application fails, uninstall it and choose whether to install another build. Do not treat CI results as Premium verification or release approval.

## Operator host acceptance — 2026-12-16

The operator installed RC19 on a real Windows 11 host and confirmed the expected installation directory `C:\\Program Files\\VoPreN`. The Windows 11 Installed Apps entry successfully opened the VoPreN maintenance/uninstaller UI; removal completed normally without requiring a reboot after the preceding RC17 removal. The operator additionally confirms that uninstall leaves no residual application components. Premium configuration is recognized by the client; further Premium-specific iterations are explicitly out of scope unless a concrete regression appears. These are operator-confirmed host results, separate from the synthetic CI fixture.

The installer/removal acceptance gate is closed for this candidate. Do not repeat these checks or run another Premium-only cycle without a new defect. Remaining practical validation should focus on actual client networking and routing behavior (VLESS/Xray where enabled, AWG/WG, split-tunnel behavior, DNS and representative sites), not on repeating the already accepted installer, uninstall, or Premium recognition checks.
