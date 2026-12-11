"""Make Windows service STOP asynchronous before packaging RC4."""
from pathlib import Path
import subprocess
import sys

PATH = "service/src/qtservice_win.cpp"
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
    git(root, "add", "--", PATH)
    if git(root, "diff", "--cached", "--name-only") != PATH:
        raise RuntimeError("Service patch scope mismatch")
    git(root, "diff", "--cached", "--check")
    git(root, "commit", "-m", "Enhanced: return promptly from Windows service STOP handler")
    if git(root, "status", "--porcelain"):
        raise RuntimeError("Service candidate not clean")

if __name__ == "__main__":
    if len(sys.argv) != 2:
        raise SystemExit("Usage: integrate.py CANDIDATE")
    main(Path(sys.argv[1]).resolve())
