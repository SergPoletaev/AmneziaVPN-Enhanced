# RC8: переход и откат

RC8 run [48846952936](https://github.com/SergPoletaev/AmneziaVPN-Enhanced/actions/runs/48846952936) passed 3/3 jobs. Installer artifact 16557792448 SHA256 a7a9312f7c17a17183d5a74fff0d3eee17f3d039512ab0dd5e82577b63eac911. The 10k Windows route RPC add/delete took 861/840 ms; counts and cleanup checked. No real tunnel.

Stage17 uses that exact artifact and official 5.1.1.10 installer pinned to the GitHub release asset SHA256; no rebuild. It requires valid official Authenticode, a disposable GitHub-hosted runner, no existing installation, and only synthetic settings. It exercises official install/start, official purge, existing RC8 extended lifecycle, original reinstall/start and binary hash/marker retention. It fails closed if any required clean-state check fails and never forcibly deletes unknown directories or services. This is a rehearsal, not a production migration script. Real backup restore, credentials, actual VPN traffic, active tunnel, and rollback on the operator's PC remain unverified.

## Локальная подготовка (без удаления)

В оригинальной AmneziaVPN создайте резервную копию штатной функцией «Резервное копирование». Файл .backup содержит пароли и приватные ключи (см. upstream PageSettingsBackup.qml), хранить локально, не отправлять в чат или GitHub. Сохраните исходный ключ Premium отдельно. Заранее сохраните официальный подписанный установщик текущей версии локально. Не отключайте VPN, не удаляйте клиент, не меняйте службы ради подготовки. RC8 остаётся VM-only до отдельного решения по безопасному переходу.

Для реального перехода потребуется подтверждение работоспособного восстановления, согласованное окно без VPN и доступный локально официальный установщик; никакого параллельного запуска клиентов с общими идентификаторами службы, IPC и настроек. Если обязательные проверки не пройдены, оставить официальный клиент.
