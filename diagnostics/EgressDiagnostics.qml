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
    width: Math.min(Overlay.overlay ? Overlay.overlay.width - 24 : 380, 440)
    standardButtons: Dialog.Close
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
    contentItem: ColumnLayout {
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
            text: qsTr("IPv4 · api.ipify.org")
        }
        Label { Layout.fillWidth: true; text: root.ipify; textFormat: Text.PlainText; wrapMode: Text.WrapAnywhere; color: AmneziaStyle.color.textPrimary }
        SmallTextType {
            Layout.fillWidth: true
            text: qsTr("IPv4 · checkip.amazonaws.com")
        }
        Label { Layout.fillWidth: true; text: root.aws; textFormat: Text.PlainText; wrapMode: Text.WrapAnywhere; color: AmneziaStyle.color.textPrimary }
        SmallTextType {
            Layout.fillWidth: true
            text: qsTr("IPv6 · api6.ipify.org")
        }
        Label { Layout.fillWidth: true; text: root.ipv6; textFormat: Text.PlainText; wrapMode: Text.WrapAnywhere; color: AmneziaStyle.color.textPrimary }
        SmallTextType {
            Layout.fillWidth: true
            text: root.invalidated ? qsTr("Connection state changed. Run the test again.") : qsTr("Time is HTTPS response time, not ping. An unavailable IPv6 result alone does not prove leak protection.")
        }
        ButtonType {
            Layout.fillWidth: true
            text: qsTr("Connection quality")
            enabled: root.remaining === 0
            onClicked: { root.close(); qualityDiagnostics.open() }
        }
        ButtonType {
            Layout.fillWidth: true
            text: qsTr("Browser benchmark")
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
