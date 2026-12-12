"""RC11 host feedback. Apply after stage26, without stage28."""
from pathlib import Path
import subprocess, sys, xml.etree.ElementTree as ET
from difflib import SequenceMatcher
Q="client/ui/qml/"
P=Q+"Pages2/"
C=Q+"Controls2/"
TS="client/translations/amneziavpn_ru_RU.ts"
def main(root):
    def git(*args):
        return subprocess.check_output(["git",*args],cwd=root,text=True).strip()
    if git("status","--porcelain"): raise RuntimeError("Dirty candidate")
    if (root/"client/core/utils/vlessDirectSnapshot.h").exists():
        raise RuntimeError("Do not use regressed Stage28 in RC12 candidate")
    changes={}
    def read(p): return changes[p] if p in changes else (root/p).read_text(encoding="utf-8")
    def rep(p,x,y,expected=1):
        s=read(p)
        count=s.count(x)
        if count!=expected: raise RuntimeError(f"Anchor mismatch {p}: {x[:90]} (expected {expected}, got {count})")
        changes[p]=s.replace(x,y)
    # The About page displays the version and copies it to the clipboard.
    rep(P+"PageSettingsAbout.qml","VoPreN 1.0.0 RC11","VoPreN 1.0.0 RC12",expected=2)
    rep("deploy/installer/qif/controlscript.js","RC11 - TEST VM ONLY","RC12 - TEST VM ONLY")
    p=P+"PageSettingsApiServerInfo.qml"
    rep(p,"                description: root.serviceDescription",'''                description: qsTr("VoPreN is an independent VPN client. The external subscription provider supplies and manages the subscription and servers. VoPreN does not sell or renew subscriptions.")
                    + (root.serviceDescription ? "\\n\\n" + qsTr("Provider description:") + " " + root.serviceDescription : "")''')
    rep(p,'                    text: qsTr("Support")\n                    trailingIconSource:',
        '                    text: qsTr("Support")\n                    subtitle: qsTr("VoPreN client or subscription provider")\n                    trailingIconSource:')
    p=P+"PageSettingsApiSupport.qml"
    rep(p,'                description: qsTr("Our technical support specialists are available to assist you at any time")','''                description: qsTr("Choose support according to the problem. VoPreN is independent from the subscription provider.")
            }
            BodyTextType {
                Layout.fillWidth: true
                Layout.leftMargin: 16
                Layout.rightMargin: 16
                Layout.topMargin: 12
                text: qsTr("VoPreN client")
                color: AmneziaStyle.color.connectionActive
            }
            ListItemType {
                Layout.fillWidth: true
                Layout.leftMargin: 16
                Layout.rightMargin: 16
                text: qsTr("Report a VoPreN problem")
                subtitle: qsTr("Installation, interface, routing and client errors. Never publish keys or private diagnostics.")
                trailingIconSource: "qrc:/images/controls/external-link.svg"
                onClicked: Qt.openUrlExternally("https://github.com/SergPoletaev/AmneziaVPN-Enhanced/issues")
            }
            BodyTextType {
                Layout.fillWidth: true
                Layout.leftMargin: 16
                Layout.rightMargin: 16
                Layout.topMargin: 20
                text: qsTr("Subscription provider")
                color: AmneziaStyle.color.connectionActive
            }
            BodyTextType {
                Layout.fillWidth: true
                Layout.leftMargin: 16
                Layout.rightMargin: 16
                Layout.bottomMargin: 8
                text: qsTr("Payments, validity, account, device limits and provider servers. The provider is not responsible for VoPreN client errors.")
                color: AmneziaStyle.color.textSecondary''')
    rep(p,'                overline: qsTr("Support tag")','                overline: qsTr("Provider support tag")')
    for label,expr in [("Telegram","getTelegramBotLink"),("Email","getEmailLink"),("Email Billing & Orders","getBillingEmailLink")]:
        rep(p,'                text: qsTr("'+label+'")','                visible: ApiAccountInfoModel.'+expr+'() !== ""\n                text: qsTr("'+label+'")')
    p=C+"SegmentType.qml"
    rep(p,"    opacity: root.enabled ? 1 : 0.4","    opacity: root.enabled || root.checked ? 1 : 0.45")
    rep(p,"color: root.checked ? AmneziaStyle.color.bgSurfaceAlt : AmneziaStyle.color.transparent","color: root.checked ? Qt.rgba(0.29, 0.87, 0.50, 0.13) : AmneziaStyle.color.transparent")
    rep(p,"border.color: AmneziaStyle.color.accentLight","border.color: AmneziaStyle.color.connectionActive")
    rep(p,"        color: AmneziaStyle.color.textPrimary","        color: root.checked ? AmneziaStyle.color.connectionActive : AmneziaStyle.color.textPrimary")
    p=C+"RadioIndicatorType.qml"
    rep(p,"root.checked ? AmneziaStyle.color.accentDark : AmneziaStyle.color.iconDefault","root.checked ? AmneziaStyle.color.connectionActive : AmneziaStyle.color.iconDefault")
    changes[p]=read(p).replace("color: AmneziaStyle.color.accentLight","color: AmneziaStyle.color.connectionActive")
    p=C+"ChipType.qml"
    rep(p,"color: root.checked ? AmneziaStyle.color.bgSelected : AmneziaStyle.color.bgSurfaceAlt","color: root.checked ? Qt.rgba(0.29, 0.87, 0.50, 0.13) : AmneziaStyle.color.bgSurfaceAlt")
    rep(p,"root.checked ? AmneziaStyle.color.accentLight : AmneziaStyle.color.borderBold","root.checked ? AmneziaStyle.color.connectionActive : AmneziaStyle.color.borderBold")
    rep(p,"root.checked ? AmneziaStyle.color.textPrimary : AmneziaStyle.color.textSecondary","root.checked ? AmneziaStyle.color.connectionActive : AmneziaStyle.color.textSecondary")
    p=C+"ListViewType.qml"
    rep(p,"import QtQuick.Controls\n","import QtQuick.Controls\nimport Style 1.0\n")
    rep(p,"    ScrollBar.vertical: ScrollBarType {}",'''    property bool showScrollJumps: false
    readonly property bool canJump: showScrollJumps && count > 0 && orientation === ListView.Vertical
        && contentHeight + topMargin + bottomMargin > height + 4

    ScrollBar.vertical: ScrollBarType {}

    IconButtonType {
        objectName: "jumpToTop"
        parent: root
        z: 100
        anchors.top: root.top
        anchors.topMargin: 8
        anchors.right: root.right
        anchors.rightMargin: 12
        size: IconButtonType.Small
        icon.source: "qrc:/images/controls/chevron-up.svg"
        icon.color: AmneziaStyle.color.connectionActive
        visible: root.canJump && !root.atYBeginning
        enabled: visible
        Accessible.name: qsTr("Go to start of list")
        ToolTip.visible: hovered
        ToolTip.text: qsTr("Go to start of list")
        onClicked: root.positionViewAtBeginning()
    }
    IconButtonType {
        objectName: "jumpToBottom"
        parent: root
        z: 100
        anchors.bottom: root.bottom
        anchors.bottomMargin: 8
        anchors.right: root.right
        anchors.rightMargin: 12
        size: IconButtonType.Small
        icon.source: "qrc:/images/controls/chevron-down.svg"
        icon.color: AmneziaStyle.color.connectionActive
        visible: root.canJump && !root.atYEnd
        enabled: visible
        Accessible.name: qsTr("Go to end of list")
        ToolTip.visible: hovered
        ToolTip.text: qsTr("Go to end of list")
        onClicked: root.positionViewAtEnd()
    }''')
    for p in [P+"PageSettingsSplitTunneling.qml",P+"PageSettingsAppSplitTunneling.qml"]:
        rep(p,"    ListViewType {\n        id: listView","    ListViewType {\n        id: listView\n        showScrollJumps: true")
    p="client/tests/domainRouting/CMakeLists.txt"
    rep(p,"../../images/controls/check.svg ../../images/controls/trash.svg ../../images/controls/copy.svg",
        "../../images/controls/check.svg ../../images/controls/trash.svg ../../images/controls/copy.svg\n          ../../images/controls/chevron-up.svg ../../images/controls/chevron-down.svg")
    p="client/tests/domainRouting/testDomainRoutingQml.cpp"
    rep(p,'    QVERIFY(selectAll);','''    QVERIFY(selectAll);
    QVERIFY(page->findChild<QObject *>(QStringLiteral("jumpToTop")));
    QVERIFY(page->findChild<QObject *>(QStringLiteral("jumpToBottom")));
    QVERIFY(QFile::exists(QStringLiteral(":/images/controls/chevron-up.svg")));
    QVERIFY(QFile::exists(QStringLiteral(":/images/controls/chevron-down.svg")));''')
    translations={
        "PageSettingsApiServerInfo":{
            "VoPreN is an independent VPN client. The external subscription provider supplies and manages the subscription and servers. VoPreN does not sell or renew subscriptions.":"VoPreN — независимый VPN-клиент. Подписку и серверы предоставляет сторонний сервис. VoPreN не продаёт и не продлевает подписки самостоятельно.",
            "Provider description:":"Описание поставщика:",
            "VoPreN client or subscription provider":"Клиент VoPreN или поставщик подписки"},
        "PageSettingsApiSupport":{
            "Choose support according to the problem. VoPreN is independent from the subscription provider.":"Выберите поддержку по характеру проблемы. VoPreN — независимый клиент.",
            "VoPreN client":"Клиент VoPreN",
            "Report a VoPreN problem":"Сообщить о проблеме VoPreN",
            "Installation, interface, routing and client errors. Never publish keys or private diagnostics.":"Установка, интерфейс, маршрутизация и ошибки клиента. Не публикуйте ключи и личные диагностические данные.",
            "Subscription provider":"Поставщик подписки",
            "Payments, validity, account, device limits and provider servers. The provider is not responsible for VoPreN client errors.":"Оплата, срок действия, учётная запись, лимит устройств и серверы поставщика. Поставщик не отвечает за ошибки клиента VoPreN.",
            "Provider support tag":"Идентификатор для поддержки поставщика"},
        "ListViewType":{"Go to start of list":"В начало списка","Go to end of list":"В конец списка"}}
    tree=ET.fromstring(read(TS))
    for ctx,values in translations.items():
        c=next((x for x in tree.findall("context") if x.findtext("name")==ctx),None)
        if c is None:
            c=ET.SubElement(tree,"context"); ET.SubElement(c,"name").text=ctx
        for src,dst in values.items():
            m=next((x for x in c.findall("message") if x.findtext("source")==src),None)
            if m is None:
                m=ET.SubElement(c,"message");ET.SubElement(m,"source").text=src
            tr=m.find("translation")
            if tr is None: tr=ET.SubElement(m,"translation")
            tr.attrib.pop("type",None);tr.text=dst
    ET.indent(tree,space="    ")
    changes[TS]='<?xml version="1.0" encoding="utf-8"?>\n<!DOCTYPE TS>\n'+ET.tostring(tree,encoding="unicode")+"\n"
    for p,s in changes.items():
        old=(root/p).read_text(encoding="utf-8").splitlines(keepends=True)
        new=s.splitlines(keepends=True)
        for tag,_,_,j,k in SequenceMatcher(None,old,new,autojunk=False).get_opcodes():
            if tag in ("insert","replace"):
                for i in range(j,k): new[i]=new[i].rstrip(" \t\r\n")+("\n" if new[i].endswith("\n") else "")
        (root/p).write_bytes("".join(new).encode("utf-8"))
    git("add","--",*sorted(changes));git("diff","--cached","--check")
    git("-c","user.name=VoPreN integration","-c","user.email=integration@example.invalid","commit","-m","Clarify provider support, highlight selected controls and add list scroll jumps")
if __name__=="__main__":main(Path(sys.argv[1]).resolve())
