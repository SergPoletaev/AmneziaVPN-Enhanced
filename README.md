# VoPreN

**VoPreN 1.0.0 Stable** is an independent Windows x64 VPN client based on the AmneziaVPN 5.1.1.10 codebase. It is not an official Amnezia product. Subscription services and server infrastructure remain the responsibility of their respective providers.

## Русский

VoPreN — независимый VPN-клиент для Windows x64 на основе AmneziaVPN. Версия 1.0.0 Stable фиксирует текущую функциональность проекта; новые экспериментальные сетевые механизмы в релиз не включены.

### Возможности
- Штатные протоколы клиента, включая VLESS/Xray и AmneziaWG/WireGuard.
- Раздельная маршрутизация по доменам, wildcard-поддоменам, IP и CIDR для AmneziaWG/WireGuard: режим «только выбранные сайты через VPN» и режим «всё через VPN, кроме выбранных сайтов».
- Раздельная маршрутизация приложений по исполняемым файлам.
- Управление RU-базами доменных правил: загрузка, проверка, локальный кэш, предварительный просмотр и отдельный слой управляемых правил.
- Необязательный экспериментальный ускоренный режим доменной маршрутизации для доменных списков AWG/WG; по умолчанию выключен.

### Важные ограничения
- Динамическая доменная и wildcard-маршрутизация на Windows поддерживается для AWG/WireGuard. Для VLESS/Xray эта функция намеренно недоступна; обычное подключение VLESS остаётся доступным. При попытке включить неподдерживаемую комбинацию клиент сообщает об ограничении, а не переключается молча на другой режим.
- Движок доменной маршрутизации не поддерживает IPv6 назначения и удалённый ICMP/ping. Зашифрованный DNS, скрывающий имя домена, может мешать сопоставлению доменных правил. Правила приложений сопоставляют путь EXE, а не дочерние процессы.
- Автоматическое обновление приложения отключено. Новые версии публикуются вручную в [GitHub Releases](https://github.com/SergPoletaev/VoPreN/releases).
- Установщик не подписан кодовым сертификатом: Windows может показать предупреждение SmartScreen.
- Установка рассчитана на чистую систему: установщик откажется работать поверх существующей установки AmneziaVPN/VoPreN/AmneziaWG. При проблеме приложение удаляется штатным деинсталлятором; автоматического отката на предыдущую версию нет.

### Установка и исходный код
Скачивайте Windows x64 установщик и контрольную сумму из раздела [GitHub Releases](https://github.com/SergPoletaev/VoPreN/releases) после публикации релиза v1.0.0. Сверяйте SHA-256 перед запуском.

Проект основан на AmneziaVPN 5.1.1.10; точная базовая ревизия зафиксирована в `manifest.json`. Сборка включает воспроизводимый патч исходников `source-changes.patch`, применяемый к этой базовой ревизии. Сохраняются уведомления и лицензия GNU GPL v3.

## English

VoPreN 1.0.0 Stable is an independent Windows x64 VPN client based on AmneziaVPN 5.1.1.10, not an official Amnezia product. It retains the upstream client protocols, including ordinary VLESS/Xray and AmneziaWG/WireGuard. Dynamic domain, wildcard, IP and CIDR split routing is supported on Windows for AWG/WireGuard only; it is intentionally unavailable for VLESS/Xray, while ordinary VLESS connections remain available. Application split routing matches executable paths. The optional fast domain-routing trial is off by default and applies only to domain-only AWG/WG lists.

The domain engine does not support IPv6 destinations or remote ICMP/ping; encrypted DNS that hides hostnames can prevent domain matching. App rules do not automatically cover child processes. Automatic application updates are disabled. The installer is unsigned and may trigger Windows SmartScreen. Install on a clean system only; existing AmneziaVPN/VoPreN/AmneziaWG installations are rejected. There is no automatic rollback. Releases and checksums are published on [GitHub Releases](https://github.com/SergPoletaev/VoPreN/releases). Licensed under GNU GPL v3; the exact upstream base is pinned in `manifest.json`.

## 简体中文

VoPreN 1.0.0 Stable 是基于 AmneziaVPN 5.1.1.10 的独立 Windows x64 VPN 客户端，并非 Amnezia 官方产品。保留普通 VLESS/Xray 和 AmneziaWG/WireGuard 协议。Windows 上的动态域名、通配符、IP 和 CIDR 分流仅支持 AWG/WireGuard；VLESS/Xray 不支持此动态域名功能，但普通 VLESS 连接仍可使用。应用分流按可执行文件路径匹配。可选的快速域名路由试验模式默认关闭，仅适用于纯域名 AWG/WG 规则。

域名引擎不支持 IPv6 目标和远程 ICMP/ping；隐藏主机名的加密 DNS 可能影响域名匹配。应用规则不会自动覆盖子进程。应用自动更新已关闭。安装程序未进行代码签名，Windows 可能显示 SmartScreen 警告。仅建议在干净系统上安装；检测到现有 AmneziaVPN/VoPreN/AmneziaWG 安装时会拒绝继续。没有自动回滚功能。版本和校验和通过 [GitHub Releases](https://github.com/SergPoletaev/VoPreN/releases) 发布。许可证：GNU GPL v3。

## हिन्दी

VoPreN 1.0.0 Stable, AmneziaVPN 5.1.1.10 पर आधारित एक स्वतंत्र Windows x64 VPN क्लाइंट है; यह Amnezia का आधिकारिक उत्पाद नहीं है। सामान्य VLESS/Xray और AmneziaWG/WireGuard प्रोटोकॉल उपलब्ध रहते हैं। Windows पर डायनेमिक डोमेन, वाइल्डकार्ड, IP और CIDR स्प्लिट रूटिंग केवल AWG/WireGuard के लिए उपलब्ध है; VLESS/Xray के लिए यह सुविधा जानबूझकर उपलब्ध नहीं है, लेकिन सामान्य VLESS कनेक्शन काम करते हैं। ऐप रूटिंग executable path से मेल खाती है। वैकल्पिक तेज़ डोमेन रूटिंग परीक्षण डिफ़ॉल्ट रूप से बंद है और केवल domain-only AWG/WG सूचियों पर लागू होता है।

डोमेन इंजन IPv6 destinations या remote ICMP/ping का समर्थन नहीं करता; hostname छिपाने वाला encrypted DNS डोमेन मिलान रोक सकता है। ऐप नियम child processes को स्वतः शामिल नहीं करते। स्वचालित ऐप अपडेट बंद हैं। इंस्टॉलर unsigned है और Windows SmartScreen चेतावनी दिखा सकता है। केवल clean system पर इंस्टॉल करें; मौजूदा AmneziaVPN/VoPreN/AmneziaWG इंस्टॉलेशन मिलने पर इंस्टॉलर रुक जाएगा। स्वचालित rollback उपलब्ध नहीं है। रिलीज़ और checksum [GitHub Releases](https://github.com/SergPoletaev/VoPreN/releases) पर प्रकाशित होते हैं। लाइसेंस GNU GPL v3 है।
