"""Make Windows STOP asynchronous and destroy the daemon in safe order."""
from pathlib import Path
import subprocess
import sys

PATH = "service/src/qtservice_win.cpp"
LOCALSERVER_PATH = "service/server/localserver.cpp"
SPLIT_TUNNEL_PATH = "client/platforms/windows/daemon/windowssplittunnel.cpp"
UNINSTALL_DRIVER_OLD = '''bool WindowsSplitTunnel::uninstallDriver() {
  auto scm_rights = SC_MANAGER_ALL_ACCESS;
  auto serviceManager = OpenSCManager(NULL,  // local computer
                                      NULL,  // servicesActive database
                                      scm_rights);

  auto servicehandle =
      OpenService(serviceManager, DRIVER_SERVICE_NAME, GENERIC_READ);
  auto result = DeleteService(servicehandle);
  if (result) {
    logger.debug() << "Split Tunnel Driver Removed";
  }
  return result;
}'''
UNINSTALL_DRIVER_NEW = '''bool WindowsSplitTunnel::uninstallDriver() {
  SC_HANDLE serviceManager = OpenSCManager(nullptr, nullptr, SC_MANAGER_CONNECT);
  if (!serviceManager) {
    const DWORD error = GetLastError();
    logger.error() << "OpenSCManager failed while removing split tunnel driver:" << error;
    return false;
  }

  SC_HANDLE servicehandle = OpenService(
      serviceManager, DRIVER_SERVICE_NAME, SERVICE_STOP | SERVICE_QUERY_STATUS | DELETE);
  if (!servicehandle) {
    const DWORD error = GetLastError();
    CloseServiceHandle(serviceManager);
    if (error == ERROR_SERVICE_DOES_NOT_EXIST) {
      return true;
    }
    logger.error() << "OpenService failed while removing split tunnel driver:" << error;
    return false;
  }

  SERVICE_STATUS status{};
  if (!QueryServiceStatus(servicehandle, &status)) {
    const DWORD error = GetLastError();
    CloseServiceHandle(servicehandle);
    CloseServiceHandle(serviceManager);
    logger.error() << "QueryServiceStatus failed while removing split tunnel driver:" << error;
    return false;
  }

  if (status.dwCurrentState == SERVICE_START_PENDING) {
    const ULONGLONG startDeadline = GetTickCount64() + 10000;
    while (status.dwCurrentState == SERVICE_START_PENDING && GetTickCount64() < startDeadline) {
      Sleep(200);
      if (!QueryServiceStatus(servicehandle, &status)) {
        const DWORD error = GetLastError();
        CloseServiceHandle(servicehandle);
        CloseServiceHandle(serviceManager);
        logger.error() << "QueryServiceStatus failed while waiting for split tunnel driver:" << error;
        return false;
      }
    }
  }

  if (status.dwCurrentState != SERVICE_STOPPED && status.dwCurrentState != SERVICE_STOP_PENDING) {
    if (!ControlService(servicehandle, SERVICE_CONTROL_STOP, &status)) {
      const DWORD error = GetLastError();
      if (error != ERROR_SERVICE_NOT_ACTIVE && error != ERROR_SERVICE_CANNOT_ACCEPT_CTRL) {
        CloseServiceHandle(servicehandle);
        CloseServiceHandle(serviceManager);
        logger.error() << "ControlService STOP failed for split tunnel driver:" << error;
        return false;
      }
    }
  }

  const ULONGLONG stopDeadline = GetTickCount64() + 10000;
  while (status.dwCurrentState != SERVICE_STOPPED && GetTickCount64() < stopDeadline) {
    Sleep(200);
    if (!QueryServiceStatus(servicehandle, &status)) {
      const DWORD error = GetLastError();
      CloseServiceHandle(servicehandle);
      CloseServiceHandle(serviceManager);
      logger.error() << "QueryServiceStatus failed while stopping split tunnel driver:" << error;
      return false;
    }
  }
  if (status.dwCurrentState != SERVICE_STOPPED) {
    CloseServiceHandle(servicehandle);
    CloseServiceHandle(serviceManager);
    logger.error() << "Timed out stopping split tunnel driver";
    return false;
  }

  const BOOL deleted = DeleteService(servicehandle);
  const DWORD deleteError = deleted ? ERROR_SUCCESS : GetLastError();
  CloseServiceHandle(servicehandle);
  CloseServiceHandle(serviceManager);
  if (deleted || deleteError == ERROR_SERVICE_MARKED_FOR_DELETE ||
      deleteError == ERROR_SERVICE_DOES_NOT_EXIST) {
    logger.debug() << "Split Tunnel Driver Removed";
    return true;
  }
  logger.error() << "DeleteService failed while removing split tunnel driver:" << deleteError;
  return false;
}'''
LOCALSERVER_SIGNAL_OLD = '''#ifdef Q_OS_WIN
    // Signal handling for a proper shutdown.
    QObject::connect(qApp, &QCoreApplication::aboutToQuit,
                     []() { WindowsDaemon::instance()->deactivate(); });
#endif'''
LOCALSERVER_DTOR_OLD = '''LocalServer::~LocalServer()
{
    qDebug() << "Local server stopped";
}'''
LOCALSERVER_DTOR_NEW = '''LocalServer::~LocalServer()
{
#ifdef Q_OS_WIN
    // LocalServer owns WindowsDaemon as a member. Deactivate it here, before
    // member destruction; SystemService::stop deletes LocalServer before
    // QCoreApplication emits aboutToQuit.
    if (!WindowsDaemon::instance()->deactivate()) {
        qWarning() << "Windows daemon cleanup incomplete during shutdown";
    }
#endif
    qDebug() << "Local server stopped";
}'''
STOP_OLD = '''    case SERVICE_CONTROL_STOP: // 1
        instance->setStatus(SERVICE_STOP_PENDING);
        QCoreApplication::postEvent(instance->controllerHandler, new QEvent(QEvent::Type(QEvent::User + code)));
        instance->condition.wait(&instance->mutex);
        // status will be reported as stopped by start() when qapp::exec returns
        break;'''
