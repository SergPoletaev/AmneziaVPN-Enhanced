import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import QtQuick.Dialogs
import Style 1.0
import "../Controls2"
import "../Controls2/TextTypes"

Dialog {
    id: root
    objectName: "browserBenchmark"
    title: qsTr("Browser benchmark")
    modal: true
    parent: Overlay.overlay
    anchors.centerIn: parent
    width: Math.min(parent ? parent.width-24 : 420, 520)
    height: Math.min(parent ? parent.height-24 : 600, 650)
    padding: 16
    spacing: 10
    background: Rectangle {
        objectName: "browserBenchmarkSurface"
        color: AmneziaStyle.color.bgSurface
        radius: 16
        border.width: 1
        border.color: AmneziaStyle.color.borderSoft
    }
    palette.window: AmneziaStyle.color.bgSurface
    palette.windowText: AmneziaStyle.color.textPrimary
    palette.base: AmneziaStyle.color.bgField
    palette.text: AmneziaStyle.color.textPrimary
    palette.button: AmneziaStyle.color.bgSurfaceAlt
    palette.buttonText: AmneziaStyle.color.textPrimary
    palette.highlight: AmneziaStyle.color.connectionActive
    palette.highlightedText: AmneziaStyle.color.textInverted
    header: Item {
        implicitHeight: heading.implicitHeight + 26
        BodyTextType {
            id: heading
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.margins: 16
            text: root.title
            color: AmneziaStyle.color.textPrimary
            font.weight: 600
            font.pixelSize: 18
        }
    }
    footer: Item {
        implicitHeight: closeAction.implicitHeight + 16
        ButtonType {
            id: closeAction
            objectName: "browserBenchmarkClose"
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            anchors.margins: 12
            variant: ButtonType.Text
            size: ButtonType.Small
            text: qsTr("Close")
            onClicked: root.close()
        }
    }
    property var hosts: []
    property int nextIndex: 0
    property int requestId: 0
    property bool importing: false
    property string status: ""
    property var summary: []
    function phaseName(phase) {
        if(phase==="baseline")return qsTr("Without VPN")
        if(phase==="full_tunnel")return qsTr("All through VPN")
        if(phase==="direct_exceptions")return qsTr("Direct exceptions")
        return qsTr("Reconnected")
    }
    function saveList() {
        const list=SystemController.saveBenchmarkHosts(editor.text)
        if(list.length===0){status=qsTr("Enter 1–100 hostnames without URLs, paths or IP addresses.");return false}
        hosts=list;editor.text=list.join("\n");nextIndex=0;status=qsTr("Host list saved.");return true
    }
    onOpened: {
        hosts=SystemController.benchmarkHostList()
        editor.text=hosts.join("\n");nextIndex=0;summary=[];status=""
    }
    onClosed: { requestId=0; importing=false }
    FileDialog {
        id: reportPicker
        title: qsTr("Select browser report")
        nameFilters: [qsTr("JSONL reports (*.jsonl)")]
        onAccepted: {
            root.importing=true;root.summary=[]
            root.requestId=SystemController.importBrowserBenchmark(selectedFile)
        }
    }
    Connections {
        target: SystemController
        function onBrowserBenchmarkResult(id, values) {
            if(id!==root.requestId||!root.importing)return
            root.importing=false
            if(values.error){root.status=qsTr("Cannot read report or report exceeds allowed limits.");return}
            root.summary=values.rows
            root.status=qsTr("Observations: %1; rejected rows: %2").arg(values.accepted).arg(values.invalid)
        }
    }
    contentItem: Flickable {
        id: viewport
        objectName: "browserBenchmarkViewport"
        clip: true
        contentWidth: width
        contentHeight: panel.implicitHeight
        boundsBehavior: Flickable.StopAtBounds
        ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }
        ColumnLayout {
            id: panel
            width: viewport.width
            spacing: 8
            SmallTextType {
                Layout.fillWidth: true
                text: qsTr("Open sites in your normal default browser. Capture metrics using the VoPreN companion extension and import its JSONL report. No browser profile, passwords or cookies are accessed by VoPreN.")
            }
            TextArea {
                id: editor
                objectName: "benchmarkHosts"
                Layout.fillWidth: true
                Layout.preferredHeight: 130
                wrapMode: TextEdit.WrapAnywhere
                color: AmneziaStyle.color.textPrimary
                selectByMouse: true
                background: Rectangle { color: AmneziaStyle.color.bgSurface; radius: 8; border.color: AmneziaStyle.color.borderSoft }
            }
            RowLayout {
                Layout.fillWidth: true
                ButtonType { Layout.fillWidth: true; size: ButtonType.Small; variant: ButtonType.Secondary; text: qsTr("Save list"); onClicked: root.saveList() }
                ButtonType {
                    Layout.fillWidth: true; size: ButtonType.Small; variant: ButtonType.Secondary
                    text: qsTr("Copy list")
                    onClicked: {
                        if(root.saveList()){SystemController.copyBenchmarkHosts();root.status=qsTr("Paste the list into the browser companion.")}
                    }
                }
            }
            ButtonType {
                Layout.fillWidth: true
                text: root.nextIndex<root.hosts.length ? qsTr("Open next site (%1/%2)").arg(root.nextIndex+1).arg(root.hosts.length) : qsTr("Restart site list")
                onClicked: {
                    if(editor.text!==root.hosts.join("\n")&&!root.saveList())return
                    if(root.nextIndex>=root.hosts.length)root.nextIndex=0
                    if(SystemController.openBenchmarkHost(root.hosts[root.nextIndex]))root.nextIndex++
                    else root.status=qsTr("Cannot open site.")
                }
            }
            ButtonType {
                Layout.fillWidth: true
                variant: ButtonType.Secondary
                text: qsTr("Browser companion")
                onClicked: Qt.openUrlExternally("https://github.com/SergPoletaev/AmneziaVPN-Enhanced/tree/main/stage31/browser")
            }
            ButtonType {
                Layout.fillWidth: true
                enabled: !root.importing
                variant: ButtonType.Secondary
                text: root.importing ? qsTr("Reading report…") : qsTr("Import browser report")
                onClicked: reportPicker.open()
            }
            SmallTextType { Layout.fillWidth: true; text: root.status; textFormat: Text.PlainText }
            Repeater {
                model: root.summary
                delegate: ColumnLayout {
                    required property var modelData
                    Layout.fillWidth: true
                    BodyTextType { Layout.fillWidth: true; text: root.phaseName(modelData.phase); color: AmneziaStyle.color.connectionActive }
                    SmallTextType {
                        Layout.fillWidth: true
                        text: qsTr("Observations: %1; distinct sites: %2; works: %3; partial: %4; blocked: %5; failed: %6; not rated: %7")
                            .arg(modelData.count).arg(modelData.sites).arg(modelData.works).arg(modelData.partial).arg(modelData.blocked).arg(modelData.failed).arg(modelData.unrated)
                    }
                    SmallTextType {
                        Layout.fillWidth: true
                        text: modelData.median_ms>=0 ? qsTr("Median load: %1 ms (%2 observations)").arg(modelData.median_ms.toFixed(0)).arg(modelData.timed) : qsTr("No completed load timings")
                    }
                }
            }
            SmallTextType { Layout.fillWidth: true; text: qsTr("Browser timings and user ratings are not evidence of actual traffic egress. Cache, authentication and CAPTCHA can affect comparisons.") }
        }
    }
}
