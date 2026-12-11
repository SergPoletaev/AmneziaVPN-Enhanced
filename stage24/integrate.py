"""RC10: independent startup preference, visible identity and bulk list actions."""
from pathlib import Path
import re
import subprocess
import sys
import xml.etree.ElementTree as ET
sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "stage21"))
from integrate_brand import translation_add, png

Q="client/ui/qml/Pages2/"
C="client/core/controllers/ipSplitTunnelingController"
U="client/ui/controllers/ipSplitTunnelingUiController"
R="client/core/repositories/secureAppSettingsRepository"
S=Q+"PageSettingsSplitTunneling.qml"
TS="client/translations/amneziavpn_ru_RU.ts"
REPO="https://github.com/SergPoletaev/AmneziaVPN-Enhanced"

def git(root,*args):
    return subprocess.check_output(["git",*args],cwd=root,text=True).strip()

def main(root):
    if git(root,"status","--porcelain"):
        raise RuntimeError("Candidate must be clean")
    changes={}
    def read(p):
        return changes[p] if p in changes else (root/p).read_text(encoding="utf-8")
    def rep(p,a,b,expected=1):
        s=read(p)
        if s.count(a)!=expected:
            raise RuntimeError(f"Unexpected anchor {p}: {a[:110]} ({s.count(a)})")
        changes[p]=s.replace(a,b)
    def cut(p,a,b,replacement=""):
        s=read(p)
        i=s.index(a)
        j=s.index(b,i)
        changes[p]=s[:i]+replacement+s[j:]
    # Internal QApplication applicationName, IPC, keychain, services and
    # install directory deliberately retained for safe migration and rollback.
    rep("client/main.cpp","app.setApplicationDisplayName(APPLICATION_NAME);",
        'app.setApplicationDisplayName(QStringLiteral("VoPreN"));')
    for p in ["client/ui/qml/main2.qml",Q+"PageSettings.qml",Q+"PageSettingsAbout.qml",
              "client/platforms/windows/amneziavpn.rc.in","deploy/installer/qif/controlscript.js"]:
        s=read(p)
        changes[p]=s.replace("Vopren","VoPreN").replace("1.0.0-rc9","1.0.0-rc10").replace("RC9 - TEST VM ONLY","RC10 - TEST VM ONLY")
    tray="client/ui/utils/systemTrayNotificationHandler.cpp"
    changes[tray]=read(tray).replace("APPLICATION_NAME",'QStringLiteral("VoPreN")').replace("QUrl(websiteUrl)",'QUrl(QStringLiteral("'+REPO+'"))')
    rep(tray,"    m_systemTrayIcon.show();",'    m_systemTrayIcon.setToolTip(QStringLiteral("VoPreN"));\n    m_systemTrayIcon.show();')
    notice="client/ui/utils/notificationHandler.cpp"
    changes[notice]=read(notice).replace('tr("AmneziaVPN")','QStringLiteral("VoPreN")').replace('tr("AmneziaVPN notification")','tr("VoPreN notification")')
    # Only display-facing CPack fields. Never change IFW component IDs,
    # service names, or binary names in this transitional RC.
    p="cmake/CPack.cmake"
    s=read(p)
    s,n=re.subn(r"(set\(CPACK_(?:PACKAGE_VENDOR|IFW_PACKAGE_TITLE)\s+)AmneziaVPN(\))",r"\g<1>VoPreN\2",s)
    if n!=2: raise RuntimeError("CPack display field anchors")
    s,n=re.subn(r"(set\(CPACK_PACKAGE_EXECUTABLES\s+AmneziaVPN\s+)AmneziaVPN(\))",r"\g<1>VoPreN\2",s)
    if n!=1: raise RuntimeError("CPack shortcut name")
    s=s.replace('DISPLAY_NAME "Uninstall AmneziaVPN"','DISPLAY_NAME "Удаление VoPreN"')
    # Explicit package display name without altering component IDs.
    s=s.replace("set(CPACK_PACKAGE_VENDOR", 'set(CPACK_PACKAGE_NAME VoPreN)\nset(CPACK_PACKAGE_VENDOR',1)
    s=s.replace('cpack_ifw_configure_component(AmneziaVPN\n', 'cpack_ifw_configure_component(AmneziaVPN\n    DISPLAY_NAME VoPreN\n',1)
    changes[p]=s
    p=Q+"PageSettings.qml"
    cut(p,"            ListItemType {\n                Layout.fillWidth: true\n                Layout.leftMargin: 16\n                Layout.rightMargin: 16\n\n                visible: GC.isDesktop()\n\n                text: qsTr(\"Close application\")","            Item {\n                Layout.preferredHeight: 24")
    p=Q+"PageSettingsApplication.qml"
    rep(p,"                    enabled: SettingsController.autoStartEnabled\n","")
    rep(p,"checked: SettingsController.autoStartEnabled && SettingsController.startMinimized","checked: SettingsController.startMinimized")
    rep(p,'qsTr("Launch application minimized (works with autostart option turned on)")','qsTr("Start in the system tray, independently of automatic startup")')
    cut(p,"                ListItemType {\n                    id: switcherAutoUpdateCheckRow","                ListItemType {\n                    id: labelWithButtonLanguage",
        '''                ListItemType {
                    Layout.fillWidth: true
                    text: qsTr("VoPreN releases")
                    subtitle: qsTr("Manual update check")
                    trailingIconSource: "qrc:/images/controls/chevron-right.svg"
                    onClicked: Qt.openUrlExternally("'''+REPO+'''/releases")
                }

''')
    rep("client/core/controllers/settingsController.cpp",
        "    if (!enable) {\n        toggleStartMinimized(false);\n    }\n","")
    rep("client/core/controllers/settingsController.cpp",
        "#if !defined(Q_OS_ANDROID) && !defined(Q_OS_IOS)\n    if (!isAutoStartEnabled()) {\n        return false;\n    }\n#endif\n","")
    # Keep the persisted mode unchanged for all bulk operations.
    # Destination merge is performed before source removal. Batch suppression
    # of managed rules keeps them excluded after the next database refresh.
    rep(R+".h","    void removeVpnSite(RouteMode mode, const QString &site);",
        """    void removeVpnSite(RouteMode mode, const QString &site);
    void removeVpnSitesBatch(RouteMode mode, const QStringList &keys);""")
    rep(R+".cpp","void SecureAppSettingsRepository::removeAllVpnSites(RouteMode mode)",
        """void SecureAppSettingsRepository::removeVpnSitesBatch(RouteMode mode, const QStringList &keys)
{
    QVariantMap sites = manualVpnSites(mode);
    bool changed = false;
    for (const auto &key : keys)
        changed = sites.remove(key) > 0 || changed;
    if (mode == RouteMode::VpnAllExceptSites) {
        const auto prior = ruManagedState();
        auto state = enhanced::ru::decodeManaged(prior);
        const QSet<QString> managed(state.rules.cbegin(), state.rules.cend());
        QSet<QString> blocked(state.blocked.cbegin(), state.blocked.cend());
        for (const auto &key : keys)
            if (managed.contains(key)) blocked.insert(key);
        state.blocked = QStringList(blocked.cbegin(), blocked.cend());
        state.blocked.sort();
        const auto next = enhanced::ru::encodeManaged(state);
        if (prior != next) {
            setValue("Conf/enhancedRuManaged", next);
            changed = true;
        }
    }
    if (!changed) return;
    setVpnSites(mode, sites);
    emit sitesChanged(mode);
}

void SecureAppSettingsRepository::removeAllVpnSites(RouteMode mode)""")
    rep(C+".h","    void removeSites();","""    void removeSites();
    QStringList currentSiteNames() const;
    bool editSelectedSites(const QStringList &keys, RouteMode expectedMode, const QString &action);""")
    rep(C+".cpp","void IpSplitTunnelingController::removeSites()",
        """QStringList IpSplitTunnelingController::currentSiteNames() const
{
    QStringList keys;
    keys.reserve(m_sites.size());
    for (const auto &site : m_sites) keys.append(site.first);
    return keys;
}

bool IpSplitTunnelingController::editSelectedSites(const QStringList &keys, RouteMode expectedMode, const QString &action)
{
    if (expectedMode != m_currentRouteMode ||
        (expectedMode != RouteMode::VpnAllExceptSites && expectedMode != RouteMode::VpnOnlyForwardSites) ||
        (action != "delete" && action != "copy" && action != "move") ||
        keys.isEmpty()) return false;
    const auto current = m_appSettingsRepository->vpnSites(expectedMode);
    QMap<QString, QStringList> selected;
    for (const auto &key : keys) {
        if (!current.contains(key)) return false;
        selected.insert(key, SecureAppSettingsRepository::siteIpList(current.value(key)));
    }
    if (action != "delete") {
        const auto destination = expectedMode == RouteMode::VpnAllExceptSites
            ? RouteMode::VpnOnlyForwardSites : RouteMode::VpnAllExceptSites;
        m_appSettingsRepository->addVpnSites(destination, selected, false);
        const auto written = m_appSettingsRepository->manualVpnSites(destination);
        for (auto it = selected.cbegin(); it != selected.cend(); ++it)
            if (!written.contains(it.key())) return false;
    }
    if (action != "copy")
        m_appSettingsRepository->removeVpnSitesBatch(expectedMode, selected.keys());
    fillSites();
    return true;
}

void IpSplitTunnelingController::removeSites()""")
    rep(U+".h","    void removeSiteByName(const QString &hostname);",
        """    void removeSiteByName(const QString &hostname);
    QStringList currentSiteNames() const;
    bool editSelectedSites(const QStringList &keys, int expectedMode, const QString &action);""")
    rep(U+".cpp","void IpSplitTunnelingUiController::removeSiteByName(const QString &hostname)",
        """QStringList IpSplitTunnelingUiController::currentSiteNames() const
{
    return m_ipSplitTunnelingController->currentSiteNames();
}

bool IpSplitTunnelingUiController::editSelectedSites(const QStringList &keys, int expectedMode, const QString &action)
{
    if (!m_ruConnection || !m_ruConnection->canEditRouting() || m_ruBusy) {
        emit errorOccurred(tr("Disconnect VPN before changing routing rules."));
        return false;
    }
    if (!m_ipSplitTunnelingController->editSelectedSites(keys, static_cast<amnezia::RouteMode>(expectedMode), action)) {
        emit errorOccurred(tr("The list changed or the operation failed. Select the entries again."));
        updateModel();
        return false;
    }
    updateModel();
    emit finished(tr("Selected entries processed"));
    return true;
}

void IpSplitTunnelingUiController::removeSiteByName(const QString &hostname)""")
    # Selection keyed by hostname, not transient proxy/delegate index. Select
    # all explicitly targets the entire edited list, including filtered rows.
    rep(S,"    id: root\n","""    id: root
    property var selection: ({})
    property int selectionRevision: 0
    property int selectedCount: 0
    function isSelected(host) {
        var revision = selectionRevision
        return selection["@" + host] === true
    }
    function toggleSelected(host) {
        var key = "@" + host
        if (selection[key]) { delete selection[key]; selectedCount-- }
        else { selection[key] = true; selectedCount++ }
        selectionRevision++
    }
    function clearSelection() {
        selection = ({})
        selectedCount = 0
        selectionRevision++
    }
    function selectAllSites() {
        var names = IpSplitTunnelingController.currentSiteNames()
        var next = ({})
        for (var i = 0; i < names.length; ++i) next["@" + names[i]] = true
        selection = next
        selectedCount = names.length
        selectionRevision++
    }
    function selectedNames() {
        return Object.keys(selection).map(function(key) { return key.substring(1) })
    }
    function performBulk(action) {
        var keys = selectedNames()
        var mode = IpSplitTunnelingController.routeMode
        if (keys.length === 0) return
        var run = function() {
            if (IpSplitTunnelingController.editSelectedSites(keys, mode, action))
                root.clearSelection()
        }
        if (action === "copy") run()
        else Dialogs.askQuestion(action === "delete" ? qsTr("Delete selected entries?") : qsTr("Move selected entries to the other list?"),
                                 qsTr("Selected: %1").arg(keys.length), qsTr("Continue"), qsTr("Cancel"), run, function() {})
    }
    onPageEnabledChanged: if (!pageEnabled) clearSelection()
""")
    rep(S,"                    function onRouteModeChanged() {\n                        modeSelector.currentIndex = root.routeModeIndex",
        "                    function onRouteModeChanged() {\n                        root.clearSelection()\n                        modeSelector.currentIndex = root.routeModeIndex")
    rep(S,"                text: root.routeModes[modeSelector.currentIndex].name",
        "                text: root.routeModes[modeSelector.currentIndex].name") # exact gate
    rep(S,"        delegate: Item {",
        """        delegate: Item {""")
    # Existing single-delete delegate becomes selectable; no source index assumptions.
    s=read(S)
    start=s.index('                trailingIconSource: "qrc:/images/controls/trash.svg"',s.index("        delegate: Item {"))
    end=s.index("\n            }\n        }\n    }\n\n    AddSitePanel",start)
    changes[S]=s[:start]+'''                onClicked: root.toggleSelected(url)
                CheckBox {
                    id: selectedBox
                    Accessible.name: qsTr("Select entry") + " " + url
                    checked: root.isSelected(url)
                    onClicked: {
                        root.toggleSelected(url)
                        checked = Qt.binding(function() { return root.isSelected(url) })
                    }
                }'''+s[end:]
    rep(S,"            id: addImportedSitesButton",
        """            text: qsTr("Select entire list")
            enabled: root.pageEnabled
            onClicked: { moreActionsMenu.close(); root.selectAllSites() }
        }
        PopupMenuItemType {
            text: qsTr("Clear selection")
            enabled: root.selectedCount > 0
            onClicked: { moreActionsMenu.close(); root.clearSelection() }
        }
        PopupMenuItemType {
            text: qsTr("Copy selected to clipboard")
            enabled: root.selectedCount > 0
            onClicked: {
                moreActionsMenu.close()
                GC.copyToClipBoard(root.selectedNames().join("\\n"))
            }
        }
        PopupMenuItemType {
            text: qsTr("Copy selected to other list")
            enabled: root.pageEnabled && root.selectedCount > 0
            onClicked: { moreActionsMenu.close(); root.performBulk("copy") }
        }
        PopupMenuItemType {
            text: qsTr("Move selected to other list")
            enabled: root.pageEnabled && root.selectedCount > 0
            onClicked: { moreActionsMenu.close(); root.performBulk("move") }
        }
        PopupMenuItemType {
            text: qsTr("Delete selected")
            destructive: true
            enabled: root.pageEnabled && root.selectedCount > 0
            onClicked: { moreActionsMenu.close(); root.performBulk("delete") }
        }
        PopupMenuSeparatorType {}
        PopupMenuItemType {
            id: addImportedSitesButton""")
    rep(S,"        placeholderText: qsTr(\"website or IP\")",
        """        placeholderText: root.selectedCount > 0 ? qsTr("Selected: %1").arg(root.selectedCount) : qsTr("website or IP")""")
    # Additional visible strings identified by the Stage24 source inventory.
    # Technical format identifiers and actual third-party provider names remain.
    extra = {
        "PageSettingsApiNativeConfigs": {
            "Save AmneziaVPN config": ("Save VPN configuration", "Сохранить конфигурацию VPN"),
        },
        "PageSettingsApiSubscriptionKey": {
            "Save AmneziaVPN config": ("Save VPN configuration", "Сохранить конфигурацию VPN"),
            "To read the QR code in the Amnezia app, tap + in the main menu → 'QR code'":
                ("To read the QR code in VoPreN, tap + in the main menu → 'QR code'", "Для считывания QR-кода в VoPreN нажмите «+» в главном меню и выберите «QR-код»."),
        },
        "PageShare": {
            "Save AmneziaVPN config": ("Save VPN configuration", "Сохранить конфигурацию VPN"),
            "For the AmneziaVPN app": ("VoPreN / compatible VPN client (.vpn)", "VoPreN / совместимый VPN-клиент (.vpn)"),
        },
        "PageShareConnection": {
            "Save AmneziaVPN config": ("Save VPN configuration", "Сохранить конфигурацию VPN"),
            "To read the QR code in the Amnezia app, tap + in the main menu → 'QR code'":
                ("To read the QR code in VoPreN, tap + in the main menu → 'QR code'", "Для считывания QR-кода в VoPreN нажмите «+» в главном меню и выберите «QR-код»."),
        },
        "PageSetupWizardConfigSource": {
            "Configure Amnezia VPN on your own server": ("Configure VPN on your own server", "Настройте VPN на собственном сервере"),
            "Site Amnezia": ("Upstream project website", "Сайт исходного проекта"),
        },
        "PageSetupWizardInstalling": {
            "Amnezia has detected that your server is currently ": ("VoPreN has detected that your server is currently ", "VoPreN обнаружил, что ваш сервер сейчас "),
            "busy installing other software. Amnezia installation ": ("busy installing other software. VPN installation ", "занят установкой другого ПО. Установка VPN "),
        },
    }
    for ctx, pairs in extra.items():
        path = Q+ctx+".qml"
        for old,(new,ru) in pairs.items():
            rep(path, 'qsTr("'+old+'")', 'qsTr("'+new+'")')
    for ctx in ("PageShare","PageShareConnection"):
        path=Q+ctx+".qml"
        changes[path]=read(path).replace('"amnezia_config"','"vopren_config"').replace('"amnezia_for_', '"vopren_for_')
    # Show a separate compact selection bar; avoid an oversized 12-item
    # popup on the narrow Windows window. Menu operations remain available.
    rep(S, '            SegmentedControlType {\n                id: modeSelector', '''            RowLayout {
                Layout.fillWidth: true
                Layout.leftMargin: 16
                Layout.rightMargin: 16
                CheckBox {
                    text: qsTr("Select entire list")
                    enabled: root.pageEnabled
                    checked: root.allSitesSelected
                    onClicked: {
                        if (checked) root.selectAllSites()
                        else root.clearSelection()
                        checked = Qt.binding(function() { return root.allSitesSelected })
                    }
                }
                Item { Layout.fillWidth: true }
                BodyTextType {
                    text: qsTr("Selected: %1").arg(root.selectedCount)
                    color: AmneziaStyle.color.textSecondary
                }
            }

            SegmentedControlType {
                id: modeSelector''')
    rep(S,"    property int selectedCount: 0","    property int selectedCount: 0\n    property bool allSitesSelected: false")
    rep(S,"        selectionRevision++\n    }\n    function clearSelection()", "        allSitesSelected = false\n        selectionRevision++\n    }\n    function clearSelection()")
    rep(S,"        selectedCount = 0\n        selectionRevision++", "        selectedCount = 0\n        allSitesSelected = false\n        selectionRevision++")
    rep(S,"        selectedCount = names.length\n        selectionRevision++", "        selectedCount = names.length\n        allSitesSelected = names.length > 0\n        selectionRevision++")
    rep(S,'        placeholderText: root.selectedCount > 0 ? qsTr("Selected: %1").arg(root.selectedCount) : qsTr("website or IP")','        placeholderText: qsTr("website or IP")')
    # Refresh the cached initial status once on page entry, after translator
    # setup. Do not perform network requests or discard an active download.
    rep(U+".h","    QStringList currentSiteNames() const;", "    QStringList currentSiteNames() const;\n    void refreshInitialRuStatus();")
    rep(U+".cpp","QStringList IpSplitTunnelingUiController::currentSiteNames() const",
        """void IpSplitTunnelingUiController::refreshInitialRuStatus()
{
    if (!m_ruBusy && m_ruStatus == QStringLiteral("No validated database in cache"))
        updateRuStatus();
}

QStringList IpSplitTunnelingUiController::currentSiteNames() const""")
    rep(S,"    Component.onCompleted: {","    Component.onCompleted: {\n        IpSplitTunnelingController.refreshInitialRuStatus()")
    # Automatic synchronization follows the selected routing mode, not the
    # list that happened to be opened last. Never activate it automatically.
    p=U+".cpp"
    s=read(p)
    s,n=re.subn(r'm_ipSplitTunnelingController->getRouteMode\(\)(?= [!=]= amnezia::RouteMode::VpnAllExceptSites)', 'm_ipSplitTunnelingController->activeRouteMode()', s)
    if n < 3: raise RuntimeError("Managed database mode anchors")
    changes[p]=s
    # Real QML fixture: check list selection, clear, and mode separation.
    p="client/tests/domainRouting/testDomainRoutingQml.cpp"
    rep(p,"    property int activeRouteMode: 2","""    property int activeRouteMode: 2
    function refreshInitialRuStatus() {}
    function currentSiteNames() { return ["one.example", "two.example", "three.example"] }
    function editSelectedSites(keys, expectedMode, action) {
        return expectedMode === routeMode && keys.length > 0
    }""")
    rep(p,'    QObject *toggle = page->findChild<QObject *>(QStringLiteral("domainRoutingSwitch"));',
        '''    QVERIFY(QMetaObject::invokeMethod(page.data(), "selectAllSites"));
    QCOMPARE(page->property("selectedCount").toInt(), 3);
    QCOMPARE(controller->property("activeRouteMode").toInt(), 2);
    QVERIFY(QMetaObject::invokeMethod(page.data(), "clearSelection"));
    QCOMPARE(page->property("selectedCount").toInt(), 0);
    QVERIFY(QMetaObject::invokeMethod(page.data(), "toggleSelected", Q_ARG(QVariant, QVariant(QStringLiteral("one.example")))));
    QCOMPARE(page->property("selectedCount").toInt(), 1);
    QVERIFY(QMetaObject::invokeMethod(page.data(), "toggleSelected", Q_ARG(QVariant, QVariant(QStringLiteral("one.example")))));
    QCOMPARE(page->property("selectedCount").toInt(), 0);
    QObject *toggle = page->findChild<QObject *>(QStringLiteral("domainRoutingSwitch"));''')
    # Verify each copied IP is retained before deleting any source entry.
    rep(C+".cpp", "        for (auto it = selected.cbegin(); it != selected.cend(); ++it)\n            if (!written.contains(it.key())) return false;",
        """        for (auto it = selected.cbegin(); it != selected.cend(); ++it) {
            if (!written.contains(it.key())) return false;
            const auto retained = SecureAppSettingsRepository::siteIpList(written.value(it.key()));
            for (const auto &ip : it.value())
                if (!retained.contains(ip)) return false;
        }""")
    # Explicit translation dictionary; update existing unfinished entries too,
    # rather than creating duplicate TS entries.
    messages={
        "PageSettingsSplitTunneling":{
            "Dynamic domains and wildcards":"Динамические домены и маски",
            "WireGuard / AmneziaWG on Windows. Applies after reconnecting.":"Для WireGuard / AmneziaWG в Windows. Применяется после переподключения.",
            "Keeps domains current and matches subdomains with *.example.com. Uses a local TCP/UDP handler; IPv6 destinations and remote ping are not supported. App rules match executable paths, not child processes. Secure DNS settings are not changed; encrypted DNS with hidden hostnames can prevent domain matching.":"Обновляет IP-адреса доменов и учитывает поддомены по маскам *.example.com. Использует локальный обработчик TCP/UDP. Адреса IPv6 и удалённый ping не поддерживаются. Правила приложений учитывают путь к EXE, но не дочерние процессы. Настройки защищённого DNS не меняются; шифрование DNS может мешать распознаванию доменов.",
            "Select entire list":"Выделить весь список","Clear selection":"Снять выделение",
            "Copy selected to clipboard":"Копировать выделенное в буфер обмена",
            "Copy selected to other list":"Копировать выделенное в другой список",
            "Move selected to other list":"Переместить выделенное в другой список",
            "Delete selected":"Удалить выделенное","Delete selected entries?":"Удалить выделенные записи?",
            "Move selected entries to the other list?":"Переместить выделенные записи в другой список?",
            "Selected: %1":"Выделено: %1","Select entry":"Выбрать запись"},
        "IpSplitTunnelingUiController":{"No validated database in cache":"Нет проверенной базы в кэше",
            "The list changed or the operation failed. Select the entries again.":"Список изменился или операция не выполнена. Выделите записи заново.",
            "Selected entries processed":"Операция с выделенными записями завершена"},
        "PageSettingsApplication":{"Start in the system tray, independently of automatic startup":"Запускать в системном трее независимо от автозапуска",
            "VoPreN releases":"Релизы VoPreN","Manual update check":"Ручная проверка обновлений"},
        "NotificationHandler":{"VoPreN notification":"Уведомление VoPreN"},
    }
    for ctx,pairs in extra.items():
        messages.setdefault(ctx,{}).update({new:ru for new,ru in pairs.values()})
    ts=read(TS).replace("Vopren","VoPreN")
    tree=ET.fromstring(ts)
    contexts={c.findtext("name"):c for c in tree.findall("context")}
    # Qt TS contexts can contain an obsolete variant. Update existing live
    # messages or append if absent, retaining source placeholders.
    for ctx, vals in messages.items():
        c=contexts.get(ctx)
        if c is None:
            c=ET.SubElement(tree,"context")
            ET.SubElement(c,"name").text=ctx
        for src,dst in vals.items():
            matches=[m for m in c.findall("message") if m.findtext("source")==src]
            if not matches:
                m=ET.SubElement(c,"message"); ET.SubElement(m,"source").text=src; matches=[m]
            for m in matches:
                tr=m.find("translation")
                if tr is None: tr=ET.SubElement(m,"translation")
                tr.attrib.pop("type",None); tr.text=dst
    # QtTest may have no captured console on Windows. Always produce durable
    # text/XML results for the live domain routing suite; no changes to assertions.
    rep("client/tests/domainRouting/CMakeLists.txt",
        "add_test(NAME DomainRoutingTest COMMAND test_domain_routing)",
        """add_test(NAME DomainRoutingTest COMMAND test_domain_routing
    -o "\${CMAKE_CURRENT_BINARY_DIR}/DomainRoutingTest.txt,txt"
    -o "\${CMAKE_CURRENT_BINARY_DIR}/DomainRoutingTest.xml,xml")""".replace("\\$", "$"))
    # Restore exact source keys after the Stage21 brand casing update.
    ET.indent(tree,space="    ")
    changes[TS]='<?xml version="1.0" encoding="utf-8"?>\n<!DOCTYPE TS>\n'+ET.tostring(tree,encoding="unicode")+"\n"
    # Preserve existing unchanged lines, but strip trailing whitespace from
    # newly generated/modified lines (including TS serialization).
    from difflib import SequenceMatcher
    for p,s in changes.items():
        original = (root/p).read_text(encoding="utf-8").splitlines(keepends=True)
        revised = s.splitlines(keepends=True)
        for tag, _, _, j1, j2 in SequenceMatcher(None, original, revised, autojunk=False).get_opcodes():
            if tag in ("insert", "replace"):
                for j in range(j1, j2):
                    line = revised[j]
                    revised[j] = line.rstrip(" \t\r\n") + ("\n" if line.endswith("\n") else "")
        (root/p).write_bytes("".join(revised).encode("utf-8"))
    asset="client/images/tray/application.png"
    (root/asset).write_bytes(png(32,(74,222,128)))
    git(root,"add","--",*sorted(list(changes)+[asset]))
    # Do not suppress the diagnostic output on whitespace failure.
    subprocess.run(["git","diff","--cached","--check"], cwd=root, check=True)
    git(root,"-c","user.name=VoPreN integration","-c","user.email=integration@example.invalid","commit","-m","VoPreN RC10: display identity, startup preference, bulk selection and Russian text")
    print(git(root,"show","--stat","--oneline","HEAD"))

if __name__=="__main__":
    main(Path(sys.argv[1]).resolve())