STOP_NEW = '''    case SERVICE_CONTROL_STOP: // 1
        // SCM control callbacks must not wait for Qt teardown. The main
        // event loop will stop the server and report STOPPED after exec returns.
        if (instance->status.dwCurrentState != SERVICE_STOP_PENDING) {
            instance->setStatus(SERVICE_STOP_PENDING);
            QCoreApplication::postEvent(instance->controllerHandler,
                                        new QEvent(QEvent::Type(QEvent::User + code)));
        }
        instance->mutex.unlock();
        return;'''
SHUTDOWN_OLD = '''    case SERVICE_CONTROL_SHUTDOWN: // 5
        // Don't waste time with reporting stop pending, just do it
        QCoreApplication::postEvent(instance->controllerHandler, new QEvent(QEvent::Type(QEvent::User + SERVICE_CONTROL_STOP)));
        instance->condition.wait(&instance->mutex);
        // status will be reported as stopped by start() when qapp::exec returns
        break;'''
SHUTDOWN_NEW = '''    case SERVICE_CONTROL_SHUTDOWN: // 5
        if (instance->status.dwCurrentState != SERVICE_STOP_PENDING) {
            instance->setStatus(SERVICE_STOP_PENDING);
            QCoreApplication::postEvent(instance->controllerHandler,
                                        new QEvent(QEvent::Type(QEvent::User + SERVICE_CONTROL_STOP)));
        }
        instance->mutex.unlock();
        return;'''
EVENT_OLD = '''    case SERVICE_CONTROL_STOP:
        QtServiceBase::instance()->stop();
        QCoreApplication::instance()->quit();
        break;'''
EVENT_NEW = '''    case SERVICE_CONTROL_STOP:
        QtServiceBase::instance()->stop();
        QCoreApplication::instance()->quit();
        return; // STOP and SHUTDOWN have no synchronous waiter.'''
