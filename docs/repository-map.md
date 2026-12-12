# VoPreN — карта репозитория

Снимок до уборки: [b72974b2fe00c40fe400c0ce5e576f78f0b7981a](https://github.com/SergPoletaev/AmneziaVPN-Enhanced/tree/b72974b2fe00c40fe400c0ce5e576f78f0b7981a); архивная ветка [archive/pre-cleanup-2026-12-12](https://github.com/SergPoletaev/AmneziaVPN-Enhanced/tree/archive/pre-cleanup-2026-12-12). История Git не переписывается. Удалённые из main исторические материалы доступны там.

## Текущие компоненты

| Каталоги | Назначение |
|---|---|
| stage2, stage3, stage4, stage5, stage6 | Доменный движок, упаковка, массовые списки, российские базы и синхронизация |
| stage7, stage8, stage9, stage12, stage14, stage16 | Установка, службы, защитные проверки, реальные маршруты и подписка |
| stage19, stage21, stage22, stage24, stage26 | Палитра, ребрендинг, независимость режимов, массовое редактирование, интерфейс |
| stage29 | Проверка зарегистрированных команд обслуживания Windows |
| stage31 | RC12: исправления интерфейса, поддержка и браузерный прототип |
| stage27 | Benchmark v2 и его тесты |
| stage30 | Текущий помощник RC11 и возврат к RC10 |
| stage28 | Экспериментальная VLESS-ветка; сохранена для анализа регрессии, исключена из изолированной RC12 проверки |
| stage11, stage13, stage18 | Дополнительные инструменты резервного восстановления, переносимого экспорта и возврата к официальному клиенту |

## Actions

- windows-candidate — основной конвейер (пока конфигурация RC11; перед RC12 необходимо переключить на Stage31 и исключить Stage28).
- rc12-qml — текущая изолированная проверка интерфейса и браузерного прототипа.
- rc11-transition — репетиция текущего перехода и отката.
- routing-benchmark — проверка Benchmark v2.
- release-source — аудит исходников; vless-source — исследовательский аудит Stage28.
- rc6-test-kit, rc8-offline-assistant — вспомогательные комплекты восстановления/экспорта.

## Архивировано из main

- [stage10](https://github.com/SergPoletaev/AmneziaVPN-Enhanced/tree/b72974b2fe00c40fe400c0ce5e576f78f0b7981a/stage10)
- [stage15](https://github.com/SergPoletaev/AmneziaVPN-Enhanced/tree/b72974b2fe00c40fe400c0ce5e576f78f0b7981a/stage15)
- [stage17](https://github.com/SergPoletaev/AmneziaVPN-Enhanced/tree/b72974b2fe00c40fe400c0ce5e576f78f0b7981a/stage17)
- [stage20](https://github.com/SergPoletaev/AmneziaVPN-Enhanced/tree/b72974b2fe00c40fe400c0ce5e576f78f0b7981a/stage20)
- [stage23](https://github.com/SergPoletaev/AmneziaVPN-Enhanced/tree/b72974b2fe00c40fe400c0ce5e576f78f0b7981a/stage23)
- [stage25](https://github.com/SergPoletaev/AmneziaVPN-Enhanced/tree/b72974b2fe00c40fe400c0ce5e576f78f0b7981a/stage25)

Также убраны 13 старых workflows и соответствующие запросы запуска. Сохранённые workflows, их файлы запросов и зависимости не менялись. Архивация не пересобирает программу, не изменяет сетевое ядро, настройки пользователя или существующие артефакты; сроки хранения артефактов определяет GitHub. Дальнейшее объединение активных Stage в функциональные каталоги — отдельный рефакторинг после проверки RC12.

RC12: main Windows workflow switched to Stage31 + diagnostics/integrate.py (Stage28 excluded). Existing source audit workflows remain historical/research. New diagnostics and installer/diagnostics folders are active. RC12 migration rehearsal remains separate, after exact installer artifact exists.
