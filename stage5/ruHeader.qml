            ListItemType {
                id: ruDatabaseRow
                objectName: "ruDatabaseRow"
                Layout.fillWidth: true
                Layout.leftMargin: 16
                Layout.rightMargin: 16
                visible: Qt.platform.os === "windows"
                enabled: !IpSplitTunnelingController.ruBusy
                text: qsTr("Russian databases")
                subtitle: IpSplitTunnelingController.ruSelectionStatus + "\n" + IpSplitTunnelingController.ruStatus
                onClicked: ruMenu.openAbove(ruDatabaseRow)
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

            ListItemType {
                Layout.fillWidth: true
                Layout.leftMargin: 16
                Layout.rightMargin: 16
                visible: Qt.platform.os === "windows"
                enabled: root.pageEnabled && !ConnectionController.isConnected &&
                         !ConnectionController.isConnectionInProgress && IpSplitTunnelingController.routeMode === 2
                text: qsTr("Synchronize managed rules automatically")
                subtitle: qsTr("Only after a successful download and when VPN is disconnected.")
                onClicked: IpSplitTunnelingController.ruAutoSync = !IpSplitTunnelingController.ruAutoSync
                SwitchType {
                    focusPolicy: Qt.NoFocus
                    checked: IpSplitTunnelingController.ruAutoSync
                    onToggled: IpSplitTunnelingController.ruAutoSync = checked
                }
            }

