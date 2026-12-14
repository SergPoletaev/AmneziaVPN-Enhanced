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

#ifdef Q_OS_ANDROID""","""    setConnectionState(Vpn::ConnectionState::Disconnecting);

#ifdef Q_OS_WIN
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
    # UI tests and preview mocks may provide only the previous properties.
    # The real controller always supplies isDisconnecting.
    for p,s in changes.items():
        (root/p).write_bytes(s.encode("utf-8"))
    git("add","--",*sorted(changes))
    git("diff","--cached","--check")
    git("commit","-m","Keep disconnect animation and block reactivation until observed network settlement")
if __name__=="__main__":
    integrate(Path(sys.argv[1]).resolve())
