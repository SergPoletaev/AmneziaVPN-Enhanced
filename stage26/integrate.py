"""VoPreN release preparation: targeted UI corrections and installer identity.
Internal protocol/settings/service IDs are not blindly replaced.
"""
from pathlib import Path
import re, subprocess, sys, json, xml.etree.ElementTree as ET
Q="client/ui/qml/"
P=Q+"Pages2/"
C=Q+"Controls2/"
S=P+"PageSettingsSplitTunneling.qml"
A=P+"PageSettingsAppSplitTunneling.qml"
AC="client/core/controllers/appSplitTunnelingController"
AU="client/ui/controllers/appSplitTunnelingUiController"
M="client/ui/models/appSplitTunnelingModel"
TS="client/translations/amneziavpn_ru_RU.ts"
CTRL="deploy/installer/qif/controlscript.js"
COMP="deploy/installer/qif/componentscript.js"
def git(root,*args):
    return subprocess.check_output(["git",*args],cwd=root,text=True).strip()
def main(root):
    if git(root,"status","--porcelain"): raise RuntimeError("Expected clean source")
    changes={}
    def read(p):
        return changes[p] if p in changes else (root/p).read_text(encoding="utf-8")
    def rep(p,a,b):
        s=read(p)
        if s.count(a)!=1: raise RuntimeError(f"Unexpected anchor: {p}: {a[:100]}")
        changes[p]=s.replace(a,b)
    # Global control styling. Only checked switches are green, independent
    # of connection status and checked navigation.
    p=C+"SwitchType.qml"
    rep(p,"border.color: root.checked ? AmneziaStyle.color.accentDark : AmneziaStyle.color.borderSoft","border.color: root.checked ? AmneziaStyle.color.connectionActive : AmneziaStyle.color.borderSoft")
    rep(p,"color: AmneziaStyle.color.bgSurfaceAlt","color: root.checked ? Qt.rgba(0.29, 0.87, 0.50, 0.14) : AmneziaStyle.color.bgSurfaceAlt")
    rep(p,"color: AmneziaStyle.color.accentLight","color: AmneziaStyle.color.connectionActive")
    rep(p,"color: root.checked ? AmneziaStyle.color.accentLight : AmneziaStyle.color.iconSecondary","color: root.checked ? AmneziaStyle.color.connectionActive : AmneziaStyle.color.iconSecondary")
    # Use existing themed checkbox, no platform-native block. Add compact mode
    # without shrinking existing checkbox hit targets in other pages.
    p=C+"CheckBoxType.qml"
    rep(p,"    property string descriptionText","    property string descriptionText\n    property bool compact: false")
    rep(p,"    spacing: 12","    spacing: root.compact ? 6 : 12")
    rep(p,"        implicitWidth: 40\n        implicitHeight: 40","        implicitWidth: root.compact ? 28 : 40\n        implicitHeight: root.compact ? 28 : 40")
    rep(p,"            width: 24\n            height: 24\n            radius: 4","            width: root.compact ? 17 : 24\n            height: width\n            radius: 4")
    rep(p,"            border.color: root.checked ? AmneziaStyle.color.accentDark : AmneziaStyle.color.borderBold","            border.color: root.checked ? AmneziaStyle.color.connectionActive : AmneziaStyle.color.borderBold")
    a=read(p)
    start=a.index("id: check")
    end=a.index("FocusRingType",start)
    block=a[start:end]
    block,n=re.subn(r"\bwidth:\s*24\b","width: root.compact ? 16 : 24",block)
    if n!=1: raise RuntimeError("Check icon width")
    block,n=re.subn(r"\bheight:\s*24\b","height: width",block)
    if n!=1: raise RuntimeError("Check icon height")
    changes[p]=a[:start]+block+a[end:]
    rep(p,"            color: AmneziaStyle.color.accentLight","            color: AmneziaStyle.color.connectionActive")
    # Add leading-content slot to the common ListItem, leave original icon
    # and trailing controls intact for every other caller.
    p=C+"ListItemType.qml"
    rep(p,"    default property alias trailingContent: trailingSlot.data","    property alias leadingContent: leadingCustom.data\n    default property alias trailingContent: trailingSlot.data")
    rep(p,"        spacing: root.spacing\n\n        Item {","        spacing: root.spacing\n\n        RowLayout {\n            id: leadingCustom\n            spacing: 0\n            visible: children.length > 0\n        }\n\n        Item {")
    p=S
    rep(p,"                CheckBox {\n                    id: selectedBox","                leadingContent: CheckBoxType {\n                    compact: true\n                    id: selectedBox")
    rep(p,'                    text: qsTr("Select entire list")','                    text: qsTr("Select entire list")')
    rep(p,'                CheckBox {\n                    text: qsTr("Select entire list")','                CheckBoxType {\n                    compact: true\n                    text: qsTr("Select entire list")')
    rep(p,"                onClicked: root.toggleSelected(url)","""                onClicked: root.toggleSelected(url)
                IconButtonType {
                    size: IconButtonType.Small
                    icon.source: "qrc:/images/controls/trash.svg"
                    Accessible.name: qsTr("Remove ") + url
                    onClicked: {
                        var host = url
                        var mode = IpSplitTunnelingController.routeMode
                        Dialogs.askQuestion(qsTr("Remove ") + host + "?", "", qsTr("Continue"), qsTr("Cancel"),
                            function() {
                                if (IpSplitTunnelingController.editSelectedSites([host], mode, "delete"))
                                    root.clearSelection()
                            }, function() {})
                    }
                }""")
    # Application list model: visible appName is not a unique identity.
    # Use native path / package ID for bulk operations, never a filtered row index.
    rep(M+".h","        PackageAppIconRole","        PackageAppIconRole,\n        AppKeyRole")
    rep(M+".cpp","        default: {","        case AppKeyRole: {\n            const auto &app = m_apps.at(index.row());\n            return app.packageName.isEmpty() ? app.appPath : app.packageName;\n        }\n        default: {")
    rep(M+".cpp",'    roles[AppPathRole] = "appPath";','    roles[AppPathRole] = "appPath";\n    roles[AppKeyRole] = "appKey";')
    rep(AC+".h","    void clearAppsList();","    void clearAppsList();\n    QStringList appKeys() const;\n    bool removeAppsByKey(const QStringList &keys, AppsRouteMode mode);")
    rep(AC+".cpp","void AppSplitTunnelingController::clearAppsList()","""QStringList AppSplitTunnelingController::appKeys() const
{
    QStringList keys;
    for (const auto &app : m_apps)
        keys.append(app.packageName.isEmpty() ? app.appPath : app.packageName);
    return keys;
}

bool AppSplitTunnelingController::removeAppsByKey(const QStringList &keys, AppsRouteMode mode)
{
    if (mode != m_currentRouteMode || keys.isEmpty()) return false;
    const auto existing = appKeys();
    for (const auto &key : keys)
        if (key.isEmpty() || !existing.contains(key)) return false;
    for (int i = m_apps.size() - 1; i >= 0; --i)
        if (keys.contains(existing.at(i))) m_apps.removeAt(i);
    m_appSettingsRepository->setVpnApps(m_currentRouteMode, m_apps);
    return true;
}

void AppSplitTunnelingController::clearAppsList()""")
    rep(AU+".h","    void removeApp(const int index);","    void removeApp(const int index);\n    QStringList appKeys() const;\n    bool removeAppsByKey(const QStringList &keys, int mode);")
    rep(AU+".cpp","void AppSplitTunnelingUiController::toggleSplitTunneling(bool enabled)","""QStringList AppSplitTunnelingUiController::appKeys() const
{
    return m_appSplitTunnelingController->appKeys();
}

bool AppSplitTunnelingUiController::removeAppsByKey(const QStringList &keys, int mode)
{
    if (!m_appSplitTunnelingController->removeAppsByKey(keys, static_cast<amnezia::AppsRouteMode>(mode))) {
        emit errorOccurred(tr("The list changed or the operation failed. Select the entries again."));
        return false;
    }
    updateModel();
    emit finished(tr("Selected entries processed"));
    return true;
}

void AppSplitTunnelingUiController::toggleSplitTunneling(bool enabled)""")
    p=A
    a=read(p)
    start=a.index("    property bool pageEnabled")
    end=a.index("    readonly property var routeModes:",start)
    changes[p]=a[:start]+'''    readonly property bool pageEnabled: !ConnectionController.isConnected && !ConnectionController.isConnectionInProgress
    property var selection: ({})
    property int revision: 0
    property int selectedCount: 0
    property bool allSelected: false
    function selected(key) { var r = revision; return selection["@" + key] === true }
    function toggleKey(key) {
        if (!pageEnabled || !key) return
        var k = "@" + key
        if (selection[k]) { delete selection[k]; selectedCount-- }
        else { selection[k] = true; selectedCount++ }
        allSelected = false
        revision++
    }
    function clearSelection() {
        selection = ({})
        selectedCount = 0
        allSelected = false
        revision++
    }
    function selectAll() {
        var keys = AppSplitTunnelingController.appKeys()
        var next = ({})
        for (var i = 0; i < keys.length; i++) if (keys[i]) next["@" + keys[i]] = true
        selection = next
        selectedCount = Object.keys(next).length
        allSelected = selectedCount > 0
        revision++
    }
    function selectedKeys() { return Object.keys(selection).map(function(k) { return k.substring(1) }) }
    function removeKeys(keys) {
        if (!pageEnabled || keys.length === 0) return
        var mode = AppSplitTunnelingController.routeMode
        Dialogs.askQuestion(qsTr("Delete selected entries?"), qsTr("Selected: %1").arg(keys.length),
                            qsTr("Continue"), qsTr("Cancel"), function() {
            if (root.pageEnabled && AppSplitTunnelingController.removeAppsByKey(keys, mode))
                root.clearSelection()
        }, function() {})
    }
    onPageEnabledChanged: if (!pageEnabled) clearSelection()

'''+a[end:]
    rep(p,"                    function onRouteModeChanged() {\n                        modeSelector.currentIndex","                    function onRouteModeChanged() {\n                        root.clearSelection()\n                        modeSelector.currentIndex")
    rep(p,"            NotificationType {","""            RowLayout {
                Layout.fillWidth: true
                Layout.leftMargin: 16
                Layout.rightMargin: 16
                CheckBoxType {
                    compact: true
                    text: qsTr("Select entire list")
                    enabled: root.pageEnabled
                    checked: root.allSelected
                    onClicked: {
                        if (checked) root.selectAll()
                        else root.clearSelection()
                        checked = Qt.binding(function() { return root.allSelected })
                    }
                }
                Item { Layout.fillWidth: true }
                SmallTextType { text: qsTr("Selected: %1").arg(root.selectedCount) }
                IconButtonType {
                    size: IconButtonType.Small
                    icon.source: "qrc:/images/controls/copy.svg"
                    Accessible.name: qsTr("Copy selected to clipboard")
                    enabled: root.selectedCount > 0
                    onClicked: GC.copyToClipBoard(root.selectedKeys().join("\\n"))
                }
                IconButtonType {
                    size: IconButtonType.Small
                    icon.source: "qrc:/images/controls/trash.svg"
                    Accessible.name: qsTr("Delete selected")
                    enabled: root.pageEnabled && root.selectedCount > 0
                    onClicked: root.removeKeys(root.selectedKeys())
                }
            }

            NotificationType {""")
    a=read(p)
    start=a.index('                trailingIconSource: "qrc:/images/controls/trash.svg"',a.index("        delegate: Item"))
    end=a.index("\n            }\n        }\n    }\n\n    Rectangle",start)
    changes[p]=a[:start]+'''                enabled: root.pageEnabled
                onClicked: root.toggleKey(appKey)
                leadingContent: CheckBoxType {
                    compact: true
                    Accessible.name: qsTr("Select entry") + " " + appPath
                    checked: root.selected(appKey)
                    onClicked: {
                        root.toggleKey(appKey)
                        checked = Qt.binding(function() { return root.selected(appKey) })
                    }
                }
                IconButtonType {
                    size: IconButtonType.Small
                    icon.source: "qrc:/images/controls/trash.svg"
                    Accessible.name: qsTr("Remove ") + appPath
                    onClicked: root.removeKeys([appKey])
                }'''+a[end:]
    # IFW's Name, not CPACK_PACKAGE_NAME, is the registry product name.
    # Decouple visible name from legacy Windows binary/service names.
    p="cmake/CPack.cmake"
    a=read(p)
    a,n=re.subn(r"(set\(CPACK_IFW_PACKAGE_NAME\s+)AmneziaVPN(\))",r"\g<1>VoPreN\2",a)
    if n!=1: raise RuntimeError("IFW Name anchor")
    a=a.replace("set(CPACK_PACKAGE_VERSION           "+chr(36)+"{AMNEZIAVPN_VERSION})","set(CPACK_PACKAGE_VERSION           1.0.0)")
    a=a.replace("    VERSION "+chr(36)+"{AMNEZIAVPN_VERSION}","    VERSION 1.0.0")
    # Preserve tested path; migrate physical service/exe identities only with
    # separate compatibility/rollback validation. IFW app icon is brand-specific.
    a=a.replace("set(CPACK_IFW_PACKAGE_TITLE", "set(CPACK_IFW_PACKAGE_ICON "+chr(36)+"{CMAKE_SOURCE_DIR}/client/images/app.ico)\nset(CPACK_IFW_PACKAGE_TITLE",1)
    changes[p]=a
    for p in (CTRL,COMP):
        rep(p,'return appName() + ".exe";','return "AmneziaVPN.exe"; // legacy installed binary, not display name')
    rep(COMP,'return (appName() + "-service")','return "AmneziaVPN-service" // legacy service identity')
    # Expose a maintenance shortcut instead of expecting users to guess an EXE.
    rep(COMP,'        if (!vcRuntimeIsInstalled()) {','''        component.addElevatedOperation("CreateShortcut", "@TargetDir@/maintenancetool.exe",
                                       installer.value("AllUsersStartMenuProgramsPath") + "/VoPreN - Maintenance.lnk",
                                       "workingDirectory=@TargetDir@", "iconPath=@TargetDir@/AmneziaVPN.exe", "iconId=0");

        if (!vcRuntimeIsInstalled()) {''')
    # Maintenance controller must not auto-advance an interactive uninstaller
    # and must not dereference absent IFW widgets (CLI purge remains supported).
    rep(CTRL,'            widget.findChild("PackageManagerRadioButton").visible = false;\n            widget.findChild("UpdaterRadioButton").visible = false;',
        '''            var packageRadio = widget.findChild("PackageManagerRadioButton");
            var updateRadio = widget.findChild("UpdaterRadioButton");
            if (packageRadio) packageRadio.visible = false;
            if (updateRadio) updateRadio.visible = false;''')
    rep(CTRL,'Controller.prototype.PerformInstallationPageCallback = function()\n{\n    gui.clickButton(buttons.NextButton);','Controller.prototype.PerformInstallationPageCallback = function()\n{\n    if (!installer.isUninstaller()) gui.clickButton(buttons.NextButton);')
    # Explicit branding and attribution, not a rebranding of third-party
    # service credentials. Display alias only; saved server name untouched.
    p=Q+"Components/HomeServerSummary.qml"
    rep(p,"text: ServersUiController.defaultServerName",
        'text: ServersUiController.defaultServerName === "Amnezia Premium" ? qsTr("Premium subscription (external provider)") : ServersUiController.defaultServerName')
    p=P+"PageSettingsAbout.qml"
    a=read(p).replace("VoPreN 1.0.0-rc10 (\" + SettingsController.getAppVersion() + \")","VoPreN 1.0.0 RC11")
    changes[p]=a
    changes[CTRL]=read(CTRL).replace("RC10 - TEST VM ONLY","RC11 - TEST VM ONLY")
    # The standalone QML fixture previously used a native CheckBox. Themed
    # CheckBoxType loads check.svg even when the box is unchecked. Register
    # actual assets in the fixture, not dummy images or warning suppression.
    p="client/tests/domainRouting/CMakeLists.txt"
    rep(p,"FILES ../../images/controls/plus.svg ../../images/controls/arrow-left.svg ../../images/controls/more-vertical.svg",
        "FILES ../../images/controls/plus.svg ../../images/controls/arrow-left.svg ../../images/controls/more-vertical.svg\n"
        "          ../../images/controls/check.svg ../../images/controls/trash.svg ../../images/controls/copy.svg")
    rep(p,"add_test(NAME DomainRoutingQmlTest COMMAND test_domain_routing_qml)",
        'add_test(NAME DomainRoutingQmlTest COMMAND test_domain_routing_qml -o "'+chr(36)+'{CMAKE_CURRENT_BINARY_DIR}/DomainRoutingQmlTest.txt,txt" -o "'+chr(36)+'{CMAKE_CURRENT_BINARY_DIR}/DomainRoutingQmlTest.xml,xml")')
    # Name the actual select-all control so the fixture exercises the new
    # themed indicator and not only the page's Javascript selection methods.
    rep(S,'                CheckBoxType {\n                    compact: true\n                    text: qsTr("Select entire list")',
        '                CheckBoxType {\n                    objectName: "selectAllSitesCheckBox"\n                    compact: true\n                    text: qsTr("Select entire list")')
    p="client/tests/domainRouting/testDomainRoutingQml.cpp"
    rep(p,"#include <QQmlComponent>","#include <QQmlComponent>\n#include <QFile>\n#include <QColor>")
    rep(p,'    QVERIFY(QMetaObject::invokeMethod(page.data(), "selectAllSites"));',
        '''    QVERIFY(QFile::exists(QStringLiteral(":/images/controls/check.svg")));
    QObject *selectAll = page->findChild<QObject *>(QStringLiteral("selectAllSitesCheckBox"));
    QVERIFY(selectAll);
    QVERIFY(selectAll->property("compact").toBool());
    QVERIFY(!selectAll->property("checked").toBool());
    QVERIFY(QMetaObject::invokeMethod(page.data(), "selectAllSites"));
    QTRY_VERIFY(selectAll->property("checked").toBool());''')
    rep(p,'    QCOMPARE(page->property("selectedCount").toInt(), 0);\n    QVERIFY(QMetaObject::invokeMethod(page.data(), "toggleSelected",',
        '''    QCOMPARE(page->property("selectedCount").toInt(), 0);
    QTRY_VERIFY(!selectAll->property("checked").toBool());
    QVERIFY(QMetaObject::invokeMethod(page.data(), "toggleSelected",''')
    messages={
        "PageSettingsAppSplitTunneling":{"Select entire list":"Выделить всё","Selected: %1":"Выделено: %1","Delete selected entries?":"Удалить выделенные записи?","Copy selected to clipboard":"Копировать выделенное","Delete selected":"Удалить выделенное","Select entry":"Выбрать запись"},
        "AppSplitTunnelingUiController":{"The list changed or the operation failed. Select the entries again.":"Список изменился или операция не выполнена. Выделите записи заново.","Selected entries processed":"Операция с выделенными записями завершена"},
        "HomeServerSummary":{"Premium subscription (external provider)":"Premium-подписка (сторонний сервис)"}
    }
    tree=ET.fromstring(read(TS))
    for ctx,vals in messages.items():
        c=next((c for c in tree.findall("context") if c.findtext("name")==ctx),None)
        if c is None:
            c=ET.SubElement(tree,"context");ET.SubElement(c,"name").text=ctx
        for src,dst in vals.items():
            m=next((m for m in c.findall("message") if m.findtext("source")==src),None)
            if m is None:
                m=ET.SubElement(c,"message");ET.SubElement(m,"source").text=src
            tr=m.find("translation")
            if tr is None: tr=ET.SubElement(m,"translation")
            tr.attrib.pop("type",None);tr.text=dst
    ET.indent(tree,space="    ")
    changes[TS]='<?xml version="1.0" encoding="utf-8"?>\n<!DOCTYPE TS>\n'+ET.tostring(tree,encoding="unicode")+"\n"
    from difflib import SequenceMatcher
    for p,a in changes.items():
        old=(root/p).read_text(encoding="utf-8").splitlines(keepends=True)
        new=a.splitlines(keepends=True)
        for tag,_,_,j,k in SequenceMatcher(None,old,new,autojunk=False).get_opcodes():
            if tag in ("insert","replace"):
                for i in range(j,k):
                    new[i]=new[i].rstrip(" \t\r\n")+("\n" if new[i].endswith("\n") else "")
        (root/p).write_bytes("".join(new).encode("utf-8"))
    git(root,"add","--",*sorted(changes))
    subprocess.run(["git","diff","--cached","--check"],cwd=root,check=True)
    git(root,"-c","user.name=VoPreN integration","-c","user.email=integration@example.invalid","commit","-m","Refine selection controls, app batch actions, IFW display identity and maintenance flow")
    print(git(root,"show","--stat","--oneline","HEAD"))
if __name__=="__main__":
    main(Path(sys.argv[1]).resolve())
