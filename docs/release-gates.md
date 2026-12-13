# Consolidated release gates / Укрупнённый план выпуска

## Текущая точка: RC7

RC6 [build 48800996082](https://github.com/SergPoletaev/AmneziaVPN-Enhanced/actions/runs/48800996082) and [runtime 48806383473](https://github.com/SergPoletaev/AmneziaVPN-Enhanced/actions/runs/48806383473) passed compilation, eight regression suites, synthetic repository backup roundtrip and full extended runtime gate on the same installer. Strict directory preservation including existing log passed. Real IPC route tests verified 1,000 and 10,000 routes added/deleted, no residual routes. RPC timings: add 171/1747 ms, delete 228/1672 ms. Actual tunnel, full UI, Premium, migration and comparative 50k live test remain unverified. Local test kit is in stage13; portable rollback export uses the pinned upstream list JSON schema, explicitly reports unsupported dynamic domain rules and keeps backups unchanged. Use the same RC6 binary, no new build. Do not request a new build merely for documentation.

## Аудит Premium и RC7

RC7 [48818074254](https://github.com/SergPoletaev/AmneziaVPN-Enhanced/actions/runs/48818074254): 3/3 CI jobs, 17/17 selected offline subscription cases, all prior regression/backup/runtime gates passed. Exact RC7 binary retained for live testing. No real VPN/Premium verification. No rebuild for this documentation update.


[Проверка исходников и форков](premium-integration-audit.md): найден дефект классификации при пустых legacy endpoint; исправление и 17 офлайн-тестов штатного импорта/обновления включены в RC7. Реальный Gateway и подписка остаются непроверенными, RC6 сохранён. Один объединённый build, без production-параметров в публичном CI.

## Блок A — единый функциональный кандидат RC5/RC6/RC7

Объединяет прежние сетевой этап, Premium, интерфейс и подготовку миграции. Сначала исследуем и проверяем уже собранный RC4; затем объединяем необходимые изменения в одну версию. Не назначаем отдельные RC каждому исправлению.

| Область | Условие допуска / evidence |
| --- | --- |
| AWG/WG | Авторизованный тестовый конфиг, успешный handshake и трафик через туннель; отключение и повторное подключение |
| Маршрутизация | Оба режима split tunneling, точные домены, маски .ru/.su/.рф, общие IP, штатный режим без экспериментального движка |
| Массовые правила | 1/10/50 тыс. записей, замер импорта, подключения и отключения относительно официального клиента на сопоставимой VM; фактические маршруты, ошибки и память |
| DNS и безопасность | Проверка DNS, IPv6, Kill Switch, QUIC, DoH/ECH с явным обозначением ограничений; отсутствие непреднамеренных обходов VPN |
| LAN | Доступность локальной сети в предусмотренных режимах; scrcpy/ADB на реальном локальном стенде, а не имитация успеха на GitHub |
| RU-базы | Загрузка, фильтрация, предпросмотр, обновление, удаление устаревших записей, сохранение ручных правил, отмена и восстановление; проверка после перезапуска клиента |
| UI и ASM | Сверка функций с актуальной ASM, русификация, понятные статусы и ошибки; отсутствующие возможности перечислить явно |
| Premium | Подключение с легитимно выданным отдельным AWG-конфигом на тестовом стенде; отдельно проверить доступность официальной публичной конфигурации API. Работа AWG не доказывает поддержку ключа подписки, выбора локаций или продления. Не извлекать закрытые параметры, не подменять серверы и не обходить авторизацию |
| Миграция | Проект переноса пользовательских настроек и отката на официальную версию, без передачи приватных ключей или токенов в CI; испытание в отдельной VM с контрольной точкой |

**Выход блока A:** единый RC6 для полноценного функционального тестирования на отдельной Windows-машине. Обязательные системные и сетевые проверки должны пройти до утверждения кандидата. Если нет авторизованного тестового сервера или официальной конфигурации Premium, помечаем блокировку, а не обещаем совместимость. Одна новая полная сборка в штатном сценарии; повтор при реальном блокирующем дефекте допустим. Не устанавливать RC поверх рабочего официального клиента.

## Блок B — release gate 1.0.0

Используем RC6 для заключительной проверки; не меняем проверенный бинарник без причины. При изменении исходников или установщика повторяем затронутые проверки и выпускной smoke.

- Реальный тест миграции и обратного перехода на официальную версию с сохранением доступных пользовательских данных; проверка нештатного прерывания и восстановления.
- Проверка идентичности сервисов, каталогов, обновлений и подписи; никаких молчаливых автоматических замен официального клиента. Неподписанный установщик явно маркируется; доверенная подпись требует законно доступного сертификата.
- Сопоставление фактического UI и ASM, устранение блокирующих дефектов, проверка RU-правил после обновления и перезагрузки.
- Итоговый аудит безопасности, лицензии GPLv3, воспроизводимости исходников, хеша установщика, информации о сборке и документированных ограничений.
- Полноценная работа Premium через штатный интерфейс — обязательное условие заявления о замене официального Premium-клиента. Если недоступна, выпуск только как явно ограниченный вариант, по согласованию с пользователем.
- Публикация GitHub Release только после подтверждения критериев и решения пользователя о переходе. При наличии блокеров статус остаётся RC.

## Экономия CI

- Документация, статические проверки, небольшие модульные тесты и анализ существующих логов не требуют новой Windows-сборки.
- Тестировать уже собранные артефакты повторно без компиляции. Хранить только нужные EXE и ограниченную диагностику; не публиковать секреты, пользовательские конфиги, ключи, токены и необработанные сетевые журналы.
- На крупный блок — одна плановая Windows-сборка с кэшем Conan, регрессиями и отдельным runtime smoke; не перезапускать успешные тяжёлые задачи ради косметики.
- Никакого заранее гарантированного количества итераций: дефекты безопасности, установщика и сетевой части являются стоп-факторами.

## RC8 migration gate update — 2026-12-11

RC8 [48846952936](https://github.com/SergPoletaev/AmneziaVPN-Enhanced/actions/runs/48846952936) passed 3/3 jobs, all 18 selected offline subscription cases and the full system/route gate. Stage15 live account_info passed independently with official VPN connected. The exact RC8 artifact was reused in [migration rehearsal 48855770828](https://github.com/SergPoletaev/AmneziaVPN-Enhanced/actions/runs/48855770828): real official install -> RC8 -> official reinstall, verified signature/hash, synthetic marker retained at all checkpoints, original executable and service restored. See [archived Stage17 rehearsal](https://github.com/SergPoletaev/AmneziaVPN-Enhanced/blob/b72974b2fe00c40fe400c0ce5e576f78f0b7981a/stage17/README-RU.md). No actual subscription restore, tunnel, LAN, DNS or working-PC approval. Do not repeat the completed CI tests or remove the existing installation guard without a separate validated local recovery plan.


## RC13 combined AWG/Xray runtime — PASS (2026-12-13)

Exact candidate artifact 16676211596, installer SHA256 db2e46676b8e5f675012866bc9cdb96c270a93893cd2ecfb1f10ac7b71ae5e18. Native service gate 49130162157 (evidence 16682762695) and combined AWG overlay gate 49134195258 (evidence 16684532756) completed successfully, including post-job cleanup. Logs of job 151144063534 explicitly show both split modes, direct and encrypted AWG HTTP markers from expected sources, UDP/TCP synthetic DNS, owner cleared after each cycle, network/process restoration and passed=true, error=null. Previous 1k/10k/50k route and raw Wintun results on same artifact remain valid. The direct marker is local, and this is the exact compiler plus service IPC, not full GUI orchestration or external public egress. No claim of leak-proof crash recovery, LAN, real Premium or host approval.

Next gate: official signed AmneziaVPN 5.1.1.10 -> exact RC13 -> official 5.1.1.10 on a disposable hosted Windows runner. Reuse previously passed Stage17 migration rehearsal (48855770828), pinned official asset SHA256 and signature; retarget only candidate identity, and add restoration hash check for official service binary as well as client. Synthetic registry marker only, no account or private credentials, no compilation or network fixture repetition. Do not treat this as proof of subscription restoration, a recommendation to replace the operator's current VPN, or a test of newer official versions. Current migration result pending.


## RC13 official rollback verified — 2026-12-13

Run 49136234272, evidence 16685791264, completed SUCCESS. Job 151150524114 reports signed official installer and both installer hashes verified; synthetic registry marker survived all three phases; original client and service binaries restored by hash; service running; passed=true; rollback_error=null. Same RC13 installer SHA256 db2e46676b8e5f675012866bc9cdb96c270a93893cd2ecfb1f10ac7b71ae5e18. No real subscription restore or host approval.

Next: extend the already successful AWG/Xray simultaneous fixture with the service's real 30-second exclusive owner lease. Both modes must carry packets, second owner deliberately stops heartbeat (hung client simulation, not service crash), token must expire and overlay adapter disappear without explicit stop, replacement owner must reject old token heartbeat and ignore stale stop, actual direct/encrypted markers must pass again, underlying AWG transport and final route/DNS/process restoration must pass. No VPN compilation, no default route mutation, no real provider traffic. The test is not a fail-closed crash test: whole-service crash, dynamic WFP loss, full GUI, LAN, real Premium and external egress remain open.


## RC13 owner expiry/reconnect verified — 2026-12-13

Run 49137737802, evidence 16685339760, completed SUCCESS. Job 151155298724 reports lease expiry at 30423 ms, adapter removed, stale owner denied, replacement session both direct/encrypted paths PASS, underlying AWG transport preserved and route/DNS/process restoration PASS. Same exact installer SHA256 db2e46676b8e5f675012866bc9cdb96c270a93893cd2ecfb1f10ac7b71ae5e18. No additional VPN build.

Next gate: abruptly terminate exact installed native VLESS service console while TUN/WFP and persistent FakeDNS journal are demonstrably active, verify network baseline returns, launch same binary with same secured store, verify all three synthetic mappings through real TCP and UDP DNS, orderly stop and restore SCM. The seed phase explicitly leaves a live session; process death is not an orderly stop. The original dynamic WFP session necessarily loses its filters when service dies; this is a recovery gate, NOT a fail-closed leakage gate. The latter remains a release blocker requiring durable ownership/recovery design and separate verification. Real Premium, public-site performance and LAN remain unverified. All operations restricted to disposable hosted Windows; no credentials or real endpoints. Existing RC13 binary unchanged. No repeat of previous AWG or large route test for this fixture-only stage.


## Active native service crash recovery — PASS (2026-12-13)

Run 49138900791, evidence 16686850927: directly inspected service-crash-report.json, service-probe-restoration.json and smoke-report.json. Active session confirmed before forced termination, baseline_after_crash=true, restarted=true, mappings_recovered=true, orderly_stop_restored=true, network_restored=true, service_running=true, passed=true, error=null. Same exact RC13 installer SHA256 db2e46676b8e5f675012866bc9cdb96c270a93893cd2ecfb1f10ac7b71ae5e18. crash_fail_closed_verified=false: dynamic WFP rules disappear on service death by design.

Stage36 implements a narrowly scoped proof for the next design: persistent sublayer and deny filter (one dynamically chosen IPv4 loopback TCP destination port), dynamic higher-weight permit in the same sublayer, each with unique per-run GUID. Prove actual baseline echo, explicit WSAEACCES, dynamic allow, permit loss after forced owner exit, repeated denial, replacement owner, orderly permit close, transactional scoped deletion and final echo. No global firewall rule, no default routes, no VPN install, no production change. Test checks ownership before removing only its own filters and sublayer; refuses foreign objects. Microsoft WFP object lifetime and arbitration: https://learn.microsoft.com/en-us/windows/win32/fwp/object-management and https://learn.microsoft.com/en-us/windows/win32/fwp/filter-arbitration. Persistent objects survive the process; dynamic objects may refer to longer-lived objects. This proof is not full-device fail-closed, UDP/IPv6, reauthorization of established flows, BFE restart, LAN, or a release-ready recovery mechanism. Before integrating a global guard, require verified privileged recovery without user secret access, transactional explicit disconnect and rollback/uninstall, stable owner identity and protection from stale permits. Windows compile and live test pending; no candidate rebuild.


## Scoped WFP lifetime proof — PASS (2026-12-13)

Run 49140488288 (evidence 16687367554) completed successfully, including cleanup. Logs of job 151164021663 report baseline, persistent_block, active_permit, forced_owner_exit, block_after_crash, replacement_permit, block_after_orderly_exit, cleaned, baseline_restored and passed=true; error=null. The test was limited to one IPv4 loopback TCP port. No VPN fail-closed claim.

Stage37 extends the design to app identity scoped persistent IPv4/IPv6 blocks and atomic dynamic permissions. The only target is the dedicated vopren_fence_marker.exe; unrelated Python control traffic must remain unaffected. Test real TCP and UDP in each family, new socket denial and existing flow reauthorization after forced permission-owner death, no payload reaching an independent echo server, stale/active permit cleanup refusal, replacement permission, orderly revocation and exact transactional cleanup. This is a reusable application-scoped lab policy, not a whole-device VPN guard; no system-wide firewall mutation, no VPN build, no external endpoints. Windows compilation and runtime are pending. A failure on established flows is a substantive result requiring a different WFP enforcement strategy, not an excuse to weaken the assertion. Production service integration, authenticated recovery, service/uninstall and BFE/reboot behavior remain open. Premium/live websites/LAN remain unverified.


## RC14 integrated candidate — 2026-12-13

App fence run 49140813337, job 151165073240, completed SUCCESS: IPv4/IPv6 TCP/UDP new and established socket denial after owner death, independent control application unaffected, replacement permit, protected cleanup, restored echo. This was application-scoped loopback, not full-device protection. RC14 combines the verified lifetime architecture with the existing native VLESS service WFP session: persistent exact sublayer and IPv4/IPv6 deny filters, dynamic existing bound service/TUN permits, cross-process owner mutex, adoption after crash, explicit verified orderly disarm, retained fence on lost owner or failed adopted start, and scoped local recovery fixture. No broad reset, no foreign filter deletion, no production activation; native mode remains behind existing protected-store lab gate. The full-device lab guard can cut network after a crash, deliberately; independent local watchdog and recovery are required on hosted Windows. Crash proof tests real TCP loopback denial after service termination and active-owner recovery refusal, not all physical egress or all traffic directions. Do not treat scoped tests or source integration as a production security result. No real Premium, real websites/LAN, BFE/reboot, installed GUI recovery, standard-user recovery or migration of this new build verified yet. The next run is a single audit, compilation, package and consolidated installed runtime gate (raw TUN, actual native service crash, AWG+overlay reconnect, 50k routes, install/uninstall); all gates must pass. RC13 artifacts unchanged. RC14 unsigned VM-only.


## RC14 complete integrated gate — PASS (2026-12-13)

Run 49141304364 completed SUCCESS across audit, compile and independent installed smoke. Exact installer artifact 16688239571, SHA256 bd5779112bb182c1ec41cdb29c1506fb2f725a352f9f88386838777bf4bdebdf; evidence 16689701638. Directly inspected smoke-report.json (passed=true, native_tun_probe_passed=true, native_service_probe_passed=true, awg_peer_probe_passed=true, live_routes_passed=true, clean_lifecycle_passed=true, remaining_processes_after_uninstall=[], premium_verified=false), service-crash-report.json (active_before_crash=true, forced_exit=true, baseline_after_crash=true, restarted=true, mappings_recovered=true, orderly_stop_restored=true, crash_fail_closed_verified=true, error=null), service-probe-restoration.json (network_restored=true, service_running=true). The crash denial assertion is local TCP after actual native service death and verified durable rule identity; does not prove all physical egress, BFE restart, boot-time fail-closed, AWG-wide protection or safe installed GUI recovery. AWG/Xray overlay recovered after 30432 ms lease expiry. No real subscription or public-site/LAN test.

Stage39 combines official signed 5.1.1.10 -> RC14 -> original rollback rehearsal with a read-only Windows PowerShell offline readiness helper, reusing exact installer and verified prior rehearsal. Checks SHA-256, Authenticode, installed services/processes and feature availability without modifying the host. No candidate launch, no secret input, no automatic uninstall, no production firewall recovery or host approval. Package helper only (no repeated installer upload); official installer remains available from pinned release. Windows Sandbox availability does not prove driver compatibility; isolated real test requires actual compatible Windows VM and local legitimate subscription. User's existing VPN must not be removed solely to test RC14. No rebuild. Real subscription import/config/tunnel, public sites, LAN, crash-safe user recovery and release approval remain blockers. Migration and helper checks pending.


## Official RC14 migration and read-only readiness — PASS (2026-12-13)

Run 49147361877, job 151186046000: 48 readiness decision combinations, hash verification and WinForms construction passed; helper artifact 16689579696. Official signed installer verified, synthetic marker retained, exact official client and service hashes restored, rollback_error=null, passed=true; evidence artifact 16689684943. No real subscription restoration proven.

Stage40 adds a separate native offline recovery EXE derived from the exact verified RC14 package header, extracting only inspection and removal routines; no filter creation, arbitrary GUID input, Qt dependency or service control. Refuses active client/service/adapter and requires administrator plus explicit interactive confirmation. CI-only test mode uses the same checks, without a dialog. Actual installed RC14 crash gate exercises active-owner refusal, persistent denial, independent recovery, idempotency, local echo restored, restart with the same protected journal and clean uninstall. One run, no VPN rebuild, no repeats of AWG or large-route gates. This is an RC14-specific lab recovery tool, not permission to use RC14 on the working PC. Real Premium, public sites/LAN, full physical leak protection, boot-time behavior and production GUI recovery remain unverified. Until this gate passes the recovery artifact is not published.


## RC14 independent offline recovery — PASS (2026-12-13)

Run 49150699630, job 151196671457: 160 policy decision cases passed; active Wintun OPER=1 MEDIA=1, process present, recovery refused; after forced service exit dormant Wintun OPER=2 MEDIA=0 HARDWARE=0, routes=0 addresses=0 unsafe=0. Actual RC14 persistent denial remained before independent recovery. Downloaded evidence artifact 16692230040 and checked service-crash-report.json: portable_recovery_requested, portable_live_owner_refused, portable_abandoned_recovered, portable_idempotent, crash_fail_closed_verified, mappings_recovered, orderly_stop_restored all true; error=null. service-probe-restoration.json network_restored=true, service_running=true; smoke passed and clean_lifecycle_passed=true, exact installer SHA256 bd5779112bb182c1ec41cdb29c1506fb2f725a352f9f88386838777bf4bdebdf. Recovery artifact 16691163212, EXE SHA256 8a3def57c53520e2eac76f5cbe219795753f669283eb2fc2e4a1010c07030a08. Readiness artifact 16689579696 from successful official rollback run 49147361877. Both artifact ZIP manifests independently verified (all nine original files). No new VPN build or test trigger. Recovery remains limited to exact RC14 durable WFP fence, not general network repair. Real subscription/public egress and LAN not tested. RC14 remains VM ONLY; do not remove working VPN or activate laboratory VLESS on physical PC. Next milestone is one practical acceptance session in compatible isolated Windows, not repeat of passed CI.
