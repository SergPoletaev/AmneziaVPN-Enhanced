# VoPreN RC19 — controlled pilot

RC19 carries forward the RC18 candidate and includes two Windows service-lifecycle corrections now verified on the isolated Windows runner:

- The main AmneziaVPN service now deactivates its Windows daemon while the owning LocalServer is still alive, avoiding the shutdown callback lifetime fault.
- Split Tunnel driver cleanup now opens the SCM service with DELETE/STOP/query rights, requests a bounded stop, closes handles, and deletes the service registration.

The isolated compiled-binary shutdown test passed: service stopped with Win32 exit code 0, no SCM 7031/7034 events or application faults, service process absent, and Split Tunnel driver service absent after teardown.

This is still a controlled pilot, not a Stable release. CI evidence is not proof of a real Premium connection or a user's complete Windows installation. Before installing on the main PC, preserve/export the existing Premium key and VPN configuration. The operator test must use a clean Windows environment without the official AmneziaVPN service installed, then verify installation, AWG encrypted traffic, reconnect, and complete uninstall cleanup.

No automatic rollback is provided or planned: if the application fails, uninstall it and choose whether to install another build. Do not treat CI results as Premium verification or release approval.
