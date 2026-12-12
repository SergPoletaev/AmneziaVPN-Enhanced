import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Style 1.0
import "../Controls2"
import "../Controls2/TextTypes"

Dialog {
    id: root
    objectName: "qualityDiagnostics"
    title: qsTr("Connection quality")
    modal: true
    parent: Overlay.overlay
    anchors.centerIn: parent
    width: Math.min(parent ? parent.width - 24 : 380, 440)
    standardButtons: Dialog.Close
    property int requestId: 0
    property bool busy: false
    property bool connected: ConnectionController.isConnected
    property bool connecting: ConnectionController.isConnectionInProgress
    property var qualityResult: ({})
    property string message: ""
    function stop() {
        if (busy) SystemController.cancelEgressProbe()
        busy=false
        requestId=0
    }
    function invalidate() {
        if (requestId !== 0) {
            stop()
            qualityResult=({})
            message=qsTr("Connection changed. Repeat the test.")
        }
    }
    function metric(value,unit) {
        return typeof value==="number" && value>=0 ? value.toFixed(1)+" "+unit : "—"
    }
    onConnectedChanged: invalidate()
    onConnectingChanged: invalidate()
    onOpened: { stop(); qualityResult=({}); message="" }
    onClosed: stop()
    Connections {
        target: SystemController
        function onQualityProbeResult(id, values) {
            if (id!==root.requestId || !root.busy) return
            root.qualityResult=values
            root.busy=values.state==="running"
            if (values.state==="provider_restricted") root.message=qsTr("Provider refused the test. Use the public browser test.")
            else if (values.state==="unavailable") root.message=qsTr("Test endpoint unavailable.")
            else if (values.state==="partial") root.message=qsTr("Partial result. Some requests failed.")
            else if (values.state==="complete") root.message=qsTr("Test completed.")
        }
    }
    contentItem: ColumnLayout {
        spacing: 9
        SmallTextType {
            Layout.fillWidth: true
            text: qsTr("Cloudflare HTTPS test: up to 12 MiB of test payload. The service sees your source IP. Results measure current routing to Cloudflare, not guaranteed VPN capacity.")
        }
        Label { Layout.fillWidth: true; text: qsTr("Download") + ": " + root.metric(root.qualityResult.download_mbps,qsTr("Mbps")); color: AmneziaStyle.color.textPrimary }
        Label { Layout.fillWidth: true; text: qsTr("Upload") + ": " + root.metric(root.qualityResult.upload_mbps,qsTr("Mbps")); color: AmneziaStyle.color.textPrimary }
        Label { Layout.fillWidth: true; text: qsTr("HTTPS latency") + ": " + root.metric(root.qualityResult.latency_ms,qsTr("ms")); color: AmneziaStyle.color.textPrimary }
        Label { Layout.fillWidth: true; text: qsTr("Latency variation") + ": " + root.metric(root.qualityResult.variation_ms,qsTr("ms")); color: AmneziaStyle.color.textPrimary }
        SmallTextType {
            Layout.fillWidth: true
            text: root.qualityResult.completed===undefined ? "" : qsTr("Requests: %1 / 8; failed: %2").arg(root.qualityResult.completed).arg(root.qualityResult.request_errors)
        }
        ProgressBar { Layout.fillWidth: true; from: 0; to: 8; value: root.qualityResult.completed || 0; visible: root.busy }
        SmallTextType { Layout.fillWidth: true; text: root.message; visible: text!=="" }
        RowLayout {
            Layout.fillWidth: true
            ButtonType {
                Layout.fillWidth: true
                text: root.busy ? qsTr("Testing…") : qsTr("Start quality test")
                enabled: !root.busy && !root.connecting
                onClicked: {
                    root.qualityResult=({})
                    root.message=""
                    root.busy=true
                    root.requestId=SystemController.startQualityProbe()
                }
            }
            IconButtonType {
                visible: root.busy
                icon.source: "qrc:/images/controls/x-circle.svg"
                Accessible.name: qsTr("Cancel test")
                onClicked: { root.stop(); root.message=qsTr("Test cancelled.") }
            }
        }
        ButtonType {
            Layout.fillWidth: true
            enabled: !root.busy
            text: qsTr("Open full browser test")
            onClicked: Qt.openUrlExternally("https://speed.cloudflare.com/")
        }
    }
}
