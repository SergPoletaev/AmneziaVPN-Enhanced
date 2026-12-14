"""Post-RC17 disconnect UI state: wait for cleanup and observed adapter readiness.

No new privileged calls, route changes, firewall changes or forced service stops.
"""
from pathlib import Path
import subprocess
import sys

def integrate(root):
    def git(*args):
        return subprocess.check_output(["git",*args],cwd=root,text=True).strip()
    if git("status","--porcelain"):
        raise RuntimeError("disconnect state patch requires clean source")
    changes={}
    def rep(p,a,b):
        s=changes.get(p,(root/p).read_text(encoding="utf-8"))
        if s.count(a)!=1:
            raise RuntimeError(f"disconnect state anchor mismatch: {p}: {a[:100]}")
        changes[p]=s.replace(a,b)
    v="client/vpnConnection.cpp"
    vh="client/vpnConnection.h"
    rep(v,"#include <QHostInfo>\n","#include <QHostInfo>\n#include <QHostAddress>\n#include <QNetworkInterface>\n#include <QElapsedTimer>\n")
    rep(vh,"   ErrorCode m_startError = ErrorCode::NoError;","""   ErrorCode m_startError = ErrorCode::NoError;
#ifdef Q_OS_WIN
   bool m_disconnectSettling = false;
   bool m_disconnectStopFailed = false;
   bool m_disconnectRecoveryRequired = false;
   int m_disconnectReadySamples = 0;
   QString m_disconnectPeer;
   QElapsedTimer m_disconnectDeadline;
   bool disconnectPathReady() const;
   void pollDisconnectReady();
#endif""")
    rep(vh,"#include <QTimer>","#include <QTimer>\n#include <QElapsedTimer>")
    rep(v,"""    m_startError = ErrorCode::NoError;
    if (!m_appSettingsRepository || !m_serversRepository)""","""#ifdef Q_OS_WIN
    // Ignore queued connect requests while an explicit stop is in flight.
    if (m_disconnectSettling) return;
    if (m_disconnectRecoveryRequired && !disconnectPathReady()) {
        m_startError = ErrorCode::DomainRoutingEngineBusy;
        m_connectionState = Vpn::ConnectionState::Error;
        emit connectionStateChanged(m_connectionState);
        emit vpnProtocolError(m_startError);
        return;
    }
    m_disconnectRecoveryRequired = false;
#endif
    m_startError = ErrorCode::NoError;
    if (!m_appSettingsRepository || !m_serversRepository)""")
    rep(v,"""void VpnConnection::disconnectFromVpn()
{
#ifdef AMNEZIA_DESKTOP""","""#ifdef Q_OS_WIN
bool VpnConnection::disconnectPathReady() const
{
    // The prior protocol's adapters must actually have disappeared.
    // Read-only inspection: no changes to system routing or DNS.
    for (const auto &network : QNetworkInterface::allInterfaces()) {
        const auto name = network.humanReadableName();
        if (name.compare(QStringLiteral("AmneziaVPN"), Qt::CaseInsensitive) == 0
            || name.compare(QStringLiteral("AmneziaDomains"), Qt::CaseInsensitive) == 0
            || name.compare(QStringLiteral("tun2"), Qt::CaseInsensitive) == 0)
            return false;
    }
    const QHostAddress peer(m_disconnectPeer);
    if (peer.protocol() != QAbstractSocket::IPv4Protocol || peer.isLoopback())
        return true;
    const auto route = QNetworkInterface::interfaceFromIndex(NetworkUtilities::AdapterIndexTo(peer));
    return route.isValid() && route.flags().testFlag(QNetworkInterface::IsUp)
        && route.flags().testFlag(QNetworkInterface::IsRunning)
        && (route.type() == QNetworkInterface::Ethernet || route.type() == QNetworkInterface::Wifi);
}

void VpnConnection::pollDisconnectReady()
{
    if (!m_disconnectSettling) return;
    m_disconnectReadySamples = disconnectPathReady() ? m_disconnectReadySamples + 1 : 0;
    if (m_disconnectReadySamples >= 2 || m_disconnectDeadline.elapsed() >= 15000) {
        const bool ready = m_disconnectReadySamples >= 2;
        const bool ok = ready && !m_disconnectStopFailed;
        m_disconnectSettling = false;
        m_disconnectRecoveryRequired = !ready;
        m_startError = ok ? ErrorCode::NoError :
            (ready ? ErrorCode::AmneziaServiceConnectionFailed : ErrorCode::DomainRoutingEngineBusy);
        qInfo() << "VoPreN disconnect settlement: ready=" << ready
                << "stopAcknowledged=" << !m_disconnectStopFailed
                << "elapsed_ms=" << m_disconnectDeadline.elapsed();
        // Existing cleanup was already run after stop; don't run it twice.
        m_connectionState = ok ? Vpn::ConnectionState::Disconnected : Vpn::ConnectionState::Error;
        emit connectionStateChanged(m_connectionState);
        return;
    }
    QTimer::singleShot(150, this, &VpnConnection::pollDisconnectReady);
}
#endif

void VpnConnection::disconnectFromVpn()
{
#ifdef Q_OS_WIN
    if (m_disconnectSettling) return;
#endif
#ifdef AMNEZIA_DESKTOP""")
    rep(v,"""    setConnectionState(Vpn::ConnectionState::Disconnecting);

#ifdef Q_OS_ANDROID""","""#ifdef Q_OS_WIN
    // Keep Disconnecting through protocol stop, legacy DNS/route cleanup
    // and actual adapter settlement. Suppress intermediate protocol states.
    if (ContainerUtils::isAwgContainer(m_currentContainer)
        || m_currentContainer == DockerContainer::WireGuard
        || m_currentContainer == DockerContainer::Xray
        || m_currentContainer == DockerContainer::SSXray) {
        m_disconnectSettling = true;
        m_disconnectStopFailed = false;
        m_disconnectReadySamples = 0;
        m_disconnectPeer = m_remoteAddress;
        onConnectionStateChanged(Vpn::ConnectionState::Disconnecting);
        m_connectionState = Vpn::ConnectionState::Disconnecting;
        emit connectionStateChanged(m_connectionState);
        QTimer::singleShot(0, this, [this] {
            if (!m_disconnectSettling) return;
            if (m_vpnProtocol) {
                m_vpnProtocol->stop();
                if (m_vpnProtocol->connectionState() == Vpn::ConnectionState::Error)
                    m_disconnectStopFailed = true;
                disconnect(m_vpnProtocol.data(), nullptr, this, nullptr);
                m_vpnProtocol.reset();
            }
            onConnectionStateChanged(Vpn::ConnectionState::Disconnected);
            m_disconnectDeadline.start();
            pollDisconnectReady();
        });
        return;
    }
#endif
    setConnectionState(Vpn::ConnectionState::Disconnecting);

#ifdef Q_OS_ANDROID""")
    rep(v,"""void VpnConnection::setConnectionState(Vpn::ConnectionState state) {
    if (state == Vpn::ConnectionState::Connected)""","""void VpnConnection::setConnectionState(Vpn::ConnectionState state) {
#ifdef Q_OS_WIN
    if (m_disconnectSettling) {
        if (state == Vpn::ConnectionState::Error)
            m_disconnectStopFailed = true;
        return;
    }
#endif
    if (state == Vpn::ConnectionState::Connected)""")
    # Preserve actual cleanup failures rather than report a false ready state.
    rep(v, """                else
                    qWarning() << "VpnConnection::onConnectionStateChanged: Failed to clear saved routes";""",
        """                else {
                    qWarning() << "VpnConnection::onConnectionStateChanged: Failed to clear saved routes";
#ifdef Q_OS_WIN
                    if (m_disconnectSettling) m_disconnectStopFailed = true;
#endif
                }""")
    # Keep main button visibly rotating and prevent repeated clicks,
    # including keyboard and tray-controller requests.
    ui="client/ui/controllers/connectionUiController"
    rep(ui+".h","    Q_PROPERTY(bool isConnectionInProgress READ isConnectionInProgress NOTIFY connectionStateChanged)","    Q_PROPERTY(bool isConnectionInProgress READ isConnectionInProgress NOTIFY connectionStateChanged)\n    Q_PROPERTY(bool isDisconnecting READ isDisconnecting NOTIFY connectionStateChanged)")
    rep(ui+".h","    bool isConnectionInProgress() const;","    bool isConnectionInProgress() const;\n    bool isDisconnecting() const;")
    rep(ui+".cpp","void ConnectionUiController::toggleConnection()\n{","void ConnectionUiController::toggleConnection()\n{\n    if (isDisconnecting()) return;")
    rep(ui+".cpp","void ConnectionUiController::openConnection()\n{","void ConnectionUiController::openConnection()\n{\n    if (isDisconnecting()) return;")
    rep(ui+".cpp","void ConnectionUiController::closeConnection()\n{","void ConnectionUiController::closeConnection()\n{\n    if (isDisconnecting()) return;")
    rep(ui+".cpp","bool ConnectionUiController::isConnectionInProgress() const","""bool ConnectionUiController::isDisconnecting() const
{
    return m_state == Vpn::ConnectionState::Disconnecting;
}

bool ConnectionUiController::isConnectionInProgress() const""")
    rep("client/ui/qml/Components/ConnectButton.qml","    property bool inProgress: ConnectionController.isConnectionInProgress","    property bool inProgress: ConnectionController.isConnectionInProgress\n    enabled: !ConnectionController.isDisconnecting")
    # Experimental routing mode: opt-in, domain-only, native AWG/WG overlay.
    # Existing settings and compiler semantics remain the default.
    repo="client/core/repositories/secureAppSettingsRepository"
    core="client/core/controllers/ipSplitTunnelingController"
    split="client/ui/controllers/ipSplitTunnelingUiController"
    for p in (repo,core,split):
        rep(p+".h","    bool isDynamicDomainRoutingEnabled() const;","    bool isDynamicDomainRoutingEnabled() const;\n    bool isFastDomainTrialEnabled() const;")
        rep(p+".h","    void setDynamicDomainRoutingEnabled(bool enabled);","    void setDynamicDomainRoutingEnabled(bool enabled);\n    void setFastDomainTrialEnabled(bool enabled);")
    rep(repo+".cpp","bool SecureAppSettingsRepository::isDynamicDomainRoutingEnabled() const","""bool SecureAppSettingsRepository::isFastDomainTrialEnabled() const
{
    return value("Conf/fastDomainTrialEnabled", false).toBool();
}

void SecureAppSettingsRepository::setFastDomainTrialEnabled(bool enabled)
{
    setValue("Conf/fastDomainTrialEnabled", enabled);
}

bool SecureAppSettingsRepository::isDynamicDomainRoutingEnabled() const""")
    rep(core+".cpp","bool IpSplitTunnelingController::isDynamicDomainRoutingEnabled() const","""bool IpSplitTunnelingController::isFastDomainTrialEnabled() const
{
    return m_appSettingsRepository->isFastDomainTrialEnabled();
}

void IpSplitTunnelingController::setFastDomainTrialEnabled(bool enabled)
{
    m_appSettingsRepository->setFastDomainTrialEnabled(enabled);
}

bool IpSplitTunnelingController::isDynamicDomainRoutingEnabled() const""")
    rep(split+".h","    void dynamicDomainRoutingEnabledChanged();","    void dynamicDomainRoutingEnabledChanged();\n    void fastDomainTrialEnabledChanged();")
    # Qt properties belong to the class's metadata declarations, not slots.
    rep(split+".h","    Q_PROPERTY(int routeMode READ getRouteMode WRITE setRouteMode NOTIFY routeModeChanged)",
        "    Q_PROPERTY(int routeMode READ getRouteMode WRITE setRouteMode NOTIFY routeModeChanged)\n    Q_PROPERTY(bool fastDomainTrialEnabled READ isFastDomainTrialEnabled WRITE setFastDomainTrialEnabled NOTIFY fastDomainTrialEnabledChanged)")
    header=changes[split+".h"]
    if header.index("Q_PROPERTY(bool fastDomainTrialEnabled") > header.index("public slots:"):
        raise RuntimeError("Fast-domain property must precede slots")
    rep(split+".cpp","bool IpSplitTunnelingUiController::isDynamicDomainRoutingEnabled() const","""bool IpSplitTunnelingUiController::isFastDomainTrialEnabled() const
{
    return m_ipSplitTunnelingController->isFastDomainTrialEnabled();
}

void IpSplitTunnelingUiController::setFastDomainTrialEnabled(bool enabled)
{
    if (m_ruConnection && !m_ruConnection->canEditRouting()) {
        emit fastDomainTrialEnabledChanged();
        return;
    }
    m_ipSplitTunnelingController->setFastDomainTrialEnabled(enabled);
    emit fastDomainTrialEnabledChanged();
}

bool IpSplitTunnelingUiController::isDynamicDomainRoutingEnabled() const""")
    q="client/ui/qml/Pages2/PageSettingsSplitTunneling.qml"
    rep(q,"""            BodyTextType {
                Layout.fillWidth: true
                Layout.leftMargin: 16
                Layout.rightMargin: 16
                visible: Qt.platform.os === "windows" && domainRoutingSwitch.checked""","""            ListItemType {
                Layout.fillWidth: true
                Layout.leftMargin: 16
                Layout.rightMargin: 16
                visible: Qt.platform.os === "windows" && domainRoutingSwitch.checked
                enabled: root.pageEnabled
                text: qsTr("Fast domain routing (trial)")
                subtitle: qsTr("Domain-only lists, AWG/WG. Disable to restore the RC17 algorithm.")
                onClicked: {
                    fastDomainTrialSwitch.toggle()
                    fastDomainTrialSwitch.toggled()
                }
                SwitchType {
                    id: fastDomainTrialSwitch
                    objectName: "fastDomainTrialSwitch"
                    focusPolicy: Qt.NoFocus
                    checked: IpSplitTunnelingController.fastDomainTrialEnabled === true
                    onToggled: IpSplitTunnelingController.fastDomainTrialEnabled = checked
                }
            }

            BodyTextType {
                Layout.fillWidth: true
                Layout.leftMargin: 16
                Layout.rightMargin: 16
                visible: Qt.platform.os === "windows" && domainRoutingSwitch.checked""")
    rep(v,"    m_vpnConfiguration.insert(configKey::domainRoutingEnabled, useDomainRouting);","    m_vpnConfiguration.insert(\"voprenFastDomainTrial\", useDomainRouting && m_appSettingsRepository->isFastDomainTrialEnabled());\n    m_vpnConfiguration.insert(configKey::domainRoutingEnabled, useDomainRouting);")
    d="client/core/utils/domainRouting"
    rep(d+".h","        quint16 mtu = 1420;","        quint16 mtu = 1420;\n        bool fastDomainTrial = false;")
    rep("client/core/protocols/domainRoutingProtocol.cpp","    m_options.mode = static_cast<RouteMode>(m_rawConfig.value(configKey::splitTunnelType).toInt());","    m_options.fastDomainTrial = m_rawConfig.value(\"voprenFastDomainTrial\").toBool();\n    m_options.mode = static_cast<RouteMode>(m_rawConfig.value(configKey::splitTunnelType).toInt());")
    rep(d+".cpp",'''{ "routing", QJsonObject { { "domainStrategy", "IPOnDemand" }, { "rules", routing } } }''',
        '''{ "routing", QJsonObject { { "domainStrategy", options.fastDomainTrial && !options.tunName.isEmpty()
                                  && !domains.isEmpty() && networks.isEmpty() ? "AsIs" : "IPOnDemand" },
                                  { "rules", routing } } }''')
    t="client/tests/domainRouting/testDomainRouting.cpp"
    rep(t,"    void configValidation();","    void configValidation();\n    void fastDomainTrialPolicy();")
    rep(t,"void TestDomainRouting::tunConfigAccepted()","""void TestDomainRouting::fastDomainTrialPolicy()
{
    auto input = options();
    input.tunName = QStringLiteral("AmneziaDomainTestNotStarted");
    QString error;
    for (const auto mode : {RouteMode::VpnAllExceptSites, RouteMode::VpnOnlyForwardSites}) {
        input.mode = mode;
        input.fastDomainTrial = false;
        auto baseline = domainRouting::buildConfig(input, error);
        QVERIFY2(!baseline.isEmpty(), qPrintable(error));
        input.fastDomainTrial = true;
        auto candidate = domainRouting::buildConfig(input, error);
        QVERIFY2(!candidate.isEmpty(), qPrintable(error));
        auto routing = candidate.value("routing").toObject();
        QCOMPARE(routing.value("domainStrategy").toString(), QStringLiteral("AsIs"));
        routing.insert("domainStrategy", "IPOnDemand");
        candidate.insert("routing", routing);
        QCOMPARE(candidate, baseline);
        input.rules.append("192.0.2.1/32");
        auto mixed = domainRouting::buildConfig(input, error);
        QVERIFY2(!mixed.isEmpty(), qPrintable(error));
        QCOMPARE(mixed.value("routing").toObject().value("domainStrategy").toString(), QStringLiteral("IPOnDemand"));
        input.rules.removeLast();
    }
    input.tunName.clear();
    auto socks = domainRouting::buildConfig(input, error);
    QCOMPARE(socks.value("routing").toObject().value("domainStrategy").toString(), QStringLiteral("IPOnDemand"));
}

void TestDomainRouting::tunConfigAccepted()""")
    # Keep candidate identity coherent; preserve binary/service IDs.
    rep("deploy/installer/qif/controlscript.js","RC17 - CONTROLLED PILOT","RC18 - CONTROLLED PILOT")
    page="client/ui/qml/Pages2/PageSettingsAbout.qml"
    old=changes.get(page,(root/page).read_text(encoding="utf-8"))
    if old.count("VoPreN 1.0.0 RC17 Pilot")!=2:
        raise RuntimeError("RC18 about anchor")
    changes[page]=old.replace("VoPreN 1.0.0 RC17 Pilot","VoPreN 1.0.0 RC18 Pilot")
    # Russian labels, no changes to default routing settings.
    import xml.etree.ElementTree as ET
    ts="client/translations/amneziavpn_ru_RU.ts"
    tree=ET.fromstring((root/ts).read_text(encoding="utf-8"))
    ctx=next(c for c in tree.findall("context") if c.findtext("name")=="PageSettingsSplitTunneling")
    for source,translation in [
        ("Fast domain routing (trial)","Ускоренная доменная маршрутизация (эксперимент)"),
        ("Domain-only lists, AWG/WG. Disable to restore the RC17 algorithm.","Только списки доменов, AWG/WG. Выключите для возврата алгоритма RC17.")]:
        msg=ET.SubElement(ctx,"message")
        ET.SubElement(msg,"source").text=source
        ET.SubElement(msg,"translation").text=translation
    changes[ts]='<?xml version="1.0" encoding="utf-8"?>\n<!DOCTYPE TS>\n'+ET.tostring(tree,encoding="unicode")+"\n"
    # UI tests and preview mocks may provide only the previous properties.
    # The real controller always supplies isDisconnecting.
    for p,s in changes.items():
        (root/p).write_bytes(s.encode("utf-8"))
    git("add","--",*sorted(changes))
    git("diff","--cached","--check")
    git("commit","-m","Keep disconnect animation and block reactivation until observed network settlement")
if __name__=="__main__":
    integrate(Path(sys.argv[1]).resolve())
