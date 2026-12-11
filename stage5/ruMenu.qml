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
            text: qsTr("Preview and merge cached database")
            enabled: root.pageEnabled && !ConnectionController.isConnected &&
                     !ConnectionController.isConnectionInProgress &&
                     IpSplitTunnelingController.routeMode === 2
            onClicked: {
                ruMenu.close()
                var description = IpSplitTunnelingController.previewRuDatabase()
                if (description.length > 0) {
                    Dialogs.askQuestion(qsTr("Merge Russian database?"), description,
                        qsTr("Continue"), qsTr("Cancel"),
                        function() { IpSplitTunnelingController.applyRuDatabase() },
                        function() {})
                }
            }
        }
    }

