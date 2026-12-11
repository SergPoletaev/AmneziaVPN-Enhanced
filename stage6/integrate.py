"""Separate provider rules from manual rules; run only after Stage 5."""
from pathlib import Path
import subprocess
import sys

R_H = "client/core/repositories/secureAppSettingsRepository.h"
R_CPP = "client/core/repositories/secureAppSettingsRepository.cpp"
C_H = "client/core/controllers/ipSplitTunnelingController.h"
C_CPP = "client/core/controllers/ipSplitTunnelingController.cpp"
U_H = "client/ui/controllers/ipSplitTunnelingUiController.h"
U_CPP = "client/ui/controllers/ipSplitTunnelingUiController.cpp"
FIXTURE = "client/tests/domainRouting/testDomainRoutingQml.cpp"
CMAKE = "client/tests/enhancedBulk/CMakeLists.txt"
QML = "client/ui/qml/Pages2/PageSettingsSplitTunneling.qml"
NEW = {"enhancedRuManaged.h": "client/core/utils/enhancedRuManaged.h",
       "testEnhancedRuManaged.h": "client/tests/enhancedBulk/testEnhancedRuManaged.h",
       "testEnhancedRuManaged.cpp": "client/tests/enhancedBulk/testEnhancedRuManaged.cpp"}

def git(root, *args):
    return subprocess.check_output(["git", *args], cwd=root).decode("utf-8").strip()

