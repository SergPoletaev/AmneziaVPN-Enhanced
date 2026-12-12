# RC5 functional verification

The read-only local Windows helper `stage10/network-snapshot.ps1` records route counts, service status, interface indices and route selection for up to three user-chosen IPv4 addresses. It neither changes routing nor uploads information. Use on a disposable VM with an authorized configuration, not on the host under test until the installer is approved. The addresses are passed locally and are not recorded in JSON; interface indices and counts are still system metadata. No secrets in GitHub.

Run the helper for baseline, connected, and disconnected, with the same three targets. Example:

```powershell
.\stage10\network-snapshot.ps1 -Phase baseline -OutputDirectory .\RC5-results
```

Optional arguments: DirectIPv4, VpnIPv4, LanIPv4. Choose destinations you control or are authorized to test. Record the same probes on an official baseline VM. Route selection alone is insufficient: check actual traffic and observed egress with an authorized server; verify DNS, IPv6, Kill Switch on unexpected failure, LAN access and reconnect, compare both modes, domain rules and 1k/10k/50k route lists. Test UI interactions, daily cache, pending update discard, profile switch, list editing during disconnect/reconnect and preservation of manual rules. No automatic connection or remote server setup. Premium subscription API and ASM feature parity remain unverified; the AWG config test does not prove full Premium support. No signed production release.

RC5 fixes profile visibility, pending cache hash verification, stable hostname removal, and guards routing edits against connection state changes. It includes the RC4 service STOP correction and RC5 installer preflight and ownership tests. CI package smoke is still a prerequisite, not a real VPN test.


Historical command paths above refer to [the archived source snapshot](https://github.com/SergPoletaev/AmneziaVPN-Enhanced/tree/b72974b2fe00c40fe400c0ce5e576f78f0b7981a); the standalone Stage10 helper is not part of the current build.
