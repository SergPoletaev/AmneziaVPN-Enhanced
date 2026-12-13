VoPreN Offline Assistant 2 — RC11 / RC14

Распакуйте весь ZIP. START.cmd — проверка готовности, ничего не меняет в Windows или VPN.
Нажмите «Папка установщиков...» и выберите папку с двумя EXE:
VoPreN_1.0.0-rc11_WINDOWS-X64_VM-ONLY.exe
VoPreN_1.0.0-rc14_WINDOWS-X64_VM-ONLY.exe
Официальный AmneziaVPN_5.1.1.10_windows_x64.exe — дополнительный, необязательный резерв.
RC11: https://github.com/SergPoletaev/AmneziaVPN-Enhanced/actions/runs/48973598888/artifacts/16617831671
RC14: https://github.com/SergPoletaev/AmneziaVPN-Enhanced/actions/runs/49141304364/artifacts/16688239571
RC11 SHA256: 623902e88ad7ec1177fd1b4110b1f2a5d880e09f577adf53c4635b2e10feb699
RC14 SHA256: bd5779112bb182c1ec41cdb29c1506fb2f725a352f9f88386838777bf4bdebdf

Помощник проверяет оба EXE, аварийный EXE, установленный клиент и доступность изоляции.
Кнопка Benchmark запускает проверенную версию 3. Начните с работающей RC11.
Кнопка аварийного восстановления открывает папку Recovery, не запускает восстановление.
Сохранить отчёт VoPreN-RC14-Readiness.jsonl. Ключи, адреса, путь папки и конфигурации не записываются.
Не удаляйте RC11. RC14 VM ONLY. Не включайте лабораторный VLESS в основной ОС.
Перед аварийным восстановлением прочитайте Recovery/README-RU.txt.
START.cmd задаёт политику только своему процессу PowerShell; постоянные настройки не меняет.
Переход и откат RC11–RC14 проверены на синтетическом состоянии Windows; реальная подписка RC14 ещё не проверена.