def replace(path, old, new, count=1):
    data = path.read_bytes().decode("utf-8")
    if data.count(old) != count:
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
        path.write_bytes(Path(__file__).with_name(src).read_bytes().replace(b"\r\n", b"\n"))

    replace(root / R_H, '    QVariantMap vpnSites(RouteMode mode) const;', '''    QVariantMap vpnSites(RouteMode mode) const;
    QVariantMap manualVpnSites(RouteMode mode) const;
    QVariantMap ruManagedState() const;
    void setRuManagedState(const QVariantMap &state);
    bool promoteRuSite(RouteMode mode, const QString &site);''')
    replace(root / R_CPP, 'QVariantMap SecureAppSettingsRepository::vpnSites(RouteMode mode) const\n{\n    return value("Conf/" + routeModeString(mode)).toMap();\n}', '''QVariantMap SecureAppSettingsRepository::manualVpnSites(RouteMode mode) const
{
    return value("Conf/" + routeModeString(mode)).toMap();
}

QVariantMap SecureAppSettingsRepository::ruManagedState() const
{
    return value("Conf/enhancedRuManaged").toMap();
}

void SecureAppSettingsRepository::setRuManagedState(const QVariantMap &state)
{
    if (ruManagedState() == state) return;
    setValue("Conf/enhancedRuManaged", state);
    emit sitesChanged(RouteMode::VpnAllExceptSites);
}

QVariantMap SecureAppSettingsRepository::vpnSites(RouteMode mode) const
{
    const auto manual = manualVpnSites(mode);
#ifdef Q_OS_WIN
    if (mode == RouteMode::VpnAllExceptSites)
        return enhanced::ru::effective(manual, enhanced::ru::decodeManaged(ruManagedState()),
                                       isDynamicDomainRoutingEnabled());
#endif
    return manual;
}

bool SecureAppSettingsRepository::promoteRuSite(RouteMode mode, const QString &site)
{
    if (mode != RouteMode::VpnAllExceptSites || manualVpnSites(mode).contains(site) ||
        !vpnSites(mode).contains(site)) return false;
    return addVpnSite(mode, site, {});
}''')
    # Every ordinary mutation must operate on the manual map, never the union.
    replace(root / R_CPP, 'QVariantMap sites = vpnSites(mode);', 'QVariantMap sites = manualVpnSites(mode);', 2)
    replace(root / R_CPP, 'QVariantMap allSites = replaceExisting ? QVariantMap() : vpnSites(mode);',
        '''if (replaceExisting && mode == RouteMode::VpnAllExceptSites)
        setValue("Conf/enhancedRuManaged", QVariantMap{});
    QVariantMap allSites = replaceExisting ? QVariantMap() : manualVpnSites(mode);''')
    replace(root / R_CPP, 'QVariantMap allSites = vpnSites(mode);', 'QVariantMap allSites = manualVpnSites(mode);')
    replace(root / R_CPP, '''    if (!sites.contains(site))
        return;

    sites.remove(site);
    setVpnSites(mode, sites);
    emit sitesChanged(mode);
}

void SecureAppSettingsRepository::removeAllVpnSites(RouteMode mode)
{
    setVpnSites(mode, QVariantMap());''', '''    bool changed = sites.remove(site) > 0;
    if (mode == RouteMode::VpnAllExceptSites) {
        const auto prior = ruManagedState();
        const auto next = enhanced::ru::encodeManaged(
            enhanced::ru::suppress(enhanced::ru::decodeManaged(prior), site));
        if (prior != next) {
            setValue("Conf/enhancedRuManaged", next);
            changed = true;
        }
    }
    if (!changed) return;
    setVpnSites(mode, sites);
    emit sitesChanged(mode);
}

void SecureAppSettingsRepository::removeAllVpnSites(RouteMode mode)
{
    if (mode == RouteMode::VpnAllExceptSites)
        setValue("Conf/enhancedRuManaged", QVariantMap{});
    setVpnSites(mode, QVariantMap());''')
    # Do not allow restoring an older config to leave the prior managed overlay active.
    replace(root / R_CPP, '    return m_settings->restoreAppConfig(cfg);', '''    if (!m_settings->restoreAppConfig(cfg)) return false;
    const auto restored = QJsonDocument::fromJson(cfg).object();
    if (!restored.contains("Conf/enhancedRuManaged"))
        setValue("Conf/enhancedRuManaged", QVariantMap{});
    return true;''')
    for file, inc in ((R_CPP, '#include "secureAppSettingsRepository.h"'), (C_CPP, '#include "ipSplitTunnelingController.h"')):
        replace(root / file, inc, inc + '\n#include "core/utils/enhancedRuManaged.h"')
    replace(root / R_CPP, '#include "core/utils/enhancedRuManaged.h"', '#include "core/utils/enhancedRuManaged.h"\n#include <QJsonDocument>\n#include <QJsonObject>')
    replace(root / C_H, '    QByteArray exportSitesToJson() const;', '''    QByteArray exportSitesToJson() const;
    QVariantMap ruManagedState() const;
    QVariantMap ruManualSites() const;
    void setRuManagedState(const QVariantMap &state);''')
    replace(root / C_CPP, '''    if (existing.contains(hostname) && ips.isEmpty()) {
        return false;
    }''', '''    if (existing.contains(hostname) && ips.isEmpty()) {
        if (m_appSettingsRepository->promoteRuSite(m_currentRouteMode, hostname)) {
            fillSites();
            return true;
        }
        return false;
    }''')
    # Controller model must mirror union after replacement/manual imports.
    replace(root / C_CPP, '''    enhanced::mergeSiteRows(m_sites, sites, replaceExisting);
    m_appSettingsRepository->addVpnSites(m_currentRouteMode, sites, replaceExisting);''', '''    enhanced::mergeSiteRows(m_sites, sites, replaceExisting);
    m_appSettingsRepository->addVpnSites(m_currentRouteMode, sites, replaceExisting);
    fillSites();''')
    replace(root / C_CPP, '    m_appSettingsRepository->setDynamicDomainRoutingEnabled(enabled);', '''    m_appSettingsRepository->setDynamicDomainRoutingEnabled(enabled);
    fillSites();''')
    append(root / C_CPP, '''
QVariantMap IpSplitTunnelingController::ruManagedState() const
{
    return m_appSettingsRepository->ruManagedState();
}

QVariantMap IpSplitTunnelingController::ruManualSites() const
{
    return m_appSettingsRepository->manualVpnSites(RouteMode::VpnAllExceptSites);
}

void IpSplitTunnelingController::setRuManagedState(const QVariantMap &state)
{
    if (m_currentRouteMode != RouteMode::VpnAllExceptSites) return;
    m_appSettingsRepository->setRuManagedState(state);
    fillSites();
}
''')
    replace(root / U_H, '    Q_PROPERTY(bool ruBusy READ ruBusy NOTIFY ruDatabaseChanged)', '''    Q_PROPERTY(bool ruBusy READ ruBusy NOTIFY ruDatabaseChanged)
    Q_PROPERTY(bool ruAutoSync READ ruAutoSync WRITE setRuAutoSync NOTIFY ruDatabaseChanged)
    Q_PROPERTY(bool ruManagedActive READ ruManagedActive NOTIFY ruDatabaseChanged)
    Q_PROPERTY(QString ruSelectionStatus READ ruSelectionStatus NOTIFY ruDatabaseChanged)
    Q_PROPERTY(bool ruPending READ ruPending NOTIFY ruDatabaseChanged)''')
    replace(root / U_H, '    void applyRuDatabase();', '''    void applyRuDatabase();
    bool ruAutoSync() const;
    bool ruManagedActive() const;
    void setRuAutoSync(bool enabled);
    void removeManagedRuDatabase();
    QString ruSelectionStatus() const;
    bool ruPending() const { return m_ruPendingProfile >= 0; }
    void discardPendingRuSync();
    void removeSiteByName(const QString &hostname);''')
    replace(root / U_H, '    void refreshRuIfDue();', '''    void refreshRuIfDue();
    void tryPendingRuSync();
    int m_ruPendingProfile = -1;
    QByteArray m_ruPendingHash;
    bool m_ruPreviewDynamic = false;
    QByteArray m_ruPreviewManual;
    QVariantMap m_ruPreviewState;''')
    replace(root / U_CPP, '#include "core/utils/enhancedRuDatabase.h"', '#include "core/utils/enhancedRuDatabase.h"\n#include "core/utils/enhancedRuManaged.h"')
    replace(root / U_CPP, '    m_ipSplitTunnelingController->setDynamicDomainRoutingEnabled(enabled);\n    emit dynamicDomainRoutingEnabledChanged();', '''    m_ipSplitTunnelingController->setDynamicDomainRoutingEnabled(enabled);
    updateModel();
    emit dynamicDomainRoutingEnabledChanged();
    emit ruDatabaseChanged();''')
    replace(root / U_CPP, '    m_ipSplitTunnelingModel->updateModel(m_ipSplitTunnelingController->getCurrentSites());\n}', '    m_ipSplitTunnelingModel->updateModel(m_ipSplitTunnelingController->getCurrentSites());\n    emit ruDatabaseChanged();\n}', 2)
    replace(root / U_CPP, '    m_ipSplitTunnelingController->removeSites();\n', '    m_ipSplitTunnelingController->removeSites();\n    updateModel();\n')
    replace(root / U_CPP, '        emit finished(tr("Import completed"));', '        updateModel();\n        emit finished(tr("Import completed"));')
    replace(root / U_CPP, '        emit finished(tr("Site removed: %1").arg(hostname));', '        updateModel();\n        emit finished(tr("Site removed: %1").arg(hostname));')
    replace(root / U_CPP, '        emit finished(tr("New site added: %1").arg(hostname));', '        updateModel();\n        emit finished(tr("New site added: %1").arg(hostname));')
    replace(root / U_CPP, '    emit routeModeChanged();', '    updateModel();\n    emit routeModeChanged();')
    replace(root / FIXTURE, '    property bool ruAutoRefresh: false', '''    property bool ruAutoRefresh: false
    property bool ruAutoSync: false
    property bool ruManagedActive: false
    property string ruSelectionStatus: "test selection"
    property bool ruPending: false''')
    # Prevent routing edits after a dialog was opened and connection state changed.
    for signature in ('addSite(QString hostname)', 'removeSites()',
                      'importSites(const QString &fileName, bool replaceExisting)',
                      'toggleSplitTunneling(bool enabled)', 'setRouteMode(int routeMode)',
                      'setDynamicDomainRoutingEnabled(bool enabled)'):
        anchor = 'void IpSplitTunnelingUiController::' + signature + '\n{\n'
        replace(root / U_CPP, anchor, anchor + '''    if (m_ruConnection && !m_ruConnection->canEditRouting()) {
        emit errorOccurred(tr("Disconnect VPN before changing routing rules."));
        return;
    }
''')
    anchor = '    if (m_ipSplitTunnelingController->removeSite(hostname)) {'
    replace(root / U_CPP, anchor, '''    removeSiteByName(hostname);
}

void IpSplitTunnelingUiController::removeSiteByName(const QString &hostname)
{
    if (m_ruConnection && !m_ruConnection->canEditRouting()) {
        emit errorOccurred(tr("Disconnect VPN before changing routing rules."));
        return;
    }
    if (m_ipSplitTunnelingController->removeSite(hostname)) {''')
    # Capture the stable hostname rather than a changing filtered row index.
    replace(root / QML, '                    var headerText = qsTr("Remove ") + url + "?"',
        '                    var selectedHostname = url\n                    var headerText = qsTr("Remove ") + selectedHostname + "?"')
    replace(root / QML, 'IpSplitTunnelingController.removeSite(proxyIpSplitTunnelingModel.mapToSource(index))',
        'IpSplitTunnelingController.removeSiteByName(selectedHostname)')
    replace(root / QML, '    property bool pageEnabled\n', '''    readonly property bool pageEnabled: !ConnectionController.isConnected &&
        !ConnectionController.isConnectionInProgress &&
        !ServersUiController.isDefaultServerDefaultContainerHasSplitTunneling
''')
    replace(root / QML, '''            root.pageEnabled = false
        } else if''', '''        } else if''')
    replace(root / QML, '''            root.pageEnabled = false
        } else {
            root.pageEnabled = true
        }''', '''        }''')
    append(root / CMAKE, '''
add_executable(test_enhanced_ru_managed testEnhancedRuManaged.cpp testEnhancedRuManaged.h)
set_target_properties(test_enhanced_ru_managed PROPERTIES AUTOMOC ON)
target_compile_features(test_enhanced_ru_managed PRIVATE cxx_std_17)
target_include_directories(test_enhanced_ru_managed PRIVATE ../..)
target_link_libraries(test_enhanced_ru_managed PRIVATE Qt6::Core Qt6::Test)
add_test(NAME EnhancedRuManagedTest COMMAND test_enhanced_ru_managed)
''')
    expected = {R_H, R_CPP, C_H, C_CPP, U_H, U_CPP, FIXTURE, CMAKE, QML, *NEW.values()}
    git(root, "add", "--", *sorted(expected))
    if set(git(root, "diff", "--cached", "--name-only").splitlines()) != expected:
        raise RuntimeError("Managed change scope mismatch")
    git(root, "diff", "--cached", "--check")
    git(root, "commit", "-m", "Enhanced: isolate provider-owned rules from manual VPN exclusions")
    if git(root, "status", "--porcelain"):
        raise RuntimeError("Candidate not clean")

if __name__ == "__main__":
    if len(sys.argv) != 2:
        raise SystemExit("Usage: integrate.py CANDIDATE")
    main(Path(sys.argv[1]).resolve())
