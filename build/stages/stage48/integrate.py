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
#ifdef Q_OS_WIN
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
    # Q_OS_WIN is available in both the production target and test_common.
    # MZ_WINDOWS is a private compile definition of the application target.
    # Process Qt events with a bounded acknowledgement wait, never poll the Windows pipe synchronously.
    lc = "client/mozilla/localsocketcontroller.cpp"
    lh = "client/mozilla/localsocketcontroller.h"
    rep(lc, "#include <QDateTime>\n", "#include <QDateTime>\n#include <QEventLoop>\n#include <QPointer>\n")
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
#ifdef Q_OS_WIN
  bool m_stopAwaiting = false;
  bool m_stopAcknowledged = false;
  bool m_stopFailed = false;
#endif""")
    rep(lc, """  logger.error() << "Error occurred:" << error;

  if (m_daemonState == eInitializing)""",
        """#ifdef Q_OS_WIN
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
#ifdef Q_OS_WIN
    emit transportFailure();
#else
    emit disconnected();
#endif
    return;""")
    rep(lc, """  json.insert("type", "deactivate");
  write(json);
  emit disconnected();""",
        """  json.insert("type", "deactivate");
#ifdef Q_OS_WIN
  if (m_socket->state() != QLocalSocket::ConnectedState) {
    emit transportFailure();
    return;
  }
  if (m_stopAwaiting) return;
  m_stopAwaiting = true;
  m_stopAcknowledged = m_stopFailed = false;
  QPointer<LocalSocketController> alive(this);
  QEventLoop loop;
  QTimer deadline;
  deadline.setSingleShot(true);
  QTimer completion;
  completion.setInterval(20);
  QObject::connect(&deadline, &QTimer::timeout, &loop, &QEventLoop::quit);
  QObject::connect(&completion, &QTimer::timeout, &loop, [&] {
    if (!alive || alive->m_stopAcknowledged || alive->m_stopFailed ||
        alive->m_socket->state() != QLocalSocket::ConnectedState)
      loop.quit();
  });
  QObject::connect(this, &QObject::destroyed, &loop, &QEventLoop::quit);
  deadline.start(35000);
  completion.start();
  write(json);
  // Let Qt deliver readyRead and errorOccurred on its normal event path.
  // Do not invoke readData recursively or call waitForReadyRead on the pipe.
  if (alive && !m_stopAcknowledged && !m_stopFailed)
    loop.exec(QEventLoop::ExcludeUserInputEvents);
  if (!alive) return;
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
#ifdef Q_OS_WIN
    if (m_stopAwaiting) { m_stopAcknowledged = true; return; }
#endif
    disconnectInternal();""")
    rep(lc, """  if (type == "backendFailure") {
    if (!obj.contains("errorCode"))""",
        """  if (type == "backendFailure") {
#ifdef Q_OS_WIN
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

    # A real local socket with an event-driven fixture. Avoid synchronous
    # waits and cross-thread pipe lifetime in both the test and controller.
    test = "client/tests/testLocalSocketController.cpp"
    rep(test, "#include <QUuid>", "#include <QUuid>\n#include <QSignalSpy>\n#include <QElapsedTimer>\n#include <QTimer>")
    rep(test, "private slots:\n", """private slots:
#ifdef Q_OS_WIN
    void stopAcknowledgement_data()
    {
        QTest::addColumn<bool>("reject");
        QTest::newRow("cycle-1") << false;
        QTest::newRow("cycle-2") << false;
        QTest::newRow("cycle-3") << false;
        QTest::newRow("daemon-rejects") << true;
    }
    void stopAcknowledgement()
    {
        QFETCH(bool, reject);
        const QString channel = QStringLiteral("vopren-ack-test-")
            + QUuid::createUuid().toString(QUuid::WithoutBraces);
        QLocalServer server;
        QByteArray pending;
        bool sawStatus = false;
        bool sawStop = false;
        bool sentReply = false;
        QVERIFY(server.listen(channel));
        QObject::connect(&server, &QLocalServer::newConnection, &server, [&] {
            auto *socket = server.nextPendingConnection();
            if (!socket) return;
            const auto receive = [&, socket] {
                pending += socket->readAll();
                int newline;
                while ((newline = pending.indexOf('\\n')) >= 0) {
                    const QByteArray line = pending.left(newline);
                    pending.remove(0, newline + 1);
                    const auto type = QJsonDocument::fromJson(line).object().value("type").toString();
                    if (type == QStringLiteral("status")) {
                        sawStatus = true;
                        socket->write("{\\\"type\\\":\\\"status\\\",\\\"connected\\\":false}\\n");
                        socket->flush();
                    } else if (type == QStringLiteral("deactivate") && !sawStop) {
                        sawStop = true;
                        QTimer::singleShot(250, socket, [&, socket] {
                            sentReply = true;
                            socket->write(reject
                                ? "{\\\"type\\\":\\\"backendFailure\\\",\\\"errorCode\\\":1}\\n"
                                : "{\\\"type\\\":\\\"disconnected\\\"}\\n");
                            socket->flush();
                        });
                    }
                }
            };
            QObject::connect(socket, &QLocalSocket::readyRead, socket, receive);
            if (socket->bytesAvailable()) receive();
        });
        LocalSocketController controller(channel);
        QSignalSpy init(&controller, &ControllerImpl::initialized);
        QSignalSpy disconnected(&controller, &ControllerImpl::disconnected);
        QSignalSpy failure(&controller, &ControllerImpl::transportFailure);
        controller.initialize(nullptr, nullptr);
        QTRY_COMPARE_WITH_TIMEOUT(init.count(), 1, 5000);
        QVERIFY(init.first().at(0).toBool());
        QVERIFY(!init.first().at(1).toBool());
        QVERIFY(sawStatus);
        QElapsedTimer timer; timer.start();
        controller.deactivate();
        QVERIFY(sawStop);
        QVERIFY(sentReply);
        QVERIFY2(timer.elapsed() >= 200, "Controller completed before daemon reply");
        QVERIFY(timer.elapsed() < 5000);
        QCOMPARE(disconnected.count(), reject ? 0 : 1);
        QCOMPARE(failure.count(), reject ? 1 : 0);
    }
#endif
""")

    # Wait for SCM to release the registered name after the owned handle
    # closes. Never remove a second service in this wait.
    ts = w+"windowstunnelservice.cpp"
    rep(ts, "#include <QDateTime>\n", "#include <QDateTime>\n#include <QElapsedTimer>\n")
    rep(ts, "static bool waitForServiceStatus(SC_HANDLE service, DWORD expectedStatus);", """static bool waitForServiceStatus(SC_HANDLE service, DWORD expectedStatus);

static bool waitForTunnelAbsence(SC_HANDLE scm) {
  if (!scm) return false;
  QElapsedTimer timer;
  timer.start();
  do {
    SC_HANDLE existing = OpenService(scm, TUNNEL_SERVICE_NAME, SERVICE_QUERY_STATUS);
    if (existing) {
      CloseServiceHandle(existing);
    } else {
      const DWORD code = GetLastError();
      if (code == ERROR_SERVICE_DOES_NOT_EXIST) return true;
      if (code != ERROR_SERVICE_MARKED_FOR_DELETE) return false;
    }
    Sleep(50);
  } while (timer.elapsed() < 5000);
  logger.warning() << "VoPreN: tunnel registration is still present";
  return false;
}""")
    rep(ts, '  logger.debug() << "VoPreN AWG tunnel stop completed=" << stopped;',
        '  if (stopped) stopped = waitForTunnelAbsence((SC_HANDLE)m_scm);\n  logger.debug() << "VoPreN AWG tunnel stop completed=" << stopped;')
    rep(ts, "  QString serviceCmdline;\n", "  if (!waitForTunnelAbsence(scm)) return false;\n\n  QString serviceCmdline;\n")
    # The original failure guard double-deletes the worker after its
    # QThread::finished -> deleteLater connection. Do not delete twice.
    rep(ts, "    delete m_logworker;\n    m_logworker = nullptr;", "    m_logworker = nullptr;")
    # WaitNamedPipe must precede opening the pipe; waiting after opening
    # can fail when the one available instance is already ours.
    rep(ts, """  HANDLE pipe = CreateFile(tunnelName, GENERIC_READ | GENERIC_WRITE, 0, nullptr,
                           OPEN_EXISTING, 0, nullptr);
  if (pipe == INVALID_HANDLE_VALUE) {
    return QString();
  }

  auto guard = qScopeGuard([&] { CloseHandle(pipe); });
  if (!WaitNamedPipe(tunnelName, 1000)) {
    WindowsUtils::windowsLog("Failed to wait for named pipes");
    return QString();
  }""", """  HANDLE pipe = INVALID_HANDLE_VALUE;
  QElapsedTimer timer;
  timer.start();
  do {
    pipe = CreateFile(tunnelName, GENERIC_READ | GENERIC_WRITE, 0, nullptr,
                      OPEN_EXISTING, 0, nullptr);
    if (pipe != INVALID_HANDLE_VALUE) break;
    const DWORD error = GetLastError();
    if (error != ERROR_PIPE_BUSY && error != ERROR_FILE_NOT_FOUND) break;
    Sleep(50);
  } while (timer.elapsed() < 3000 && isRunning());
  if (pipe == INVALID_HANDLE_VALUE) {
    WindowsUtils::windowsLog("Failed to open tunnel UAPI pipe");
    return QString();
  }

  auto guard = qScopeGuard([&] { CloseHandle(pipe); });""")
    rep(ts, "                 nullptr)) {\n    WindowsUtils::windowsLog(\"Failed to write into the pipe\");",
        "                 nullptr) || written != DWORD(message.length())) {\n    WindowsUtils::windowsLog(\"Failed to write into the pipe\");")

    # Brand the intended install directory. The internal product/settings
    # identifiers stay unchanged. Do not move an existing installation.
    rep("cmake/CPack.cmake", "set(CPACK_PACKAGE_INSTALL_DIRECTORY AmneziaVPN)",
        """if(WIN32)
    set(CPACK_PACKAGE_INSTALL_DIRECTORY VoPreN)
    set(CPACK_IFW_TARGET_DIRECTORY "@ApplicationsDir@/VoPreN")
else()
    set(CPACK_PACKAGE_INSTALL_DIRECTORY AmneziaVPN)
endif()""")
    rep("deploy/installer/qif/controlscript.js", "RC16 - CONTROLLED PILOT",
        "RC17 - CONTROLLED PILOT")
    rep("client/ui/qml/Pages2/PageSettingsAbout.qml", "VoPreN 1.0.0 RC16 Pilot",
        "VoPreN 1.0.0 RC17 Pilot", count=2)

    for path, data in changes.items():
        (root / path).write_bytes(data.encode("utf-8"))
    git("add", "--", *sorted(changes))
    git("diff", "--cached", "--check")
    git("commit", "-m", "AWG lifecycle acknowledgement and branded installation directory")
    if git("status", "--porcelain"):
        raise RuntimeError("RC17 source not clean")

if __name__ == "__main__":
    main(Path(sys.argv[1]).resolve())
