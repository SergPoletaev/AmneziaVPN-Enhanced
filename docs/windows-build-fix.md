# Windows candidate: OpenVPN and build-time fixes

Run [48647439261](https://github.com/SergPoletaev/AmneziaVPN-Enhanced/actions/runs/48647439261) passed source preparation on both OSes but failed while configuring dependencies. MSVC 19.52.37029.0 reported C2220 / C4047 / C4024 in OpenVPN 2.7.0.

## Changes

- Keep the original pinned OpenVPN version and archive SHA-256. Register two exact corrections in its Conan recipe: pass extra_certs_file_inline (bool), not extra_certs_file (pointer), to check_file_access_inline; convert strstr() explicitly to bool using != NULL.
- Upstream references: [extra-certs and bool backport](https://sourceforge.net/p/openvpn/mailman/message/59443478/), [MSVC bool fix](https://patchwork.openvpn.net/project/openvpn2/patch/20261119212622.5852-1-gert%40greenie.muc.de/). Do not suppress compiler warnings or alter TLS policy.
- Local integration validates the two changed recipe paths, normalized patch bytes, Git index and worktree agreement, and diff --check. Both nested patches were checked against exact pinned upstream line contexts before CI.
- Configure Conan for Release only; previous logs showed OpenSSL built in both Release and Debug although the client is compiled in Release.
- Cache completed Conan package data only after successful configure, scoped by runner image, MSVC version and recipe content. Clean temporary source/build/download folders first. Cache failure is nonfatal. No credentials or profile settings cached. Cache reuse still depends on GitHub retention and quota.
- No artifact uploads or automatic builds on normal commits.

## Limits

Subsequent runs 48656645206 and 48667560142 passed Windows compilation. The latter saved the Conan archive and passed all five selected test suites. No installer or real VPN runtime test yet, and Premium compatibility remains unverified.
