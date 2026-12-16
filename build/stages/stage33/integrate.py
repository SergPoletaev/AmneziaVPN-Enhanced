"""RC13 source integration batch A. Apply only to clean staged RC12 source.

Adds the native recipe, service-owned lab session and client routing dispatch.
Production activation is gated; preserve the RC12 path.
"""
from pathlib import Path
import subprocess
import sys

HERE = Path(__file__).resolve().parent
REPO = HERE.parent
RECIPE = "recipes/amnezia-xray-bindings/conanfile.py"
SERVICE = "service/server/xray.cpp"
HEADER = "service/server/xray.h"
IPC = "ipc/ipcserver.cpp"
IPC_H = "ipc/ipcserver.h"
REP = "ipc/ipc_interface.rep"

def integrate(root):
    def git(*args):
        return subprocess.check_output(["git", *args], cwd=root, text=True).strip()
    if git("status", "--porcelain"):
        raise RuntimeError("RC13 overlay requires clean source")
    changes = {}
    def read(p):
        return changes.get(p, (root / p).read_text(encoding="utf-8"))
    def replace(p, old, new):
        s = read(p)
        if s.count(old) != 1:
            raise RuntimeError(f"RC13 anchor mismatch: {p}: {old[:100]}")
        changes[p] = s.replace(old, new)
    replace(RECIPE, "import shlex\n", "import shlex\nimport hashlib\nimport json\nimport shutil\nimport stat\nimport subprocess\nimport sys\nimport tempfile\nfrom pathlib import Path\n")
    replace(RECIPE, '    version = "1.5.0"\n', '    version = "1.5.0"\n    exports_sources = "vopren/*"\n')
    replace(RECIPE, "    def build(self):\n        with chdir(self, self.source_folder):\n",
            (HERE / "recipe-build.inc.py.txt").read_text(encoding="utf-8")
            + "\n    def build(self):\n        with chdir(self, self.source_folder):\n            if self._is_windows:\n                self._prepare_vopren_core()\n")
    replace(SERVICE, "#include <QNetworkInterface>\n", "#include <QNetworkInterface>\n#include <QJsonDocument>\n#include <QJsonObject>\n#include <QJsonArray>\n#include <QHostAddress>\n#include <vector>\n")
    replace(SERVICE, "    #include <ws2tcpip.h>\n", "    #include <ws2tcpip.h>\n    #include <iphlpapi.h>\n    #include <netioapi.h>\n")
    replace(SERVICE, "bool Xray::startXray(const QString &cfg)\n", (HERE / "service-preflight.inc.cpp").read_text(encoding="utf-8") + "\n\nbool Xray::startXray(const QString &cfg)\n")
    replace(HEADER, "#include <QString>\n", "#include <QString>\n#include <QJsonObject>\n")
    replace(HEADER, "    qint64 currentToken() const;\n", "    qint64 currentToken() const;\n    bool preflightDomainProfile(const QString &native, const QJsonObject &options) const;\n")
    replace(REP, "    SLOT(qint64 xrayCurrentToken());\n", "    SLOT(qint64 xrayCurrentToken());\n    SLOT(bool xrayPreflightDomainProfile(const QString &native, const QJsonObject &options));\n")
    replace(IPC_H, "    virtual qint64 xrayCurrentToken() override;\n", "    virtual qint64 xrayCurrentToken() override;\n    bool xrayPreflightDomainProfile(const QString &native, const QJsonObject &options) override;\n")
    replace(IPC, "qint64 IpcServer::xrayStartExclusive(const QString &cfg)\n", """bool IpcServer::xrayPreflightDomainProfile(const QString &native, const QJsonObject &options)
{
    return Xray::getInstance().preflightDomainProfile(native, options);
}

qint64 IpcServer::xrayStartExclusive(const QString &cfg)
""")
    # Compile private WFP guard with service source in the coordinated build.
    # The guard remains inactive until the complete owner/rollback path is wired.
    changes["service/server/voprenDomainWfp.h"] = (HERE / "voprenDomainWfp.h").read_text(encoding="utf-8")
    replace(SERVICE, "    #include <netioapi.h>\n", "    #include <netioapi.h>\n    #include \"voprenDomainWfp.h\"\n")
    # Compile the native lifecycle in the service and route only the explicitly
    # requested laboratory VLESS domain session through it.
    replace(SERVICE, "#include <QHostAddress>\n", "#include <QHostAddress>\n#include <QFileInfo>\n#include <QDir>\n#include <QProcess>\n#include <QThread>\n")
    replace(SERVICE, "    #include <netioapi.h>\n", "    #include <netioapi.h>\n    #include <aclapi.h>\n")
    replace(SERVICE, "bool Xray::startXray(const QString &cfg)\n",
            (HERE / "service-lifecycle.inc.cpp").read_text(encoding="utf-8") + "\n\nbool Xray::startXray(const QString &cfg)\n")
    replace(HEADER, "    qint64 currentToken() const;\n",
            "    qint64 currentToken() const;\n    bool nativeDomainActive() const;\n    qint64 startDomain(const QString &native, const QJsonObject &options);\n")
    replace(HEADER, "    bool stopXray();\n", "    bool stopXray();\n    bool stopDomain(bool releaseFence = true);\n    bool domainHealthy() const;\n")
    replace(SERVICE, "qint64 Xray::start(const QString &cfg, bool exclusive)\n{\n",
            "qint64 Xray::start(const QString &cfg, bool exclusive)\n{\n    if (nativeDomainActive())\n        return 0;\n")
    replace(SERVICE, "    m_ownerTimer.start();\n    return true;\n",
            "    if (nativeDomainActive() && !domainHealthy()) {\n        stopDomain();\n        return false;\n    }\n    m_ownerTimer.start();\n    return true;\n")
    replace(SERVICE, '    m_currentToken = 0;\n    m_exclusive = false;\n    m_ownerTimer.stop();\n    return stopXray();\n}\n\nbool Xray::stopAny()',
            '    if (nativeDomainActive())\n        return stopDomain();\n    m_currentToken = 0;\n    m_exclusive = false;\n    m_ownerTimer.stop();\n    return stopXray();\n}\n\nbool Xray::stopAny()')
    replace(SERVICE, "bool Xray::stopAny()\n{\n", "bool Xray::stopAny()\n{\n    if (nativeDomainActive())\n        return stopDomain();\n")
    replace(REP, "    SLOT(bool xrayPreflightDomainProfile(const QString &native, const QJsonObject &options));\n",
            "    SLOT(bool xrayPreflightDomainProfile(const QString &native, const QJsonObject &options));\n    SLOT(qint64 xrayStartDomainOwned(const QString &native, const QJsonObject &options));\n")
    replace(IPC_H, "    bool xrayPreflightDomainProfile(const QString &native, const QJsonObject &options) override;\n",
            "    bool xrayPreflightDomainProfile(const QString &native, const QJsonObject &options) override;\n    qint64 xrayStartDomainOwned(const QString &native, const QJsonObject &options) override;\n")
    replace(IPC, "qint64 IpcServer::xrayStartExclusive(const QString &cfg)\n",
            "qint64 IpcServer::xrayStartDomainOwned(const QString &native, const QJsonObject &options)\n{\n    return Xray::getInstance().startDomain(native, options);\n}\n\nqint64 IpcServer::xrayStartExclusive(const QString &cfg)\n")
    # A lost owner is not an explicit disconnect; keep the durable fence.
    replace(SERVICE, "        stopAny();\n    });", "        if (nativeDomainActive()) {\n            stopDomain(false);\n            return;\n        }\n        stopAny();\n    });")
    # Reject legacy network mutations while native mode owns the service.
    for signature, retval in (
        ("int IpcServer::routeAddList(const QString &gw, const QStringList &ips)", "0"),
        ("bool IpcServer::routeDeleteList(const QString &gw, const QStringList &ips)", "false"),
        ("bool IpcServer::clearSavedRoutes()", "false"),
        ("void IpcServer::resetIpStack()", ""),
        ("bool IpcServer::createTun(const QString &dev, const QString &subnet)", "false"),
        ("bool IpcServer::deleteTun(const QString &dev)", "false"),
        ("bool IpcServer::updateResolvers(const QString &ifname, const QList<QHostAddress> &resolvers)", "false"),
        ("bool IpcServer::restoreResolvers()", "false"),
        ("bool IpcServer::StartRoutingIpv6()", "false"),
        ("bool IpcServer::StopRoutingIpv6()", "false"),
        ("bool IpcServer::disableKillSwitch()", "false"),
        ("bool IpcServer::enableKillSwitch(const QJsonObject &configStr, int vpnAdapterIndex)", "false"),
        ("bool IpcServer::enablePeerTraffic(const QJsonObject &configStr)", "false"),
        ("bool IpcServer::refreshKillSwitch(bool enabled)", "false"),
        ("bool IpcServer::resetKillSwitchAllowedRange(QStringList ranges)", "false"),
        ("bool IpcServer::addKillSwitchAllowedRange(QStringList ranges)", "false"),
    ):
        replace(IPC, signature + "\n{\n", signature + "\n{\n    if (Xray::getInstance().nativeDomainActive())\n        return" + (" " + retval if retval else "") + ";\n")
    # Client protocol selection and owner heartbeat, no extra SOCKS/TUN process.
    X = "client/core/protocols/xrayProtocol.cpp"
    XH = "client/core/protocols/xrayProtocol.h"
    V = "client/vpnConnection.cpp"
    replace(XH, "#include <QList>\n", "#include <QList>\n#include <QTimer>\n")
    replace(XH, "    qint64 m_xrayToken = 0;\n", "    qint64 m_xrayToken = 0;\n    QTimer m_nativeDomainTimer;\n")
    replace(X, "    xrayConfigStr = amnezia::sanitizeNativeConfig(xrayConfigStr);\n",
            "    xrayConfigStr = amnezia::sanitizeNativeConfig(xrayConfigStr);\n" + (HERE / "client-start.inc.cpp").read_text(encoding="utf-8"))
    replace(X, '    qDebug() << "XrayProtocol::stop()";\n',
            '    qDebug() << "XrayProtocol::stop()";\n' + (HERE / "client-stop.inc.cpp").read_text(encoding="utf-8"))
    replace(V, "        supported = ContainerUtils::isAwgContainer(container) || container == DockerContainer::WireGuard;",
            "        supported = ContainerUtils::isAwgContainer(container) || container == DockerContainer::WireGuard\n            || (container == DockerContainer::Xray && m_appSettingsRepository->routeMode() == RouteMode::VpnAllExceptSites);")
    replace(V, "    m_vpnConfiguration.insert(configKey::domainRoutingEnabled, useDomainRouting);",
            (HERE / "client-options.inc.cpp").read_text(encoding="utf-8") + "\n    m_vpnConfiguration.insert(configKey::domainRoutingEnabled, useDomainRouting);")
    replace(V, "    m_vpnConfiguration.insert(configKey::splitTunnelType, routeMode);",
            "    if (m_vpnConfiguration.value(\"voprenNativeDomain\").toBool()) {\n        routeMode = RouteMode::VpnAllSites;\n        sitesJsonArray = QJsonArray();\n    }\n    m_vpnConfiguration.insert(configKey::splitTunnelType, routeMode);")
    replace(V, "            case Vpn::ConnectionState::Connected: {\n                iface->resetIpStack();",
            "            case Vpn::ConnectionState::Connected: {\n                if (m_vpnConfiguration.value(\"voprenNativeDomain\").toBool())\n                    break;\n                iface->resetIpStack();")
    replace(V, "            case Vpn::ConnectionState::Error: {\n                auto flushDns = iface->flushDns();",
            "            case Vpn::ConnectionState::Error: {\n                if (m_vpnConfiguration.value(\"voprenNativeDomain\").toBool())\n                    break;\n                auto flushDns = iface->flushDns();")
    replace(V, "    return epoch == m_legacyRouteEpoch && !m_vpnProtocol.isNull()",
            "    return !m_vpnConfiguration.value(\"voprenNativeDomain\").toBool()\n        && epoch == m_legacyRouteEpoch && !m_vpnProtocol.isNull()")
    replace(V, "void VpnConnection::addSitesRoutes(const QString &gw, amnezia::RouteMode mode)\n{\n#ifdef AMNEZIA_DESKTOP\n",
            "void VpnConnection::addSitesRoutes(const QString &gw, amnezia::RouteMode mode)\n{\n#ifdef AMNEZIA_DESKTOP\n    if (m_vpnConfiguration.value(\"voprenNativeDomain\").toBool())\n        return;\n")
    replace(V, "void VpnConnection::onKillSwitchModeChanged(bool enabled)\n{\n#ifdef AMNEZIA_DESKTOP\n",
            "void VpnConnection::onKillSwitchModeChanged(bool enabled)\n{\n#ifdef AMNEZIA_DESKTOP\n    if (m_vpnConfiguration.value(\"voprenNativeDomain\").toBool())\n        return;\n")
    replace(V, '    qDebug() << "Reconnect triggered. Reconnecting to the server";',
            '    // Native session heartbeat validates changes without opening a direct gap.\n    // Automatic replacement remains blocked until atomic reconnect is proven.\n    if (m_vpnConfiguration.value("voprenNativeDomain").toBool())\n        return;\n    qDebug() << "Reconnect triggered. Reconnecting to the server";')
    replace("service/server/CMakeLists.txt", "        Advapi32\n", "        Advapi32\n        Fwpuclnt\n")
    # The ownership regression target also compiles the real service xray.cpp.
    # Keep its Windows SDK imports in sync with the actual service target.
    replace("client/tests/domainRouting/CMakeLists.txt",
            "target_link_libraries(test_domain_routing_ownership PRIVATE Qt6::Network Qt6::Core5Compat Qt6::Test ${_domain_test_xray} ws2_32)",
            "target_link_libraries(test_domain_routing_ownership PRIVATE Qt6::Network Qt6::Core5Compat Qt6::Test ${_domain_test_xray} ws2_32 iphlpapi Fwpuclnt Advapi32)")
    p = "client/ui/qml/Pages2/PageSettingsAbout.qml"
    if read(p).count("VoPreN 1.0.0 RC12") != 2:
        raise RuntimeError("RC13 About version anchor")
    changes[p] = read(p).replace("VoPreN 1.0.0 RC12", "VoPreN 1.0.0 RC14")
    replace("deploy/installer/qif/controlscript.js", "RC12 - TEST VM ONLY", "RC14 - TEST VM ONLY")
    # Harden the actual AWG/WG domain overlay, not just the VLESS profile.
    # Retain upstream SOCKS/test path and application rule semantics.
    D = "client/core/utils/domainRouting.cpp"
    DP = "client/core/protocols/domainRoutingProtocol.cpp"
    # IP Helper's Vista+ declarations depend on Winsock address types.
    # Include ws2tcpip before iphlpapi/netioapi (same order as service).
    replace(DP, "#include <iphlpapi.h>\n#include <ws2tcpip.h>\n",
            "#include <ws2tcpip.h>\n#include <iphlpapi.h>\n#include <netioapi.h>\n")
    DT = "client/tests/domainRouting/testDomainRouting.cpp"
    # Xray opens SOCKS and DNS inbounds on both TCP and UDP. Reserving only
    # TCP can select a Windows excluded UDP port (WSA error 10013). Hold both
    # transports until the Xray instance takes ownership of the selected port.
    replace(DT, """    QTcpServer reserveSocks;
    QVERIFY(reserveSocks.listen(QHostAddress::LocalHost, 0));
    QTcpServer reserveDns;
    QVERIFY(reserveDns.listen(QHostAddress::LocalHost, 0));""",
            """    auto reserveTcpUdpPort = [](QTcpServer &tcp, QUdpSocket &udp) {
        for (int attempt = 0; attempt < 64; ++attempt) {
            tcp.close();
            udp.close();
            if (!tcp.listen(QHostAddress::LocalHost, 0)) {
                continue;
            }
            if (udp.bind(QHostAddress::LocalHost, tcp.serverPort())) {
                return true;
            }
        }
        tcp.close();
        udp.close();
        return false;
    };
    QTcpServer reserveSocks;
    QUdpSocket reserveSocksUdp;
    QVERIFY2(reserveTcpUdpPort(reserveSocks, reserveSocksUdp),
             "Unable to reserve a TCP+UDP SOCKS port");
    QTcpServer reserveDns;
    QUdpSocket reserveDnsUdp;
    QVERIFY2(reserveTcpUdpPort(reserveDns, reserveDnsUdp),
             "Unable to reserve a TCP+UDP DNS port");""")
    replace(DT, """    reserveSocks.close();
    reserveDns.close();""",
            """    reserveSocks.close();
    reserveSocksUdp.close();
    reserveDns.close();
    reserveDnsUdp.close();""")
    replace(D, '        const QJsonObject sniffing = result.value("inbounds").toArray().first().toObject().value("sniffing").toObject();',
            '''        QJsonObject sniffing = result.value("inbounds").toArray().first().toObject().value("sniffing").toObject();
        // Native packet ingress trusts FakeDNS mappings, not an arbitrary HTTP
        // Host, TLS SNI or QUIC payload on a connection to an unrelated IP.
        sniffing.insert("metadataOnly", true);
        sniffing.insert("destOverride", QJsonArray{"fakedns"});
        QJsonObject dns = result.value("dns").toObject();
        QJsonArray nativeServers = dns.value("servers").toArray();
        for (qsizetype i = 1; i < nativeServers.size(); ++i) {
            QJsonObject server = nativeServers.at(i).toObject();
            // Match all domains explicitly on the default path. Never let a
            // failed selected-path DNS query fall back to another path.
            if (server.value("tag").toString() == defaultTag + QStringLiteral("-dns")) {
                server.insert("domains", QJsonArray{"regexp:^.+$"});
                server.insert("skipFallback", true);
                server.insert("finalQuery", i == nativeServers.size() - 1);
            }
            nativeServers.replace(i, server);
        }
        dns.insert("servers", nativeServers);
        dns.insert("disableFallbackIfMatch", true);
        result.insert("dns", dns);
        // Non-address DNS questions return empty rather than exposing a
        // separate raw DNS path. Keep selected DNS and app rules intact.
        QJsonArray outbounds = result.value("outbounds").toArray();
        QJsonObject dnsOutbound = outbounds.last().toObject();
        dnsOutbound.remove("proxySettings");
        dnsOutbound.insert("settings", QJsonObject{
            {"rules", QJsonArray{QJsonObject{{"action","hijack"},{"qType","1,28"}},
                                  QJsonObject{{"action","return"},{"rCode",0}}}}
        });
        outbounds.replace(outbounds.size()-1, dnsOutbound);
        result.insert("outbounds", outbounds);
        // Unknown synthetic addresses must not accidentally match a managed
        // IP range or the direct default path. Known mappings are converted
        // to domain destinations by the core before this IP condition.
        QJsonObject routingConfig = result.value("routing").toObject();
        QJsonArray nativeRules = routingConfig.value("rules").toArray();
        qsizetype guardPosition = nativeRules.size();
        for (qsizetype i = 5; i < nativeRules.size(); ++i) {
            const auto rule = nativeRules.at(i).toObject();
            if (rule.contains("ip") || (rule.contains("network") && !rule.contains("domain") && !rule.contains("process"))) {
                guardPosition = i;
                break;
            }
        }
        nativeRules.insert(guardPosition, QJsonObject{{"type","field"},
            {"inboundTag",QJsonArray{"tun-in"}},{"ip",QJsonArray{"198.18.0.0/15"}},
            {"outboundTag","blocked"}});
        routingConfig.insert("rules", nativeRules);
        result.insert("routing", routingConfig);''')
    # Do not use an arbitrary first IPv4 address: get the source chosen
    # by Windows for the VPN peer before creating the native WG tunnel.
    replace(DP, '    const int index = NetworkUtilities::AdapterIndexTo(endpoint);\n    const QNetworkInterface direct = QNetworkInterface::interfaceFromIndex(index);',
            '''    SOCKADDR_INET dest = {}, source = {};
    dest.Ipv4.sin_family = AF_INET;
    dest.Ipv4.sin_addr.s_addr = htonl(endpoint.toIPv4Address());
    MIB_IPFORWARD_ROW2 peerRoute = {};
    if (GetBestRoute2(nullptr, 0, nullptr, &dest, 0, &peerRoute, &source) != NO_ERROR
        || !peerRoute.InterfaceIndex || source.si_family != AF_INET) {
        return ErrorCode::DomainRoutingConfigInvalid;
    }
    MIB_IF_ROW2 row = {};
    row.InterfaceLuid = peerRoute.InterfaceLuid;
    if (GetIfEntry2(&row) != NO_ERROR || row.OperStatus != IfOperStatusUp
        || !row.InterfaceAndOperStatusFlags.HardwareInterface
        || (row.Type != IF_TYPE_ETHERNET_CSMACD && row.Type != IF_TYPE_IEEE80211)) {
        return ErrorCode::DomainRoutingConfigInvalid;
    }
    const int index = int(peerRoute.InterfaceIndex);
    const QHostAddress selectedSource(ntohl(source.Ipv4.sin_addr.s_addr));
    const QNetworkInterface direct = QNetworkInterface::interfaceFromIndex(index);''')
    replace(DP, '        if (entry.ip().protocol() == QAbstractSocket::IPv4Protocol && !entry.ip().isLinkLocal()) {',
            '        if (entry.ip() == selectedSource && !entry.ip().isLinkLocal() && !entry.ip().isLoopback()) {')
    replace(DP, '    m_options.direct.dnsServers = interfaceDns(index);',
            '''    m_options.direct.dnsServers = interfaceDns(index);
    if (m_options.direct.sourceAddress.isEmpty() || m_options.direct.dnsServers.isEmpty())
        return ErrorCode::DomainRoutingConfigInvalid;''')
    replace(DP, '    const bool running = IpcClient::withInterface(',
            '''    bool tunnelAvailable = false;
    for (const auto &network : QNetworkInterface::allInterfaces()) {
        if (network.humanReadableName() != m_options.tunnel.interfaceName
            || !network.flags().testFlag(QNetworkInterface::IsUp))
            continue;
        for (const auto &entry : network.addressEntries())
            tunnelAvailable = tunnelAvailable || entry.ip().toString() == m_options.tunnel.sourceAddress;
    }
    if (!tunnelAvailable) {
        fail(ErrorCode::DomainRoutingConfigInvalid);
        return;
    }
    const bool running = IpcClient::withInterface(''')
    # Native WG overlay must not inherit the global physical-interface
    # callback; both explicit per-outbound bindings remain authoritative.
    replace(SERVICE, '    if (!startXray(cfg)) {', '    if (!startXray(cfg, exclusive)) {')
    replace(HEADER, '    bool startXray(const QString& cfg);', '    bool startXray(const QString& cfg, bool exclusive);')
    replace(SERVICE, 'bool Xray::startXray(const QString &cfg)\n', 'bool Xray::startXray(const QString &cfg, bool exclusive)\n')
    replace(SERVICE, '    if (auto err = amnezia_xray_setsockcallback(ctxSockCallback, this); err != nullptr) {',
            '''    bool explicitPaths = false;
#ifdef Q_OS_WIN
    if (exclusive) {
        const auto config = QJsonDocument::fromJson(cfg.toUtf8()).object();
        const auto inbounds = config.value("inbounds").toArray();
        if (inbounds.size() == 1) {
            const auto in = inbounds.first().toObject();
            explicitPaths = in.value("protocol").toString() == "tun"
                && in.value("settings").toObject().value("name").toString() == "AmneziaDomains";
        }
    }
#else
    Q_UNUSED(exclusive)
#endif
    if (auto err = amnezia_xray_setsockcallback(explicitPaths ? nullptr : ctxSockCallback,
                                               explicitPaths ? nullptr : this); err != nullptr) {''')
    # Actual native configuration preflight tests remain in the existing
    # DomainRoutingTest, including the original twelve live SOCKS cases.
    replace(DT, '    QCOMPARE(inbounds.first().toObject().value("protocol").toString(), QStringLiteral("tun"));',
            '''    QCOMPARE(inbounds.first().toObject().value("protocol").toString(), QStringLiteral("tun"));
    const auto sniff = inbounds.first().toObject().value("sniffing").toObject();
    QVERIFY(sniff.value("metadataOnly").toBool());
    QCOMPARE(sniff.value("destOverride").toArray(), QJsonArray{"fakedns"});
    const auto nativeDns = config.value("dns").toObject();
    QVERIFY(nativeDns.value("disableFallbackIfMatch").toBool());
    QVERIFY(nativeDns.value("servers").toArray().last().toObject().value("finalQuery").toBool());
    const auto rules = config.value("routing").toObject().value("rules").toArray();
    bool syntheticGuard = false;
    for (const auto &value : rules) {
        const auto rule = value.toObject();
        syntheticGuard = syntheticGuard || (rule.value("outboundTag").toString() == "blocked"
            && rule.value("ip").toArray().contains("198.18.0.0/15"));
    }
    QVERIFY(syntheticGuard);''')

    # The tunnel DLL owns its SCM lifecycle and returns when it stops.
    # Never fall through to the normal privileged IPC server or Qt event
    # loop in the tunnel-only process, including on activation failure.
    replace("service/server/main.cpp",
            """            WindowsDaemonTunnel *daemon = new WindowsDaemonTunnel();
            daemon->run(tokens);""",
            """            WindowsDaemonTunnel daemon;
            return daemon.run(tokens);""")
    # Payload is copied into exported recipe sources so package recipe revision
    # and existing Conan cache key change with its actual contents.
    sources = {
        "patch-explicit-binding.py": "stage32/patch-explicit-binding.py",
        "patch-stable-fakedns.py": "stage32/patch-stable-fakedns.py",
        "patch-strict-fakedns.py": "stage32/patch-strict-fakedns.py",
        "stable-fakedns.go": "stage32/stable-fakedns.go",
        "stable-owner-windows.go": "stage32/stable-owner-windows.go",
        "stable-owner-other.go": "stage32/stable-owner-other.go",
        "domain-profile-export.go": "stage32/domain-profile-export.go",
        "compiler.go": "stage32/runtime/profile/compiler.go",
        "patch-callback-lifecycle.py": "stage33/patch-callback-lifecycle.py",
    }
    for name, source in sources.items():
        target = "recipes/amnezia-xray-bindings/vopren/" + name
        if (root / target).exists():
            raise RuntimeError("Unexpected existing RC13 payload")
        changes[target] = (REPO / source).read_text(encoding="utf-8")
    for p, s in changes.items():
        dest = root / p
        dest.parent.mkdir(parents=True, exist_ok=True)
        dest.write_bytes(s.encode("utf-8"))
    git("add", "--", *sorted(changes))
    git("diff", "--cached", "--check")
    git("-c", "user.name=VoPreN integration", "-c", "user.email=integration@example.invalid",
        "commit", "-m", "RC14: durable WFP native session and RC13 native Xray integration")
    print("RC13 integrated source prepared; native mode lab gated")

if __name__ == "__main__":
    integrate(Path(sys.argv[1]).resolve())
