import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Style 1.0
import "../Controls2"
import "../Controls2/TextTypes"

Dialog {
    id: root
    objectName: "egressDiagnostics"
    title: qsTr("Connection diagnostics")
    modal: true
    parent: Overlay.overlay
    anchors.centerIn: parent
    width: Math.min(parent ? parent.width - 24 : 380, 440)
    height: Math.min(parent ? parent.height - 24 : 560, 580)
    padding: 16
    spacing: 10
    background: Rectangle {
        objectName: "egressDiagnosticsSurface"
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
            objectName: "egressDiagnosticsClose"
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            anchors.margins: 12
            variant: ButtonType.Text
            size: ButtonType.Small
            text: qsTr("Close")
            onClicked: root.close()
        }
    }
    property int requestId: 0
    property int remaining: 0
    property string ipify: "—"
    property string aws: "—"
    property string ipv6: "—"
    property bool vpnConnected: ConnectionController.isConnected
    property bool invalidated: false
    property bool connecting: ConnectionController.isConnectionInProgress
    onConnectingChanged: { if(requestId!==0) { cancel(); clear(); invalidated=true } }
    function cancel() {
        if (remaining > 0) SystemController.cancelEgressProbe()
        requestId = 0
        remaining = 0
    }
    function clear() {
        ipify = "—"; aws = "—"; ipv6 = "—"
        invalidated = false
    }
    function display(address,status,ms) {
        if (status === "ok") return address + " · " + ms + " " + qsTr("ms")
        if (status === "timeout") return qsTr("Timed out")
        if (status === "invalid_response") return qsTr("Invalid response")
        if (status === "redirect_refused") return qsTr("Redirect refused")
        return qsTr("Unavailable")
    }
    QualityDiagnostics { id: qualityDiagnostics }
    BrowserBenchmark { id: browserBenchmark }
    onOpened: { cancel(); clear() }
    onClosed: cancel()
    onVpnConnectedChanged: {
        if (requestId !== 0) { cancel(); clear(); invalidated = true }
    }
    Connections {
        target: SystemController
        function onEgressProbeResult(id, endpoint, address, status, ms) {
            if (id !== root.requestId || root.remaining <= 0) return
            const value = root.display(address,status,ms)
            if (endpoint === "ipify") root.ipify = value
            else if (endpoint === "aws") root.aws = value
            else if (endpoint === "ipv6") root.ipv6 = value
            root.remaining--
        }
    }
    contentItem: Flickable {
        id: viewport
        objectName: "egressDiagnosticsViewport"
        clip: true
        contentWidth: width
        contentHeight: panel.implicitHeight
        boundsBehavior: Flickable.StopAtBounds
        ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }
        ColumnLayout {
            id: panel
            width: viewport.width
            spacing: 10
            BodyTextType {
                Layout.fillWidth: true
                text: root.vpnConnected ? qsTr("Client reports VPN connected") : qsTr("Client reports VPN disconnected")
                color: root.vpnConnected ? AmneziaStyle.color.connectionActive : AmneziaStyle.color.textSecondary
            }
            SmallTextType {
                Layout.fillWidth: true
                text: qsTr("The test sends three HTTPS requests to IPify and Amazon AWS. They see the source IP. Results follow current routing and may differ with split tunneling. No IP is saved or uploaded by VoPreN.")
            }
            SmallTextType {
                Layout.fillWidth: true
                objectName: "diagnosticsIpifyLabel"
                text: "IPv4 · api.ipify.org"
            }
            BodyTextType { Layout.fillWidth: true; textFormat: Text.PlainText; text: root.ipify; wrapMode: Text.WrapAnywhere; color: AmneziaStyle.color.textPrimary }
            SmallTextType {
                Layout.fillWidth: true
                objectName: "diagnosticsAwsLabel"
                text: "IPv4 · checkip.amazonaws.com"
            }
            BodyTextType { Layout.fillWidth: true; textFormat: Text.PlainText; text: root.aws; wrapMode: Text.WrapAnywhere; color: AmneziaStyle.color.textPrimary }
            SmallTextType {
                Layout.fillWidth: true
                objectName: "diagnosticsIpv6Label"
                text: "IPv6 · api6.ipify.org"
            }
            BodyTextType { Layout.fillWidth: true; textFormat: Text.PlainText; text: root.ipv6; wrapMode: Text.WrapAnywhere; color: AmneziaStyle.color.textPrimary }
            SmallTextType {
                Layout.fillWidth: true
                text: root.invalidated ? qsTr("Connection state changed. Run the test again.") : qsTr("Time is HTTPS response time, not ping. An unavailable IPv6 result alone does not prove leak protection.")
            }
            ButtonType {
                Layout.fillWidth: true
                text: qsTr("Connection quality")
                variant: ButtonType.Secondary
                size: ButtonType.Medium
                enabled: root.remaining === 0
                onClicked: { root.close(); qualityDiagnostics.open() }
            }
            ButtonType {
                Layout.fillWidth: true
                text: qsTr("Browser benchmark")
                variant: ButtonType.Secondary
                size: ButtonType.Medium
                enabled: root.remaining === 0
                onClicked: { root.close(); browserBenchmark.open() }
            }
            RowLayout {
                Layout.fillWidth: true
                ButtonType {
                    Layout.fillWidth: true
                    text: root.remaining > 0 ? qsTr("Testing…") : qsTr("Check external IP")
                    enabled: root.remaining === 0 && !ConnectionController.isConnectionInProgress
                    onClicked: {
                        root.clear()
                        root.remaining = 3
                        root.requestId = SystemController.startEgressProbe()
                    }
                }
                IconButtonType {
                    visible: root.remaining > 0
                    icon.source: "qrc:/images/controls/x-circle.svg"
                    Accessible.name: qsTr("Cancel test")
                    onClicked: root.cancel()
                }
            }
        }
    }
}
