"""RC17 lifecycle correction; source-only, no new privileged operations.

Keep the existing installer/service ownership and firewall policy intact.
"""
from pathlib import Path
import subprocess
import sys

def main(root):
    def git(*args):
        return subprocess.check_output(["git", *args], cwd=root, text=True).strip()
    if git("status", "--porcelain"):
        raise RuntimeError("RC17 requires clean RC16 source")
    changes = {}
    def rep(path, old, new, count=1):
        data = changes.get(path, (root / path).read_text(encoding="utf-8"))
        if data.count(old) != count:
            raise RuntimeError("RC17 anchor mismatch: " + path + ": " + old[:100])
        changes[path] = data.replace(old, new)

    # A daemon disconnect signal must mean that the existing cleanup has
    # completed, not merely that a request arrived.
    d = "client/daemon/daemon.cpp"
    rep(d, "bool Daemon::deactivate(bool emitSignals) {\n  Q_ASSERT(wgutils() != nullptr);",
        "bool Daemon::deactivate(bool emitSignals) {\n  Q_ASSERT(wgutils() != nullptr);\n  m_handshakeTimer.stop();")
    rep(d, """  if (emitSignals) {
    emit disconnected();
  }

  // Cleanup DNS""", """  // Cleanup DNS before confirming disconnect.""")
    rep(d, """  // Delete the interface
  return wgutils()->deleteInterface();""", """  const bool stopped = wgutils()->deleteInterface();
  if (stopped && emitSignals) emit disconnected();
  return stopped;""")
    rep(d, "  auto emit_failure_guard = qScopeGuard([this] { emit activationFailure(); });",
        """  auto emit_failure_guard = qScopeGuard([this] {
#ifdef MZ_WINDOWS
    if (m_connections.isEmpty() && !deactivate(false))
      logger.error() << "VoPreN: incomplete activation cleanup";
#endif
    emit activationFailure();
  });""")
    dc = "client/daemon/daemonlocalserverconnection.cpp"
    rep(dc, "    Daemon::instance()->deactivate(true);\n    return;",
        "    if (!Daemon::instance()->deactivate(true))\n      backendFailure(DaemonError::ERROR_FATAL);\n    return;")

    # Preserve all existing tunnel service operations. Propagate their
    # result, rather than always claiming success. Never force a new stop.
    w = "client/platforms/windows/daemon/"
    rep(w+"windowstunnelservice.h", "  void stop();", "  bool stop();")
    rep(w+"windowstunnelservice.cpp", """void WindowsTunnelService::stop() {
  SC_HANDLE service = (SC_HANDLE)m_service;
  if (service) {
    stopAndDeleteTunnelService(service);
    CloseServiceHandle(service);
    m_service = nullptr;
  }""", """bool WindowsTunnelService::stop() {
  bool stopped = true;
  SC_HANDLE service = (SC_HANDLE)m_service;
  if (service) {
    stopped = stopAndDeleteTunnelService(service);
    CloseServiceHandle(service);
    m_service = nullptr;
  }""")
    rep(w+"windowstunnelservice.cpp", """    m_logworker = nullptr;
  }
}

bool WindowsTunnelService::isRunning()""", """    m_logworker = nullptr;
  }
  logger.debug() << "VoPreN AWG tunnel stop completed=" << stopped;
  return stopped;
}

bool WindowsTunnelService::isRunning()""")
    rep(w+"wireguardutilswindows.cpp", """  if (m_routeMonitor) {
    m_routeMonitor->deleteLater();
  }

  m_firewall->disableKillSwitch();
  m_tunnel.stop();
  return true;""", """  // Retire the old monitor before a later activation can create a new one.
  if (m_routeMonitor) delete m_routeMonitor.data();

  m_firewall->disableKillSwitch();
  return m_tunnel.stop();""")
    rep(w+"wireguardutilswindows.cpp", """  QString reply = m_tunnel.uapiCommand(message);
  logger.debug() << "DATA:" << reply;
  return true;""", """  const QString reply = m_tunnel.uapiCommand(message);
  const bool accepted = reply.section('\\n', -1).trimmed() == QStringLiteral("errno=0");
  logger.debug() << "VoPreN AWG peer operation accepted=" << accepted;
  return accepted;""", count=2)
    rep(w+"wireguardutilswindows.cpp", "  return m_routeMonitor->deleteExclusionRoute(prefix);",
        "  return !m_routeMonitor || m_routeMonitor->deleteExclusionRoute(prefix);")

    # Windows local socket: wait for completion of the existing operation.
    # A short waitForReadyRead timeout is not a transport failure.
    lc = "client/mozilla/localsocketcontroller.cpp"
    lh = "client/mozilla/localsocketcontroller.h"
    rep(lc, "#include <QDateTime>\n", "#include <QDateTime>\n#include <QElapsedTimer>\n")
    rep(lh, "  LocalSocketController();", "  explicit LocalSocketController(const QString &testEndpoint = QString());")
    rep(lh, "  QLocalSocket* m_socket = nullptr;", "  const QString m_testEndpoint;\n  QLocalSocket* m_socket = nullptr;")
    rep(lc, "LocalSocketController::LocalSocketController() {",
        "LocalSocketController::LocalSocketController(const QString &testEndpoint) : m_testEndpoint(testEndpoint) {")
    rep(lc, '  logger.debug() << "Connecting to:" << path;',
        '  if (!m_testEndpoint.isEmpty()) path = m_testEndpoint;\n  logger.debug() << "Connecting to:" << path;')
    rep("client/mozilla/controllerimpl.h", "  void disconnected();",
        "  void disconnected();\n  void transportFailure();")
    rep(lh, "  uint32_t m_initializingRetry = 0;",
        """  uint32_t m_initializingRetry = 0;
#ifdef MZ_WINDOWS
  bool m_stopAwaiting = false;
  bool m_stopAcknowledged = false;
  bool m_stopFailed = false;
#endif""")
    rep(lc, """  logger.error() << "Error occurred:" << error;

  if (m_daemonState == eInitializing)""",
        """#ifdef MZ_WINDOWS
  if (m_stopAwaiting) {
    if (error != QLocalSocket::SocketTimeoutError) m_stopFailed = true;
    return;
  }
#endif
  logger.error() << "Error occurred:" << error;

  if (m_daemonState == eInitializing)""")
    rep(lc, """    logger.debug() << "No disconnect, controller is not ready";
    emit disconnected();
    return;""", """    logger.debug() << "No disconnect, controller is not ready";
#ifdef MZ_WINDOWS
    emit transportFailure();
#else
    emit disconnected();
#endif
    return;""")
    rep(lc, """  json.insert("type", "deactivate");
  write(json);
  emit disconnected();""",
        """  json.insert("type", "deactivate");
#ifdef MZ_WINDOWS
  if (m_socket->state() != QLocalSocket::ConnectedState) {
    emit transportFailure();
    return;
  }
  m_stopAwaiting = true;
  m_stopAcknowledged = m_stopFailed = false;
  write(json);
  QElapsedTimer deadline;
  deadline.start();
  while (!m_stopAcknowledged && !m_stopFailed && deadline.elapsed() < 35000) {
    if (m_socket->bytesAvailable()) readData();
    else if (m_socket->state() == QLocalSocket::ConnectedState)
      m_socket->waitForReadyRead(250);
    else m_stopFailed = true;
  }
  m_stopAwaiting = false;
  if (m_stopAcknowledged && !m_stopFailed) disconnectInternal();
  else {
    logger.error() << "VoPreN AWG stop confirmation missing";
    emit transportFailure();
  }
#else
  write(json);
  emit disconnected();
#endif""")
    rep(lc, """  if (type == "disconnected") {
    disconnectInternal();""",
        """  if (type == "disconnected") {
#ifdef MZ_WINDOWS
    if (m_stopAwaiting) { m_stopAcknowledged = true; return; }
#endif
    disconnectInternal();""")
    rep(lc, """  if (type == "backendFailure") {
    if (!obj.contains("errorCode"))""",
        """  if (type == "backendFailure") {
#ifdef MZ_WINDOWS
    if (m_stopAwaiting) { m_stopFailed = true; return; }
    emit transportFailure();
    return;
#endif
    if (!obj.contains("errorCode"))""")

    # The protocol must not send activation to a socket that has not
    # completed its initialization/status handshake.
    wg = "client/core/protocols/wireGuardProtocol.cpp"
    wh = "client/core/protocols/wireGuardProtocol.h"
    rep(wh, "    QScopedPointer<ControllerImpl> m_impl;",
        """    QScopedPointer<ControllerImpl> m_impl;
#ifdef Q_OS_WIN
    bool m_controllerReady = false;
    bool m_initializationFailed = false;
    bool m_pendingStart = false;
    bool m_activationSent = false;
#endif""")
    rep(wg, "    m_impl.reset(new LocalSocketController());",
        """    auto *controller = new LocalSocketController();
    m_impl.reset(controller);
#ifdef Q_OS_WIN
    connect(controller, &ControllerImpl::transportFailure, this, [this] {
        setLastError(ErrorCode::AmneziaServiceConnectionFailed);
        emit protocolError(ErrorCode::AmneziaServiceConnectionFailed);
    });
    connect(m_impl.get(), &ControllerImpl::initialized, this,
            [this](bool success, bool connected, const QDateTime &) {
        m_controllerReady = success && !connected;
        m_initializationFailed = !m_controllerReady;
        if (!m_pendingStart || m_stopped) return;
        m_pendingStart = false;
        if (!m_controllerReady) {
            const auto error = connected ? ErrorCode::DomainRoutingEngineBusy
                                         : ErrorCode::AmneziaServiceConnectionFailed;
            setLastError(error);
            emit protocolError(error);
            return;
        }
        m_activationSent = true;
        m_impl->activate(m_rawConfig);
    });
#endif""")
    rep(wg, """            [this](const QString &pubkey, const QDateTime &connectionTimestamp) {
                setConnectionState""",
        """            [this](const QString &pubkey, const QDateTime &connectionTimestamp) {
#ifdef Q_OS_WIN
                if (!m_activationSent || m_stopped) return;
#endif
                setConnectionState""")
    rep(wg, "    m_impl->activate(m_rawConfig);\n    return ErrorCode::NoError;",
        """#ifdef Q_OS_WIN
    if (m_initializationFailed) return ErrorCode::AmneziaServiceConnectionFailed;
    if (!m_controllerReady) {
        m_pendingStart = true;
        return ErrorCode::NoError;
    }
    m_activationSent = true;
#endif
    m_impl->activate(m_rawConfig);
    return ErrorCode::NoError;""")
    rep(wg, """    m_impl->deactivate();
    return ErrorCode::NoError;""",
        """#ifdef Q_OS_WIN
    m_pendingStart = false;
    if (!m_activationSent) {
        setConnectionState(Vpn::ConnectionState::Disconnected);
        return ErrorCode::NoError;
    }
    m_activationSent = false;
#endif
    m_impl->deactivate();
    return ErrorCode::NoError;""")

    # Exercise actual controller with a local fake daemon, no elevated
    # operations or VPN adapter. A delayed acknowledgement must not be
    # reported optimistically. Recreate the client three times.
    test = "client/tests/testLocalSocketController.cpp"
    rep(test, "#include <QUuid>", "#include <QUuid>\n#include <QThread>\n#include <QScopedPointer>\n#include <QSemaphore>\n#include <QSignalSpy>\n#include <QElapsedTimer>\n#include <atomic>")
    rep(test, "private slots:\n", """private slots:
#ifdef Q_OS_WIN
    void stopAcknowledgement()
    {
        for (int cycle = 0; cycle < 3; ++cycle) {
            const QString channel = QStringLiteral("vopren-ack-test-")
                + QUuid::createUuid().toString(QUuid::WithoutBraces);
            QSemaphore ready;
            std::atomic_bool served{false};
            QScopedPointer<QThread> worker(QThread::create([&] {
                QLocalServer server;
                const bool listening = server.listen(channel);
                ready.release();
                if (!listening || !server.waitForNewConnection(5000)) return;
                QLocalSocket *socket = server.nextPendingConnection();
                auto readCommand = [&]() {
                    QByteArray bytes;
                    QElapsedTimer timer; timer.start();
                    while (!bytes.contains('\\n') && timer.elapsed() < 5000) {
                        if (socket->bytesAvailable() || socket->waitForReadyRead(100))
                            bytes += socket->readAll();
                    }
                    return QJsonDocument::fromJson(bytes.trimmed()).object().value("type").toString();
                };
                if (readCommand() != QStringLiteral("status")) return;
                socket->write("{\\\"type\\\":\\\"status\\\",\\\"connected\\\":false}\\n");
                socket->flush();
                if (readCommand() != QStringLiteral("deactivate")) return;
                QThread::msleep(250);
                socket->write("{\\\"type\\\":\\\"disconnected\\\"}\\n");
                socket->flush();
                if (socket->bytesToWrite()) socket->waitForBytesWritten(1000);
                served = true;
                // Keep the connection alive until the acknowledgement is read.
                socket->waitForDisconnected(2000);
            }));
            worker->start();
            ready.acquire();
            bool initialized = false;
            int disconnectCount = 0, errors = 0;
            qint64 elapsed = -1;
            {
                LocalSocketController controller(channel);
                QSignalSpy init(&controller, &ControllerImpl::initialized);
                QSignalSpy disconnected(&controller, &ControllerImpl::disconnected);
                QSignalSpy failure(&controller, &ControllerImpl::transportFailure);
                controller.initialize(nullptr, nullptr);
                initialized = (!init.isEmpty() || init.wait(5000))
                    && init.first().at(0).toBool() && !init.first().at(1).toBool();
                if (initialized) {
                    QElapsedTimer timer; timer.start();
                    controller.deactivate();
                    elapsed = timer.elapsed();
                }
                disconnectCount = disconnected.count();
                errors = failure.count();
            }
            worker->wait();
            QVERIFY(initialized);
            QVERIFY(served.load());
            QCOMPARE(disconnectCount, 1);
            QCOMPARE(errors, 0);
            QVERIFY2(elapsed >= 200, "Controller acknowledged before daemon");
            QVERIFY(elapsed < 5000);
        }
    }
#endif
""")

    # Brand the intended install directory. The internal product/settings
    # identifiers stay unchanged. Do not move an existing installation.
    rep("cmake/CPack.cmake", "set(CPACK_PACKAGE_INSTALL_DIRECTORY AmneziaVPN)",
        """if(WIN32)
    set(CPACK_PACKAGE_INSTALL_DIRECTORY VoPreN)
else()
    set(CPACK_PACKAGE_INSTALL_DIRECTORY AmneziaVPN)
endif()""")
    rep("deploy/installer/qif/controlscript.js", "RC16 - CONTROLLED PILOT",
        "RC17 - DEVELOPMENT VALIDATION")
    rep("client/ui/qml/Pages2/PageSettingsAbout.qml", "VoPreN 1.0.0 RC16 Pilot",
        "VoPreN 1.0.0 RC17 Development", count=2)

    for path, data in changes.items():
        (root / path).write_bytes(data.encode("utf-8"))
    git("add", "--", *sorted(changes))
    git("diff", "--cached", "--check")
    git("commit", "-m", "AWG lifecycle acknowledgement and branded installation directory")
    if git("status", "--porcelain"):
        raise RuntimeError("RC17 source not clean")

if __name__ == "__main__":
    main(Path(sys.argv[1]).resolve())
