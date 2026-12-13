"""RC16: explicit unsupported-mode errors and bounded AWG path readiness.
Preserve RC15's disabled native VLESS service and ordinary protocols.
"""
from pathlib import Path
import subprocess
import sys
import xml.etree.ElementTree as ET

def integrate(root):
    def git(*args):
        return subprocess.check_output(["git", *args], cwd=root, text=True).strip()
    if git("status", "--porcelain"):
        raise RuntimeError("RC16 requires clean RC15 source")
    changes = {}
    def read(p):
        return changes.get(p, (root / p).read_text(encoding="utf-8"))
    def rep(p, old, new, count=1):
        s = read(p)
        if s.count(old) != count:
            raise RuntimeError("RC16 anchor mismatch: " + p + ": " + old[:110])
        changes[p] = s.replace(old, new)
    v = "client/vpnConnection.cpp"
    vh = "client/vpnConnection.h"

    # Do not advertise the native VLESS path that RC15 intentionally disables.
    # Reject incompatible domain policy before constructing/starting a protocol.
    rep(v, """        supported = ContainerUtils::isAwgContainer(container) || container == DockerContainer::WireGuard
            || (container == DockerContainer::Xray && m_appSettingsRepository->routeMode() == RouteMode::VpnAllExceptSites);""",
        "        supported = ContainerUtils::isAwgContainer(container) || container == DockerContainer::WireGuard;")
    rep(vh, "   Vpn::ConnectionState m_connectionState;",
        "   Vpn::ConnectionState m_connectionState;\n   ErrorCode m_startError = ErrorCode::NoError;")
    rep(v, """    if (m_vpnProtocol.isNull()) {
        return ErrorCode::InternalError;
    }

    return m_vpnProtocol.data()->lastError();""", """    if (m_startError != ErrorCode::NoError)
        return m_startError;
    if (m_vpnProtocol.isNull())
        return ErrorCode::InternalError;
    const ErrorCode error = m_vpnProtocol.data()->lastError();
    return error == ErrorCode::NoError && m_connectionState == Vpn::ConnectionState::Error
        ? ErrorCode::UnknownError : error;""")
    rep(v, """void VpnConnection::connectToVpn(const QString &serverId, DockerContainer container, const QJsonObject &vpnConfiguration)
{
""", """void VpnConnection::connectToVpn(const QString &serverId, DockerContainer container, const QJsonObject &vpnConfiguration)
{
    m_startError = ErrorCode::NoError;
""")
    rep(v, """        if ((hasWildcard && (!enabled || !supported)) || (enabled && hasDomain && !supported)) {
            setConnectionState(Vpn::ConnectionState::Error);""",
        """        if ((hasWildcard && (!enabled || !supported)) || (enabled && hasDomain && !supported)) {
            m_startError = ErrorCode::DomainRoutingUnavailable;
            setConnectionState(Vpn::ConnectionState::Error);""")
    rep(v, """    if (ErrorCode err = m_vpnProtocol->start(); err != ErrorCode::NoError) {
        setConnectionState(Vpn::ConnectionState::Error);
        emit vpnProtocolError(err);
    }""", """    if (ErrorCode err = m_vpnProtocol->start(); err != ErrorCode::NoError) {
        m_startError = err;
        setConnectionState(Vpn::ConnectionState::Error);
        emit vpnProtocolError(err);
    }""", count=2)
    rep(v, "    qDebug() << \"Reconnect triggered. Reconnecting to the server\";",
        "    m_startError = ErrorCode::NoError;\n    qDebug() << \"Reconnect triggered. Reconnecting to the server\";")
    rep(v, """void VpnConnection::setConnectionState(Vpn::ConnectionState state) {
    onConnectionStateChanged(state);""", """void VpnConnection::setConnectionState(Vpn::ConnectionState state) {
    if (state == Vpn::ConnectionState::Connected)
        m_startError = ErrorCode::NoError;
    onConnectionStateChanged(state);""")
    # UI must never show success as a failure notification, including older
    # asynchronous Unknown/Error state callbacks.
    ui = "client/ui/controllers/connectionUiController.cpp"
    rep(ui, "        emit connectionErrorOccurred(getLastConnectionError());",
        """        const auto error = getLastConnectionError();
        if (error != ErrorCode::NoError)
            emit connectionErrorOccurred(error);""", count=2)

    d = "client/core/protocols/domainRoutingProtocol.cpp"
    rep(d, "#include <QDir>\n", "#include <QDir>\n#include <QElapsedTimer>\n#include <QThread>\n")
    # This is read-only preparation, not a fallback to an unverified network
    # path. A previous tunnel's asynchronous teardown may still own routing.
    # Bound the retry to four seconds; do not retry invalid profile contents.
    rep(d, """    MIB_IPFORWARD_ROW2 peerRoute = {};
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
    const int index = int(peerRoute.InterfaceIndex);""", """    MIB_IPFORWARD_ROW2 peerRoute = {};
    bool ready = false, overlayPresent = false;
    QElapsedTimer deadline;
    deadline.start();
    do {
        peerRoute = {};
        source = {};
        overlayPresent = false;
        for (const auto &network : QNetworkInterface::allInterfaces())
            if (network.humanReadableName() == domainTunName)
                overlayPresent = true;
        if (!overlayPresent &&
            GetBestRoute2(nullptr, 0, nullptr, &dest, 0, &peerRoute, &source) == NO_ERROR
            && peerRoute.InterfaceIndex && source.si_family == AF_INET) {
            MIB_IF_ROW2 row = {};
            row.InterfaceLuid = peerRoute.InterfaceLuid;
            const auto direct = QNetworkInterface::interfaceFromIndex(int(peerRoute.InterfaceIndex));
            const QHostAddress selected(ntohl(source.Ipv4.sin_addr.s_addr));
            bool sourcePresent = false;
            for (const auto &entry : direct.addressEntries())
                sourcePresent = sourcePresent || entry.ip() == selected;
            ready = GetIfEntry2(&row) == NO_ERROR && row.OperStatus == IfOperStatusUp
                && row.InterfaceAndOperStatusFlags.HardwareInterface
                && (row.Type == IF_TYPE_ETHERNET_CSMACD || row.Type == IF_TYPE_IEEE80211)
                && direct.isValid() && sourcePresent && !interfaceDns(int(peerRoute.InterfaceIndex)).isEmpty();
        }
        if (ready || deadline.elapsed() >= 4000)
            break;
        QThread::msleep(200);
    } while (true);
    if (!ready) {
        qWarning() << "VoPreN domain preparation: physical path not ready after bounded retry; overlay present=" << overlayPresent;
        return overlayPresent ? ErrorCode::DomainRoutingEngineBusy : ErrorCode::DomainRoutingConfigInvalid;
    }
    qDebug() << "VoPreN domain preparation: physical path ready in ms" << deadline.elapsed();
    const int index = int(peerRoute.InterfaceIndex);""")
    # Add non-secret error-stage labels to distinguish invalid config from
    # delayed physical path, tunnel address, engine or handshake failures.
    rep(d, """    if (endpoint.protocol() != QAbstractSocket::IPv4Protocol) {
        return ErrorCode::DomainRoutingConfigInvalid;""", """    if (endpoint.protocol() != QAbstractSocket::IPv4Protocol) {
        qWarning() << "VoPreN domain preparation: endpoint has no IPv4 address";
        return ErrorCode::DomainRoutingConfigInvalid;""")
    rep(d, """    if (!validMtu || mtu < 576 || mtu > 65535) {
        return ErrorCode::DomainRoutingConfigInvalid;""", """    if (!validMtu || mtu < 576 || mtu > 65535) {
        qWarning() << "VoPreN domain preparation: invalid MTU";
        return ErrorCode::DomainRoutingConfigInvalid;""")
    rep(d, """    if (!tunnelAvailable) {
        fail(ErrorCode::DomainRoutingConfigInvalid);""", """    if (!tunnelAvailable) {
        qWarning() << "VoPreN domain activation: tunnel address not available";
        fail(ErrorCode::DomainRoutingConfigInvalid);""")
    # The earlier checkTunnel search may find the newly assigned address
    # before Windows marks the interface up; wait within the existing timeout.
    rep(d, """        if (candidate.humanReadableName() != m_options.tunnel.interfaceName) {""",
        """        if (candidate.humanReadableName() != m_options.tunnel.interfaceName
            || !candidate.flags().testFlag(QNetworkInterface::IsUp)) {""")
    rep(d, """    if (!pathAvailable) {
        fail(ErrorCode::DomainRoutingConfigInvalid);""", """    if (!pathAvailable) {
        qWarning() << "VoPreN domain heartbeat: physical source or DNS changed";
        fail(ErrorCode::DomainRoutingConfigInvalid);""")

    es = "client/core/utils/errorStrings.cpp"
    unavailable = "Dynamic domains and wildcard rules require AmneziaWG or WireGuard on Windows. For VLESS, disable dynamic domains and remove wildcard rules from the active list, or turn off site split tunneling. No settings were changed."
    invalid = "Cannot prepare domain routing. Check the IPv4 tunnel address, endpoint, MTU, DNS and physical network. If you just disconnected another VPN protocol, try again after its network adapter is released."
    busy = "The previous domain-routing connection or local traffic engine is still active. Wait for disconnect to finish and retry. No other connection was stopped."
    rep(es, """QObject::tr("Enable dynamic domains for wildcard rules. Dynamic domains require WireGuard or "
                                   "AmneziaWG on Windows.")""", 'QObject::tr("' + unavailable + '")')
    rep(es, """QObject::tr("Cannot prepare domain routing. Check the IPv4 tunnel address, endpoint, MTU and "
                                   "DNS settings, and the physical network connection.")""", 'QObject::tr("' + invalid + '")')
    rep(es, """QObject::tr("The local traffic engine or domain-routing interface is already in use. Stop the "
                                  "local proxy or the other domain-routing connection before reconnecting.")""", 'QObject::tr("' + busy + '")')
    ts = "client/translations/amneziavpn_ru_RU.ts"
    tree = ET.fromstring(read(ts))
    translations = {
        "QObject": {
            unavailable: "Динамические домены и маски поддерживаются только в AmneziaWG и WireGuard под Windows. Для VLESS отключите динамические домены и уберите маски из действующего списка либо отключите раздельное туннелирование сайтов. Настройки не изменены.",
            invalid: "Не удалось подготовить доменную маршрутизацию. Проверьте IPv4-адрес туннеля, сервер, MTU, DNS и физическое подключение. Если только что отключён другой протокол VPN, повторите подключение после освобождения его адаптера.",
            busy: "Предыдущее доменное подключение или локальный сетевой обработчик ещё работает. Дождитесь отключения и повторите попытку. Другие подключения не остановлены.",
        },
        "PageSettingsSplitTunneling": {
            "WireGuard / AmneziaWG on Windows. Applies after reconnecting.": "WireGuard / AmneziaWG под Windows. Применяется после переподключения.",
            "Dynamic domains are unavailable for VLESS. Turn off site split tunneling or disable dynamic domains and use a list without wildcard rules before connecting with VLESS.": "Динамические домены недоступны для VLESS. Перед подключением VLESS отключите раздельное туннелирование сайтов либо отключите динамический режим и используйте список без масок.",
        }
    }
    q = "client/ui/qml/Pages2/PageSettingsSplitTunneling.qml"
    rep(q, """                subtitle: qsTr("WireGuard / AmneziaWG on Windows. Applies after reconnecting.")""",
        """                subtitle: qsTr("Dynamic domains are unavailable for VLESS. Turn off site split tunneling or disable dynamic domains and use a list without wildcard rules before connecting with VLESS.")""")
    for ctx, entries in translations.items():
        node = next((n for n in tree.findall("context") if n.findtext("name") == ctx), None)
        if node is None:
            node = ET.SubElement(tree, "context")
            ET.SubElement(node, "name").text = ctx
        for source, dest in entries.items():
            msg = next((n for n in node.findall("message") if n.findtext("source") == source), None)
            if msg is None:
                msg = ET.SubElement(node, "message")
                ET.SubElement(msg, "source").text = source
            tr = msg.find("translation")
            if tr is None:
                tr = ET.SubElement(msg, "translation")
            tr.attrib.pop("type", None)
            tr.text = dest
    ET.indent(tree, space="    ")
    changes[ts] = '<?xml version="1.0" encoding="utf-8"?>\n<!DOCTYPE TS>\n' + ET.tostring(tree, encoding="unicode") + "\n"

    rep("client/ui/qml/Pages2/PageSettingsAbout.qml", "VoPreN 1.0.0 RC15 Pilot", "VoPreN 1.0.0 RC16 Pilot", count=2)
    rep("deploy/installer/qif/controlscript.js", "RC15 - CONTROLLED PILOT", "RC16 - CONTROLLED PILOT")
    for p, data in changes.items():
        (root / p).write_bytes(data.encode("utf-8"))
    git("add", "--", *sorted(changes))
    git("diff", "--cached", "--check")
    git("-c", "user.name=VoPreN integration", "-c", "user.email=integration@example.invalid",
        "commit", "-m", "RC16: correct start errors, reject unavailable VLESS domain mode early, wait for physical path")
    if git("status", "--porcelain"):
        raise RuntimeError("RC16 source not clean")

if __name__ == "__main__":
    integrate(Path(sys.argv[1]).resolve())
