# AmneziaVPN Enhanced

Independent experimental source integration, based on AmneziaVPN 5.1.1.10. Not an official release.

## Русский

Цель — исправить раздельное туннелирование Windows в самом клиенте AmneziaVPN. ASM остаётся менеджером списков, не сетевым движком.

- Основа: [5.1.1.10](https://github.com/amnezia-vpn/amnezia-client/releases/tag/5.1.1.10), точный SHA в manifest.json.
- Кандидаты: [#3030](https://github.com/amnezia-vpn/amnezia-client/pull/3030), [#3379](https://github.com/amnezia-vpn/amnezia-client/pull/3379), [#3380](https://github.com/amnezia-vpn/amnezia-client/pull/3380). Авторы оригинальных изменений сохраняются через git cherry-pick -x.
- prepare.py проверяет исходные ревизии, состав затронутых файлов и diff --check. При конфликте останавливается.
- Windows CI компилирует экспериментальный кандидат без установки VPN. Не публикует установщик и не запускает сетевые службы. Параметры Premium не подменяются; совместимость не подтверждена.
- Локальный патч исключает приостановку процесса Windows Connection Manager (wcmSvc), сохраняя пакетную обработку маршрутов. Производительность больших списков ещё не измерена. Доменные правила #3382/#3383 требуют отдельной интеграции.
- CI запускается вручную или явным изменением ci/build-request.txt; обычные коммиты сборку не запускают. Промежуточные отчёты выводятся в журналы без расходования квоты артефактов.
- Никакого автоматического обновления установленной официальной программы. Стабильный релиз возможен только после проверки маршрутизации, Premium, LAN, Kill Switch и отката.

Лицензия оригинального проекта: GNU GPL v3. Полные исходники и оригинальные уведомления доступны в зафиксированной ревизии upstream.

## English

Experimental Windows split-tunneling source integration. The manifest pins upstream and six candidate commits. CI checks integration, attempts compilation and runs a targeted unit test. No production credentials, installer, or runtime VPN test. Do not install this candidate. Premium compatibility is unverified. Upstream license and attribution are retained.

## 简体中文

本项目是基于 AmneziaVPN 5.1.1.10 的 Windows 分流实验性源码集成。清单固定上游版本和六个候选提交。CI 检查补丁并尝试编译和单元测试。不提供安装程序，不修改已安装客户端，不保证 Premium 兼容性。保留上游许可证及作者署名。

## हिन्दी

यह AmneziaVPN 5.1.1.10 पर आधारित Windows स्प्लिट टनलिंग के लिए प्रयोगात्मक स्रोत एकीकरण है। निश्चित कमिट और CI के माध्यम से पैच, संकलन तथा यूनिट परीक्षण की जाँच की जाती है। अभी इंस्टॉलर उपलब्ध नहीं है और Premium की संगतता सत्यापित नहीं है। मूल लाइसेंस और लेखकों का श्रेय सुरक्षित है।
