    PopupMenuType {
        id: ruMenu
        PopupMenuItemType {
            text: qsTr("Download Russian domains")
            onClicked: {
                ruMenu.close()
                IpSplitTunnelingController.refreshRuDatabase(0)
            }
        }
        PopupMenuItemType {
            text: qsTr("Download compact IPv4 database")
            onClicked: {
                ruMenu.close()
                IpSplitTunnelingController.refreshRuDatabase(1)
            }
        }
        PopupMenuItemType {
            text: qsTr("Download full IPv4 database")
            onClicked: {
                ruMenu.close()
                IpSplitTunnelingController.refreshRuDatabase(2)
            }
        }
        PopupMenuItemType {
            text: qsTr("Preview and synchronize cached database")
            enabled: root.pageEnabled && !ConnectionController.isConnected &&
                     !ConnectionController.isConnectionInProgress &&
                     IpSplitTunnelingController.routeMode === 2
            onClicked: {
                ruMenu.close()
                var description = IpSplitTunnelingController.previewRuDatabase()
                if (description.length > 0) {
                    Dialogs.askQuestion(qsTr("Synchronize Russian database?"), description,
                        qsTr("Continue"), qsTr("Cancel"),
                        function() { IpSplitTunnelingController.applyRuDatabase() },
                        function() {})
                }
            }
        }
        PopupMenuItemType {
            text: qsTr("Discard pending database update")
            enabled: IpSplitTunnelingController.ruPending
            onClicked: {
                ruMenu.close()
                IpSplitTunnelingController.discardPendingRuSync()
            }
        }
        PopupMenuItemType {
            text: qsTr("Remove managed database")
            destructive: true
            enabled: IpSplitTunnelingController.ruManagedActive && !ConnectionController.isConnected &&
                     !ConnectionController.isConnectionInProgress && IpSplitTunnelingController.routeMode === 2
            onClicked: {
                ruMenu.close()
                Dialogs.askQuestion(qsTr("Remove managed database?"), qsTr("Manual rules will be retained."),
                    qsTr("Continue"), qsTr("Cancel"),
                    function() { IpSplitTunnelingController.removeManagedRuDatabase() },
                    function() {})
            }
        }
    }

