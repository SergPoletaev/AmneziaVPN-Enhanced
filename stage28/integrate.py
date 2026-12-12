"""Windows VLESS/SSXray direct-exceptions snapshot and uplink selection.
Scope: explicit existing IPv4/CIDR and exact domain rules only.
"""
from pathlib import Path
import subprocess, sys
HERE=Path(__file__).resolve().parent
V="client/vpnConnection"
X="client/core/protocols/xrayProtocol.cpp"
N="client/core/utils/networkUtilities"
def git(root,*args):
    return subprocess.check_output(["git",*args],cwd=root,text=True).strip()
def main(root):
    if git(root,"status","--porcelain"): raise RuntimeError("Expected clean source")
    changes={}
    def read(p):
        return changes[p] if p in changes else (root/p).read_text(encoding="utf-8")
    def rep(p,a,b):
        s=read(p)
        if s.count(a)!=1: raise RuntimeError(f"Unexpected anchor {p}: {a[:110]}")
        changes[p]=s.replace(a,b)
    rep(V+".cpp",'#include "core/utils/domainRouting.h"','#include "core/utils/domainRouting.h"\n#include "core/utils/vlessDirectSnapshot.h"')
    rep(V+".h","   quint64 m_legacyRouteEpoch = 0;","""   quint64 m_legacyRouteEpoch = 0;
#ifdef Q_OS_WIN
   bool m_vlessDirectPrepared = false;
   QMap<QString, QStringList> m_vlessDirectResolved;
#endif""")
    rep(V+".cpp","    m_vpnConfiguration = vpnConfiguration;\n    m_currentContainer = container;",
        """    m_vpnConfiguration = vpnConfiguration;
    m_currentContainer = container;
#if defined(Q_OS_WIN) && defined(AMNEZIA_DESKTOP)
    m_vlessDirectPrepared = false;
    m_vlessDirectResolved.clear();
#endif""")
    rep(V+".cpp","""    if ((!ContainerUtils::isAwgContainer(container) && container != DockerContainer::WireGuard)
        || !m_appSettingsRepository->isSitesSplitTunnelingEnabled()) {
        return false;
    }

    const RouteMode routeMode = m_appSettingsRepository->routeMode();""",
        """    if (!m_appSettingsRepository->isSitesSplitTunnelingEnabled()) return false;
    const RouteMode routeMode = m_appSettingsRepository->routeMode();
    bool vlessDirect = false;
#ifdef Q_OS_WIN
    vlessDirect = (container == DockerContainer::Xray || container == DockerContainer::SSXray)
                  && routeMode == RouteMode::VpnAllExceptSites;
    if (vlessDirect) {
        m_vlessDirectPrepared = true;
        // Automatic reconnect still has the old tunnel active here: do not
        // resolve exceptions using its DNS. Reuse the connection snapshot.
        if (m_connectionState == Vpn::ConnectionState::Reconnecting) return false;
        // Do not resolve using another active protocol or an old TUN.
        if (!m_vpnProtocol.isNull()) return false;
    }
#endif
    if (!vlessDirect && !ContainerUtils::isAwgContainer(container)
        && container != DockerContainer::WireGuard) return false;""")
    rep(V+".cpp","<< m_pendingSplitDomains.size() << \"domains before activating WG/AWG\";",
        "<< m_pendingSplitDomains.size() << \"domains before activating tunnel\";")
    rep(V+".cpp","""    if (!resolvedSites.isEmpty()) {
        m_appSettingsRepository->replaceVpnSiteIps(routeMode, resolvedSites);
    }""",
        """#ifdef Q_OS_WIN
    if (m_vlessDirectPrepared && (container == DockerContainer::Xray || container == DockerContainer::SSXray)
        && routeMode == RouteMode::VpnAllExceptSites) {
        // Session-only results. No write of managed rules or stale DNS to
        // persistent settings, and no fallback to previously cached IPs.
        m_vlessDirectResolved = resolvedSites;
    } else
#endif
    if (!resolvedSites.isEmpty()) {
        m_appSettingsRepository->replaceVpnSiteIps(routeMode, resolvedSites);
    }""")
    rep(V+".cpp",'<< unresolvedCount << "domains will use their last stored addresses";',
        '<< unresolvedCount << "domains not refreshed; VLESS unresolved exceptions remain in tunnel";')
    rep(V+".cpp","""            QStringList sites;
            const QVariantMap &m = m_appSettingsRepository->vpnSites(routeMode);""",
        """            QStringList sites;
            QVariantMap m = m_appSettingsRepository->vpnSites(routeMode);
#if defined(Q_OS_WIN) && defined(AMNEZIA_DESKTOP)
            if (m_vlessDirectPrepared && routeMode == RouteMode::VpnAllExceptSites)
                m = vopren::vless::snapshot(m, m_vlessDirectResolved);
#endif""")
    rep(V+".cpp","""    QStringList ips;
    QStringList sites;
    const QVariantMap &m = m_appSettingsRepository->vpnSites(mode);""",
        """#ifdef Q_OS_WIN
    if (m_vlessDirectPrepared && mode == RouteMode::VpnAllExceptSites
        && (m_currentContainer == DockerContainer::Xray || m_currentContainer == DockerContainer::SSXray)) {
        // Exact same immutable list already passed to the firewall in
        // XrayProtocol. Never add tunnel-resolved addresses afterwards.
        QStringList routes;
        for (const auto &entry : m_vpnConfiguration.value(configKey::splitTunnelSites).toArray())
            routes.append(entry.toString());
        IpcClient::withInterface([&](QSharedPointer<IpcInterfaceReplica> iface) {
            const auto reply = iface->routeAddList(gw, routes);
            // Do not synchronously wait in a connection-state callback:
            // nested event processing previously caused reentrancy.
            auto *watcher = new QRemoteObjectPendingCallWatcher(reply, this);
            QObject::connect(watcher, &QRemoteObjectPendingCallWatcher::finished, this,
                [expected = routes.size()](QRemoteObjectPendingCallWatcher *call) {
                    if (call->error() != QRemoteObjectPendingCall::NoError
                        || call->returnValue().toInt() != expected)
                        qWarning() << "VoPreN VLESS direct route count mismatch" << expected;
                    call->deleteLater();
                });
        });
        return;
    }
#endif
    QStringList ips;
    QStringList sites;
    const QVariantMap &m = m_appSettingsRepository->vpnSites(mode);""")
    rep(V+".cpp","""    IpcClient::withInterface([&](QSharedPointer<IpcInterfaceReplica> iface) {
        switch (state) {""",
        """#ifdef Q_OS_WIN
    if (m_currentContainer == DockerContainer::Xray || m_currentContainer == DockerContainer::SSXray)
        container = m_currentContainer;
#endif
    IpcClient::withInterface([&](QSharedPointer<IpcInterfaceReplica> iface) {
        switch (state) {""")
    rep(V+".cpp","""                    if (m_appSettingsRepository->isSitesSplitTunnelingEnabled()) {
                        iface->routeDeleteList(m_vpnProtocol->vpnGateway(), QStringList() << "0.0.0.0");
                        RouteMode routeMode = m_appSettingsRepository->routeMode();""",
        """                    RouteMode routeMode = m_appSettingsRepository->routeMode();
#ifdef Q_OS_WIN
                    if (m_vlessDirectPrepared)
                        routeMode = static_cast<RouteMode>(m_vpnConfiguration.value(configKey::splitTunnelType).toInt());
#endif
                    if (m_appSettingsRepository->isSitesSplitTunnelingEnabled() && routeMode != RouteMode::VpnAllSites) {
                        iface->routeDeleteList(m_vpnProtocol->vpnGateway(), QStringList() << "0.0.0.0");""")
    # Select the real Windows default route rather than the last adapter
    # enumerated by GetAdaptersAddresses; keep original fallback when no
    # usable default exists. Specific peer route used in Xray constructor.
    rep(N+".h","    static int AdapterIndexTo(const QHostAddress& dst);","""    static int AdapterIndexTo(const QHostAddress& dst);
#ifdef Q_OS_WIN
    static QPair<QString, QNetworkInterface> gatewayToPeer(const QHostAddress &dst);
#endif""")
    rep(N+".cpp","QPair<QString, QNetworkInterface> NetworkUtilities::getGatewayAndIface()",
        """#ifdef Q_OS_WIN
QPair<QString, QNetworkInterface> NetworkUtilities::gatewayToPeer(const QHostAddress &dst)
{
    if (dst.protocol() != QAbstractSocket::IPv4Protocol || dst == QHostAddress::AnyIPv4)
        return {};
    MIB_IPFORWARDROW route{};
    if (GetBestRoute(htonl(dst.toIPv4Address()), 0, &route) != NO_ERROR || route.dwForwardNextHop == 0)
        return {};
    const auto iface = QNetworkInterface::interfaceFromIndex(route.dwForwardIfIndex);
    if (!iface.isValid() || !iface.flags().testFlag(QNetworkInterface::IsUp)
        || iface.flags().testFlag(QNetworkInterface::IsLoopBack)) return {};
    return { QHostAddress(ntohl(route.dwForwardNextHop)).toString(), iface };
}
#endif

QPair<QString, QNetworkInterface> NetworkUtilities::getGatewayAndIface()""")
    rep(N+".cpp","""#ifdef Q_OS_WIN
    constexpr int BUFF_LEN = 100;""",
        """#ifdef Q_OS_WIN
    // Windows' IPv4 route table metric includes interface cost on modern
    // Windows. Prefer the best actual non-loopback default route.
    DWORD tableSize = 0;
    if (GetIpForwardTable(nullptr, &tableSize, FALSE) == ERROR_INSUFFICIENT_BUFFER && tableSize > 0) {
        auto *table = static_cast<PMIB_IPFORWARDTABLE>(malloc(tableSize));
        if (table) {
            QPair<QString, QNetworkInterface> best;
            DWORD bestMetric = MAXDWORD;
            if (GetIpForwardTable(table, &tableSize, FALSE) == NO_ERROR) {
                for (DWORD i = 0; i < table->dwNumEntries; ++i) {
                    const auto &row = table->table[i];
                    if (row.dwForwardDest != 0 || row.dwForwardMask != 0 || row.dwForwardNextHop == 0
                        || row.dwForwardMetric1 >= bestMetric) continue;
                    const auto iface = QNetworkInterface::interfaceFromIndex(row.dwForwardIfIndex);
                    if (!iface.isValid() || !iface.flags().testFlag(QNetworkInterface::IsUp)
                        || iface.flags().testFlag(QNetworkInterface::IsLoopBack)) continue;
                    best = {QHostAddress(ntohl(row.dwForwardNextHop)).toString(), iface};
                    bestMetric = row.dwForwardMetric1;
                }
            }
            free(table);
            if (best.second.isValid()) return best;
        }
    }
    constexpr int BUFF_LEN = 100;""")
    rep(X,"    m_remoteAddress = NetworkUtilities::getIPAddress(m_rawConfig.value(amnezia::configKey::hostName).toString());",
        """    m_remoteAddress = NetworkUtilities::getIPAddress(m_rawConfig.value(amnezia::configKey::hostName).toString());
#ifdef Q_OS_WIN
    const auto peerRoute = NetworkUtilities::gatewayToPeer(QHostAddress(m_remoteAddress));
    if (peerRoute.second.isValid() && !peerRoute.first.isEmpty()) m_routeGateway = peerRoute.first;
#endif""")
    new="client/core/utils/vlessDirectSnapshot.h"
    changes[new]=(HERE/"vlessDirectSnapshot.h").read_text(encoding="utf-8")
    for p,s in changes.items():
        (root/p).write_bytes(s.encode("utf-8"))
    git(root,"add","--",*sorted(changes))
    subprocess.run(["git","diff","--cached","--check"],cwd=root,check=True)
    git(root,"-c","user.name=VoPreN integration","-c","user.email=integration@example.invalid","commit","-m","Use one pre-connect VLESS direct exception snapshot and prefer actual Windows gateway")
    print(git(root,"show","--stat","--oneline","HEAD"))
if __name__=="__main__":
    main(Path(sys.argv[1]).resolve())
