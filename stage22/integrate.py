"""Separate list editing from active route mode; invalidate stale legacy route work.
Applied only after all previous candidate integrations, before compilation.
"""
from pathlib import Path
import subprocess
import sys
sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "stage21"))
from integrate_brand import translation_add, png, ico

C = "client/core/controllers/ipSplitTunnelingController"
U = "client/ui/controllers/ipSplitTunnelingUiController"
Q = "client/ui/qml/Pages2/PageSettingsSplitTunneling.qml"
T = "client/tests/domainRouting/testDomainRoutingQml.cpp"
V = "client/vpnConnection"
TS = "client/translations/amneziavpn_ru_RU.ts"

def git(root,*args):
    return subprocess.check_output(["git",*args],cwd=root,text=True).strip()

def main(root):
    if git(root,"status","--porcelain"):
        raise RuntimeError("Expected clean integrated candidate")
    changes={}
    def read(p):
        return changes[p] if p in changes else (root/p).read_text(encoding="utf-8")
    def rep(p,a,b):
        s=read(p)
        if s.count(a)!=1:
            raise RuntimeError("Unexpected anchor "+p+": "+a[:120])
        changes[p]=s.replace(a,b)
    # Keep the original core setter for callers that explicitly select the mode.
    # New view setter never writes Conf/routeMode. Existing list/database functions
    # continue to operate on m_currentRouteMode (the edited list).
    rep(C+".h","    void setRouteMode(RouteMode routeMode);",
        """    void setRouteMode(RouteMode routeMode);
    void setEditedRouteMode(RouteMode routeMode);
    void setActiveRouteMode(RouteMode routeMode);
    RouteMode activeRouteMode() const;""")
    rep(C+".cpp","""        m_appSettingsRepository->setRouteMode(RouteMode::VpnOnlyForwardSites);
        m_currentRouteMode = RouteMode::VpnOnlyForwardSites;""",
        """        // Retain enabled legacy configuration semantics; new/disabled profiles
        // initially show direct exceptions, with split tunneling still disabled.
        m_currentRouteMode = m_appSettingsRepository->isSitesSplitTunnelingEnabled()
                ? RouteMode::VpnOnlyForwardSites : RouteMode::VpnAllExceptSites;
        m_appSettingsRepository->setRouteMode(m_currentRouteMode);""")
    rep(C+".cpp","""    m_currentRouteMode = routeMode;
    fillSites();
    m_appSettingsRepository->setRouteMode(routeMode);""",
        """    setEditedRouteMode(routeMode);
    setActiveRouteMode(routeMode);""")
    rep(C+".cpp","void IpSplitTunnelingController::toggleSplitTunneling(bool enabled)",
        """void IpSplitTunnelingController::setEditedRouteMode(RouteMode routeMode)
{
    if (routeMode != RouteMode::VpnAllExceptSites && routeMode != RouteMode::VpnOnlyForwardSites)
        return;
    m_currentRouteMode = routeMode;
    fillSites();
}

void IpSplitTunnelingController::setActiveRouteMode(RouteMode routeMode)
{
    if (routeMode != RouteMode::VpnAllExceptSites && routeMode != RouteMode::VpnOnlyForwardSites)
        return;
    m_appSettingsRepository->setRouteMode(routeMode);
}

RouteMode IpSplitTunnelingController::activeRouteMode() const
{
    return m_appSettingsRepository->routeMode();
}

void IpSplitTunnelingController::toggleSplitTunneling(bool enabled)""")
    rep(U+".h","    Q_PROPERTY(int routeMode READ getRouteMode WRITE setRouteMode NOTIFY routeModeChanged)",
        """    Q_PROPERTY(int routeMode READ getRouteMode WRITE setRouteMode NOTIFY routeModeChanged)
    Q_PROPERTY(int activeRouteMode READ getActiveRouteMode WRITE setActiveRouteMode NOTIFY activeRouteModeChanged)""")
    rep(U+".h","    void setRouteMode(int routeMode);",
        """    void setRouteMode(int routeMode);
    void setActiveRouteMode(int routeMode);
    int getActiveRouteMode() const;""")
    rep(U+".h","    void routeModeChanged();","    void routeModeChanged();\n    void activeRouteModeChanged();")
    rep(U+".cpp","    m_ipSplitTunnelingController->setRouteMode(static_cast<amnezia::RouteMode>(routeMode));",
        "    m_ipSplitTunnelingController->setEditedRouteMode(static_cast<amnezia::RouteMode>(routeMode));")
    rep(U+".cpp","int IpSplitTunnelingUiController::getRouteMode() const",
        """void IpSplitTunnelingUiController::setActiveRouteMode(int routeMode)
{
    if (m_ruConnection && !m_ruConnection->canEditRouting()) {
        emit errorOccurred(tr("Disconnect VPN before changing routing rules."));
        emit activeRouteModeChanged();
        return;
    }
    if (routeMode == 1 || routeMode == 2)
        m_ipSplitTunnelingController->setActiveRouteMode(static_cast<amnezia::RouteMode>(routeMode));
    emit activeRouteModeChanged();
}

int IpSplitTunnelingUiController::getActiveRouteMode() const
{
    return static_cast<int>(m_ipSplitTunnelingController->activeRouteMode());
}

int IpSplitTunnelingUiController::getRouteMode() const""")
    # Place active selection ahead of managed DB and view selection, keep controls
    # disabled during connect/disconnect as the previous release requires.
    rep(Q,"            ListItemType {\n                id: ruDatabaseRow",
        """            BodyTextType {
                Layout.fillWidth: true
                Layout.topMargin: 16
                Layout.leftMargin: 16
                Layout.rightMargin: 16
                text: qsTr("Active routing mode")
                color: AmneziaStyle.color.textPrimary
            }

            SegmentedControlType {
                id: activeModeSelector
                objectName: "activeModeSelector"
                Layout.fillWidth: true
                Layout.leftMargin: 16
                Layout.rightMargin: 16
                enabled: root.pageEnabled
                model: root.routeModes.map(function(mode) { return mode.segmentName })
                currentIndex: IpSplitTunnelingController.activeRouteMode === 2 ? 1 : 0
                onActivated: function(index) {
                    IpSplitTunnelingController.activeRouteMode = root.routeModes[index].type
                    currentIndex = IpSplitTunnelingController.activeRouteMode === 2 ? 1 : 0
                }
                Connections {
                    target: IpSplitTunnelingController
                    function onActiveRouteModeChanged() {
                        activeModeSelector.currentIndex = IpSplitTunnelingController.activeRouteMode === 2 ? 1 : 0
                    }
                }
            }

            BodyTextType {
                Layout.fillWidth: true
                Layout.leftMargin: 16
                Layout.rightMargin: 16
                Layout.bottomMargin: 12
                color: AmneziaStyle.color.textSecondary
                text: IpSplitTunnelingController.isSplitTunnelingEnabled
                    ? root.routeModes[activeModeSelector.currentIndex].name
                    : qsTr("Split tunneling is disabled; all traffic uses VPN when connected.")
            }

            ListItemType {
                id: ruDatabaseRow""")
    rep(Q,"            SegmentedControlType {\n                id: modeSelector",
        """            BodyTextType {
                Layout.fillWidth: true
                Layout.topMargin: 16
                Layout.leftMargin: 16
                Layout.rightMargin: 16
                text: qsTr("Edit lists (does not change active mode)")
                color: AmneziaStyle.color.textPrimary
            }

            SegmentedControlType {
                id: modeSelector
                objectName: "editModeSelector" """.rstrip())
    rep(T,"    property int routeMode: 2","    property int routeMode: 2\n    property int activeRouteMode: 2")
    rep(T,"    QObject *toggle = page->findChild<QObject *>(QStringLiteral(\"domainRoutingSwitch\"));",
        """    QObject *edit = page->findChild<QObject *>(QStringLiteral("editModeSelector"));
    QObject *active = page->findChild<QObject *>(QStringLiteral("activeModeSelector"));
    QVERIFY(edit && active);
    QVERIFY(QMetaObject::invokeMethod(edit, "activated", Q_ARG(int, 0)));
    QCOMPARE(controller->property("routeMode").toInt(), 1);
    QCOMPARE(controller->property("activeRouteMode").toInt(), 2);
    QVERIFY(QMetaObject::invokeMethod(active, "activated", Q_ARG(int, 0)));
    QCOMPARE(controller->property("activeRouteMode").toInt(), 1);
    QVERIFY(QMetaObject::invokeMethod(edit, "activated", Q_ARG(int, 1)));
    QCOMPARE(controller->property("routeMode").toInt(), 2);
    QCOMPARE(controller->property("activeRouteMode").toInt(), 1);
    QVERIFY(QMetaObject::invokeMethod(active, "activated", Q_ARG(int, 1)));
    QCOMPARE(controller->property("activeRouteMode").toInt(), 2);
    QObject *toggle = page->findChild<QObject *>(QStringLiteral("domainRoutingSwitch"));""")
    # Epoch distinct from pre-connect DNS request ID: invalidates post-connect
    # callbacks on every state transition, without cancelling valid preparation.
    rep(V+".h","   quint64 m_splitDnsRequestId = 0;",
        """   quint64 m_splitDnsRequestId = 0;
   quint64 m_legacyRouteEpoch = 0;
   bool isLegacyRouteWorkCurrent(quint64 epoch, RouteMode mode) const;""")
    rep(V+".cpp","void VpnConnection::onConnectionStateChanged(Vpn::ConnectionState state)\n{\n#ifdef AMNEZIA_DESKTOP",
        "void VpnConnection::onConnectionStateChanged(Vpn::ConnectionState state)\n{\n#ifdef AMNEZIA_DESKTOP\n    ++m_legacyRouteEpoch;")
    rep(V+".cpp","""                            QTimer::singleShot(1000, m_vpnProtocol.data(),
                                               [this, routeMode]() { addSitesRoutes(m_vpnProtocol->vpnGateway(), routeMode); });""",
        """                            const auto epoch = m_legacyRouteEpoch;
                            QTimer::singleShot(1000, m_vpnProtocol.data(), [this, routeMode, epoch]() {
                                if (isLegacyRouteWorkCurrent(epoch, routeMode))
                                    addSitesRoutes(m_vpnProtocol->vpnGateway(), routeMode);
                            });""")
    rep(V+".cpp","void VpnConnection::addSitesRoutes(const QString &gw, amnezia::RouteMode mode)",
        """#ifdef AMNEZIA_DESKTOP
bool VpnConnection::isLegacyRouteWorkCurrent(quint64 epoch, RouteMode mode) const
{
    return epoch == m_legacyRouteEpoch && !m_vpnProtocol.isNull()
        && m_connectionState == Vpn::ConnectionState::Connected
        && m_appSettingsRepository
        && m_appSettingsRepository->isSitesSplitTunnelingEnabled()
        && m_appSettingsRepository->routeMode() == mode;
}
#endif

void VpnConnection::addSitesRoutes(const QString &gw, amnezia::RouteMode mode)""")
    rep(V+".cpp","    auto remainingLookups = QSharedPointer<int>::create(sites.size());",
        "    const auto epoch = m_legacyRouteEpoch;\n    auto remainingLookups = QSharedPointer<int>::create(sites.size());")
    rep(V+".cpp","""[this, site, gw, mode, ips, remainingLookups, needFlush](const QHostInfo &hostInfo) {
            QStringList resolvedIps;""",
        """[this, site, gw, mode, ips, remainingLookups, needFlush, epoch](const QHostInfo &hostInfo) {
            if (!isLegacyRouteWorkCurrent(epoch, mode))
                return;
            QStringList resolvedIps;""")
    rep(V+".cpp","""IpcClient::withInterface([gw, ip](QSharedPointer<IpcInterfaceReplica> iface) {
                        iface->routeAddList(gw, QStringList() << ip);
                    });""",
        """IpcClient::withInterface([this, gw, ip, epoch, mode](QSharedPointer<IpcInterfaceReplica> iface) {
                        if (isLegacyRouteWorkCurrent(epoch, mode))
                            iface->routeAddList(gw, QStringList() << ip);
                    });""")
    rep(V+".cpp","""IpcClient::withInterface([this](QSharedPointer<IpcInterfaceReplica> iface) {
                QRemoteObjectPendingReply<bool> reply = iface->flushDns();""",
        """IpcClient::withInterface([this, epoch, mode](QSharedPointer<IpcInterfaceReplica> iface) {
                if (!isLegacyRouteWorkCurrent(epoch, mode))
                    return;
                QRemoteObjectPendingReply<bool> reply = iface->flushDns();""")
    changes[TS]=translation_add(read(TS),"PageSettingsSplitTunneling",{
        "Active routing mode":"Действующий режим маршрутизации",
        "Edit lists (does not change active mode)":"Редактирование списков (не меняет режим)",
        "Split tunneling is disabled; all traffic uses VPN when connected.":"Раздельное туннелирование отключено; при подключении весь трафик идёт через VPN."
    })
    rep(Q,'fileName = "amnezia_sites.json"','fileName = "vopren_sites.json"')
    rep(Q,'+ "/amnezia_sites",','+ "/vopren_sites",')
    rep("deploy/installer/qif/controlscript.js", "Enhanced RC8 - TEST VM ONLY", "Vopren RC9 - TEST VM ONLY")
    # Keep original resource paths used by existing runtime code. Replace tray
    # appearance with independent mark (source generator retained in stage21).
    binary={}
    for name,color in (("active",(74,222,128)),("default",(250,250,250)),("error",(248,113,113))):
        binary["client/images/tray/"+name+".png"]=png(32,color)
    binary["client/images/app.ico"]=ico()
    for p,s in changes.items():
        (root/p).write_bytes(s.encode("utf-8"))
    for p,s in binary.items():
        (root/p).write_bytes(s)
    git(root,"add","--",*sorted(list(changes)+list(binary)))
    git(root,"diff","--cached","--check")
    git(root,"-c","user.name=Vopren integration","-c","user.email=integration@example.invalid",
        "commit","-m","Separate active routing mode and list editing; guard stale legacy route callbacks")
    print(git(root,"show","--stat","--oneline","HEAD"))

if __name__=="__main__":
    main(Path(sys.argv[1]).resolve())
