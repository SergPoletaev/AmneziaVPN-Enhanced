"""Integrate native RU database cache/UI after Stage 2 and Stage 4."""
from pathlib import Path
import subprocess
import sys
from xml.sax.saxutils import escape

UI_H = "client/ui/controllers/ipSplitTunnelingUiController.h"
UI_CPP = "client/ui/controllers/ipSplitTunnelingUiController.cpp"
CONN = "client/ui/controllers/connectionUiController.h"
CORE = "client/core/controllers/coreController.cpp"
QML = "client/ui/qml/Pages2/PageSettingsSplitTunneling.qml"
FIXTURE = "client/tests/domainRouting/testDomainRoutingQml.cpp"
CMAKE = "client/tests/enhancedBulk/CMakeLists.txt"
TS = "client/translations/amneziavpn_ru_RU.ts"
NEW = {"enhancedRuDatabase.h": "client/core/utils/enhancedRuDatabase.h",
       "testEnhancedRuDatabase.cpp": "client/tests/enhancedBulk/testEnhancedRuDatabase.cpp",
       "testEnhancedRuDatabase.h": "client/tests/enhancedBulk/testEnhancedRuDatabase.h"}

def git(root, *args):
    return subprocess.check_output(["git", *args], cwd=root).decode("utf-8").strip()

def resource(name):
    return Path(__file__).with_name(name).read_bytes().decode("utf-8").replace("\r\n", "\n")

def replace(path, old, new):
    data = path.read_bytes().decode("utf-8")
    if data.count(old) != 1:
        raise RuntimeError("Unexpected anchor: " + str(path) + ": " + old[:100])
    path.write_bytes(data.replace(old, new).encode("utf-8"))

def append(path, data):
    with path.open("ab") as f:
        f.write(data.encode("utf-8"))

