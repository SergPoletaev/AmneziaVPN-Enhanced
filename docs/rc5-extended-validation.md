# RC5 extended release checks

Verified build [48777088292](https://github.com/SergPoletaev/AmneziaVPN-Enhanced/actions/runs/48777088292) passed eight CTest suites and the full basic install smoke. Exact RC5 artifact 16520741974, installer SHA-256 bacee17864723dbc87a60a298a3e0d82bce21f06bacb9ec6d330e43a53972e5c. Unsigned, clean VM only. The CLI did not automatically start the service; explicit start/stop/restart worked. The positive smoke exercised process survival, not complete GUI use.

Extended workflow reuses the exact installer, without recompiling. It adds disabled tunnel-service and pre-existing directory sentinels, checks local named-pipe availability before/after stop/restart/uninstall, and verifies a synthetic registry setting survives removal. This is a local transport test, not a Qt Remote Objects RPC test, VPN handshake or leak test. No real configuration is used in CI.

## Local backup preflight

In AmneziaVPN use the built-in Settings / Back up your configuration. Keep the resulting .backup files private; they can contain unencrypted passwords and private keys. Never upload them to GitHub or the chat. On your own Windows test VM run:

```powershell
.\stage11\backup-check.ps1 -Backup 'D:\Private\official.backup'
.\stage11\backup-check.ps1 -Backup 'D:\Private\official.backup' -CompareWith 'D:\Private\enhanced.backup' -Output '.\backup-summary.json'
```

The helper reads only, reports counts and equality/missing/different results for selected known keys, excludes actual domain names, server lists and credentials, and refuses to overwrite a source backup. It does not import or convert backups, does not prove successful restoration, and cannot verify Premium. Test roundtrip in a VM by using the app's built-in restore and export features, with separate checkpoints; official client does not understand the managed RU overlay. Do not assume automatic restoration or that official client will preserve custom rules. Export manual/effective lists separately before rollback, and keep a distinct original official backup. Existing source backup import merges settings at the low level, so use clean VM snapshots to avoid old keys remaining.

Live network testing still needs a user-authorized AWG/WG configuration/server and a Windows VM. For Premium a separately issued config tests the data plane, not the production subscription API. No API secret extraction or replacement. Use the local route snapshot and compare known authorized endpoints; test actual packet path, DNS, Kill Switch, LAN and reconnect. Until those and migration are verified, do not publish a stable release or install over the official client.

## First extended run (48787957192)

Synthetic backup checks and refusal of both existing service sentinels passed. The pre-existing directory was refused with the intended marker and nonzero exit; the strict subsequent directory-preservation assertion failed. The original run did not identify the changed item or predicate, so this is unresolved, not a confirmed false positive. A follow-up records before/after file names, sizes and hashes of the synthetic fixture only, original marker equality and service absence. If only an unexpected ordinary file appeared and the marker and services are intact, quarantine the synthetic fixture on the disposable runner and continue independent positive checks; keep the overall extended gate failed. Material changes block the positive test. No recompilation. The already passed basic RC5 smoke is unchanged.

## Second extended run (48788360036)

The before/after inventory identified exactly one additional file: InstallationLog.txt, 643 bytes. The synthetic marker retained identical SHA-256; both services were absent. Every independent positive check passed: pipe opens after start/restart, pipe absent after stop/uninstall, synthetic registry value retained, clean install/start/stop/restart/purge. The strict directory gate remains FAILED for RC5, not waived. Qt IFW 4.7 PackageManagerCore::~PackageManagerCore (https://github.com/qtproject/installer-framework/blob/4.7/src/libs/installer/packagemanagercore.cpp) chooses LogFileName under TargetDir (absolute names are accepted) unless the installer is canceled. The next package routes refusal logs to a unique file in TEMP outside protected directories, attempts cancellation, and still throws before any operations. The source mock verifies this path for all refusal cases; actual packaged IFW behavior is unverified until a new build. The next extended test seeds BOTH a foreign marker and an existing InstallationLog.txt and requires identical inventory and hashes. Do not rerun the unchanged RC5 extended gate merely to get a green check. No stable release until the revised package passes and the live tunnel, Premium and real migration gates are resolved.
