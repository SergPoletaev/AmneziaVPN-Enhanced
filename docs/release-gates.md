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
