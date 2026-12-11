            ListItemType {
                Layout.fillWidth: true
                Layout.leftMargin: 16
                Layout.rightMargin: 16
                visible: Qt.platform.os === "windows"
                enabled: !IpSplitTunnelingController.ruBusy
                text: qsTr("Russian databases")
                subtitle: IpSplitTunnelingController.ruStatus
                onClicked: ruMenu.openAbove(this)
            }

            ListItemType {
                Layout.fillWidth: true
                Layout.leftMargin: 16
                Layout.rightMargin: 16
                visible: Qt.platform.os === "windows"
                text: qsTr("Refresh database cache daily")
                subtitle: qsTr("Downloads only; does not change routing rules.")
                onClicked: {
                    IpSplitTunnelingController.ruAutoRefresh = !IpSplitTunnelingController.ruAutoRefresh
                }
                SwitchType {
                    focusPolicy: Qt.NoFocus
                    checked: IpSplitTunnelingController.ruAutoRefresh
                    onToggled: IpSplitTunnelingController.ruAutoRefresh = checked
                }
            }

