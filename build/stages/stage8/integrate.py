"""Make Windows STOP asynchronous and destroy the daemon in safe order."""
from pathlib import Path
import subprocess
import sys

PATH = "service/src/qtservice_win.cpp"
LOCALSERVER_PATH = "service/server/localserver.cpp"
SPLIT_TUNNEL_PATH = "client/platforms/windows/daemon/windowssplittunnel.cpp"
DRIVER_UNINSTALL_OLD = """bool WindowsSplitTunnel::uninstallDriver() {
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
}"""
DRIVER_UNINSTALL_NEW = """bool WindowsSplitTunnel::uninstallDriver() {
  SC_HANDLE manager = OpenSCManager(nullptr, nullptr, SC_MANAGER_CONNECT);
  if (!manager) {
    WindowsUtils::windowsLog("OpenSCManager for split-tunnel cleanup failed");
    return false;
  }
  auto closeManager = qScopeGuard([&] { CloseServiceHandle(manager); });
  SC_HANDLE service = OpenService(manager, DRIVER_SERVICE_NAME,
      SERVICE_STOP | SERVICE_QUERY_STATUS | DELETE);
  if (!service) {
    const DWORD error = GetLastError();
    if (error == ERROR_SERVICE_DOES_NOT_EXIST) return true;
    WindowsUtils::windowsLog("OpenService for split-tunnel cleanup failed");
    return false;
  }
  auto closeService = qScopeGuard([&] { CloseServiceHandle(service); });
  SERVICE_STATUS_PROCESS status{};
  DWORD needed = 0;
  if (!QueryServiceStatusEx(service, SC_STATUS_PROCESS_INFO,
      reinterpret_cast<LPBYTE>(&status), sizeof(status), &needed)) {
    WindowsUtils::windowsLog("QueryServiceStatusEx for split-tunnel cleanup failed");
    return false;
  }
  if (status.dwCurrentState != SERVICE_STOPPED) {
    SERVICE_STATUS ignored{};
    if (!ControlService(service, SERVICE_CONTROL_STOP, &ignored) &&
        GetLastError() != ERROR_SERVICE_NOT_ACTIVE) {
      WindowsUtils::windowsLog("ControlService STOP for split-tunnel cleanup failed");
      return false;
    }
    const ULONGLONG deadline = GetTickCount64() + 10000;
    do {
      Sleep(100);
      if (!QueryServiceStatusEx(service, SC_STATUS_PROCESS_INFO,
          reinterpret_cast<LPBYTE>(&status), sizeof(status), &needed)) {
        WindowsUtils::windowsLog("QueryServiceStatusEx while stopping split-tunnel failed");
        return false;
      }
    } while (status.dwCurrentState != SERVICE_STOPPED && GetTickCount64() < deadline);
    if (status.dwCurrentState != SERVICE_STOPPED) {
      logger.error() << "Timed out waiting for split-tunnel driver service to stop";
      return false;
    }
  }
  if (!DeleteService(service)) {
    const DWORD error = GetLastError();
    if (error == ERROR_SERVICE_MARKED_FOR_DELETE) return true;
    WindowsUtils::windowsLog("DeleteService for split-tunnel cleanup failed");
    return false;
  }
  logger.debug() << "Split Tunnel Driver stopped and marked for removal";
  return true;
}"""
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
    split_raw = split_tunnel.read_bytes()
    split_crlf = b"\r\n" in split_raw
    split_text = split_raw.decode("utf-8").replace("\r\n", "\n")
    if split_text.count(DRIVER_UNINSTALL_OLD) != 1:
        raise RuntimeError("Unexpected split-tunnel driver uninstall anchor")
    split_text = split_text.replace(DRIVER_UNINSTALL_OLD, DRIVER_UNINSTALL_NEW)
    if split_crlf:
        split_text = split_text.replace("\n", "\r\n")
    split_tunnel.write_bytes(split_text.encode("utf-8"))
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