def main(root):
    if git(root, "status", "--porcelain"):
        raise RuntimeError("Candidate must be clean")
    for src, dst in NEW.items():
        path = root / dst
        if path.exists():
            raise RuntimeError("Unexpected existing path: " + dst)
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(resource(src).encode("utf-8"))
    replace(root / UI_H, '#include <QObject>\n', '''#include <QObject>
#include <QByteArray>
#include <QNetworkAccessManager>
class ConnectionUiController;
''')
    replace(root / UI_H, 'public:\n    explicit IpSplitTunnelingUiController', '''    Q_PROPERTY(bool ruBusy READ ruBusy NOTIFY ruDatabaseChanged)
    Q_PROPERTY(QString ruStatus READ ruStatus NOTIFY ruDatabaseChanged)
    Q_PROPERTY(bool ruAutoRefresh READ ruAutoRefresh WRITE setRuAutoRefresh NOTIFY ruDatabaseChanged)

public:
    void initializeRuDatabase(ConnectionUiController *connection);
    bool ruBusy() const { return m_ruBusy; }
    QString ruStatus() const { return m_ruStatus; }
    bool ruAutoRefresh() const { return m_ruAuto; }
    explicit IpSplitTunnelingUiController''')
    replace(root / UI_H, 'public slots:\n', '''public slots:
    void refreshRuDatabase(int profile);
    void setRuAutoRefresh(bool enabled);
    QString previewRuDatabase();
    void applyRuDatabase();
''')
    replace(root / UI_H, 'signals:\n', 'signals:\n    void ruDatabaseChanged();\n')
    replace(root / UI_H, 'private:\n', '''private:
    void refreshRuIfDue();
    void updateRuStatus();
    bool ruApplyAllowed() const;
    ConnectionUiController *m_ruConnection = nullptr;
    QNetworkAccessManager *m_ruNetwork = nullptr;
    bool m_ruBusy = false;
    bool m_ruAuto = false;
    int m_ruProfile = 0;
    int m_ruPreviewProfile = -1;
    QString m_ruStatus;
    QByteArray m_ruPreviewHash;
''')
    replace(root / UI_CPP, '#include <QDebug>\n', '''#include <QDebug>
#include <QCryptographicHash>
#include <QDateTime>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QNetworkReply>
#include <QNetworkRequest>
#include <QSaveFile>
#include <QSet>
#include <QSettings>
#include <QStandardPaths>
#include <QTimer>
#include <memory>
#include "connectionUiController.h"
#include "core/utils/enhancedRuDatabase.h"
''')
    append(root / UI_CPP, resource("ruUi.cpp"))
    replace(root / CONN, '    bool isConnected() const;\n', '''    bool isConnected() const;
    bool canEditRouting() const { return m_state == Vpn::ConnectionState::Disconnected; }
''')
    replace(root / CORE, '    setQmlContextProperty("IpSplitTunnelingController", m_ipSplitTunnelingUiController);', '''#ifdef Q_OS_WIN
    m_ipSplitTunnelingUiController->initializeRuDatabase(m_connectionUiController);
#endif
    setQmlContextProperty("IpSplitTunnelingController", m_ipSplitTunnelingUiController);''')
    replace(root / QML, '            SegmentedControlType {\n                id: modeSelector', resource("ruHeader.qml") + '            SegmentedControlType {\n                id: modeSelector')
    replace(root / QML, '    PopupMenuType {\n        id: moreActionsMenu', resource("ruMenu.qml") + '    PopupMenuType {\n        id: moreActionsMenu')
    replace(root / FIXTURE, '    property bool isConnected: false\n', '''    property bool isConnected: false
    property bool isConnectionInProgress: false
    property bool ruBusy: false
    property string ruStatus: "test cache"
    property bool ruAutoRefresh: false
''')
    append(root / CMAKE, '''
find_package(Qt6 REQUIRED COMPONENTS Network)
add_executable(test_enhanced_ru_database testEnhancedRuDatabase.cpp testEnhancedRuDatabase.h)
set_target_properties(test_enhanced_ru_database PROPERTIES AUTOMOC ON)
target_compile_features(test_enhanced_ru_database PRIVATE cxx_std_17)
target_include_directories(test_enhanced_ru_database PRIVATE ../..)
target_link_libraries(test_enhanced_ru_database PRIVATE Qt6::Core Qt6::Network Qt6::Test)
add_test(NAME EnhancedRuDatabaseTest COMMAND test_enhanced_ru_database)
''')
    # Locate the actual translation file by its unique suffix; upstream branding can change its prefix.
    candidates = list((root / "client/translations").glob("*_ru_RU.ts"))
    if len(candidates) != 1:
        raise RuntimeError("Russian translation file not unique")
    ts = candidates[0]
    # Append to the named contexts, preserving existing formatting.
    import json
    for context, messages in json.loads(resource("ruTranslations.json")).items():
        anchor = "<name>" + context + "</name>"
        content = "\n" + "".join(
            "    <message>\n        <source>" + escape(src) + "</source>\n        <translation>" +
            escape(dst) + "</translation>\n    </message>\n" for src, dst in messages.items())
        replace(ts, anchor, anchor + content)
    expected = {UI_H, UI_CPP, CONN, CORE, QML, FIXTURE, CMAKE, ts.relative_to(root).as_posix(), *NEW.values()}
    git(root, "add", "--", *sorted(expected))
    if set(git(root, "diff", "--cached", "--name-only").splitlines()) != expected:
        raise RuntimeError("RU change scope mismatch")
    git(root, "diff", "--cached", "--check")
    git(root, "commit", "-m", "Enhanced: validate, cache and explicitly merge RU databases")
    if git(root, "status", "--porcelain"):
        raise RuntimeError("RU candidate not clean")

if __name__ == "__main__":
    if len(sys.argv) != 2:
        raise SystemExit("Usage: integrate.py CANDIDATE")
    main(Path(sys.argv[1]).resolve())
