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
