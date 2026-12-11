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