STATUS_OLD = '''    status.dwCurrentState = state;
    pSetServiceStatus(serviceStatus, &status);
}'''
STATUS_NEW = '''    status.dwCurrentState = state;
    if (state == SERVICE_STOP_PENDING) {
        status.dwControlsAccepted = 0;
        status.dwCheckPoint = 1;
        status.dwWaitHint = 30000;
    } else if (state == SERVICE_STOPPED) {
        status.dwControlsAccepted = 0;
        status.dwCheckPoint = 0;
        status.dwWaitHint = 0;
    }
    pSetServiceStatus(serviceStatus, &status);
}'''
FINAL_OLD = '''    sys->status.dwWin32ExitCode = q_ptr->executeApplication();
    sys->setStatus(SERVICE_STOPPED);'''
FINAL_NEW = '''    const int exitCode = q_ptr->executeApplication();
    // Serialize the final state with the control callback, which no longer
    // waits on the event loop. Do not report STOPPED twice.
    {
        QMutexLocker locker(&sys->mutex);
        sys->status.dwWin32ExitCode = exitCode;
        sys->setStatus(SERVICE_STOPPED);
    }'''

def git(root, *args):
    return subprocess.check_output(["git", *args], cwd=root).decode("utf-8").strip()

def main(root):
    if git(root, "status", "--porcelain"):
        raise RuntimeError("Candidate must be clean")
    path = root / PATH
    raw = path.read_bytes()
    crlf = b"\r\n" in raw
    text = raw.decode("utf-8").replace("\r\n", "\n")
    for old, new in ((STOP_OLD, STOP_NEW), (SHUTDOWN_OLD, SHUTDOWN_NEW),
                     (EVENT_OLD, EVENT_NEW), (STATUS_OLD, STATUS_NEW),
                     (FINAL_OLD, FINAL_NEW)):
        if text.count(old) != 1:
            raise RuntimeError("Unexpected upstream service anchor: " + old[:100])
        text = text.replace(old, new)
    # Preserve the original file's line ending style.
    if crlf:
        text = text.replace("\n", "\r\n")
    path.write_bytes(text.encode("utf-8"))
    localserver = root / LOCALSERVER_PATH
    local_raw = localserver.read_bytes()
    local_crlf = b"\r\n" in local_raw
    local_text = local_raw.decode("utf-8").replace("\r\n", "\n")
    if local_text.count(LOCALSERVER_SIGNAL_OLD) != 1:
        raise RuntimeError("Unexpected Windows daemon shutdown callback anchor")
    local_text = local_text.replace(LOCALSERVER_SIGNAL_OLD, "")
    if local_text.count(LOCALSERVER_DTOR_OLD) != 1:
        raise RuntimeError("Unexpected LocalServer destructor anchor")
    local_text = local_text.replace(LOCALSERVER_DTOR_OLD, LOCALSERVER_DTOR_NEW)
    if local_crlf:
        local_text = local_text.replace("\n", "\r\n")
    localserver.write_bytes(local_text.encode("utf-8"))
    split_tunnel = root / SPLIT_TUNNEL_PATH
    driver_raw = split_tunnel.read_bytes()
    driver_crlf = b"\r\n" in driver_raw
    driver_text = driver_raw.decode("utf-8").replace("\r\n", "\n")
    if driver_text.count(UNINSTALL_DRIVER_OLD) != 1:
        raise RuntimeError("Unexpected split-tunnel uninstallDriver anchor")
    driver_text = driver_text.replace(UNINSTALL_DRIVER_OLD, UNINSTALL_DRIVER_NEW)
    if driver_crlf:
        driver_text = driver_text.replace("\n", "\r\n")
    split_tunnel.write_bytes(driver_text.encode("utf-8"))
    git(root, "add", "--", PATH, LOCALSERVER_PATH, SPLIT_TUNNEL_PATH)
    expected = "\n".join(sorted([PATH, LOCALSERVER_PATH, SPLIT_TUNNEL_PATH]))
    if git(root, "diff", "--cached", "--name-only") != expected:
        raise RuntimeError("Service patch scope mismatch")
    git(root, "diff", "--cached", "--check")
    git(root, "commit", "-m", "Enhanced: serialize Windows service STOP and daemon teardown")
    if git(root, "status", "--porcelain"):
        raise RuntimeError("Service candidate not clean")

if __name__ == "__main__":
    if len(sys.argv) != 2:
        raise SystemExit("Usage: integrate.py CANDIDATE")
    main(Path(sys.argv[1]).resolve())
