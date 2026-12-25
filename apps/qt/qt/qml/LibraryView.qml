import QtQuick
import Quoin 1.0
import QtQuick.Controls
import QtQuick.Layouts

Item {
    id: root
    property var packs: []
    property var recent: []
    property var allPacks: []
    property bool importingGames: false
    property bool scanning: false
    property int scanTotal: 0
    property int scanDone: 0
    property string selectionPath: ""
    readonly property var selectedPack: list.currentIndex >= 0 && list.currentIndex < packs.length ? packs[list.currentIndex] : null
    signal openPack(var pack)
    signal launchRequested(var pack)
    signal refresh
    signal importGames
    signal newWindow
    component CommandButton: Button {
        id: command
        implicitHeight: 34
        topInset: 0
        bottomInset: 0
        leftPadding: 12
        rightPadding: 12
        font.family: Theme.sans
        font.pixelSize: 12
        contentItem: Text {
            text: command.text
            font: command.font
            horizontalAlignment: Text.AlignHCenter
            verticalAlignment: Text.AlignVCenter
            color: !command.enabled ? Theme.mute : command.highlighted ? Theme.bg : Theme.text
            elide: Text.ElideRight
        }
        background: Rectangle {
            implicitWidth: 100
            implicitHeight: 34
            radius: 3
            color: !command.enabled ? Theme.side : command.highlighted ? (command.down ? Theme.brand : Theme.brandHi) : command.hovered ? Theme.cardHi : Theme.card
            border.color: command.activeFocus ? Theme.brandHi : command.highlighted ? Theme.brand : Theme.line2
            border.width: command.activeFocus ? 2 : 1
        }
    }
    function resolution(pack) {
        return pack && pack.width && pack.height ? pack.width + " × " + pack.height : "—";
    }
    function iconOf(pack) {
        return pack && pack.icon ? String(pack.icon.url || "") : "";
    }
    onPacksChanged: {
        var found = -1;
        for (var i = 0; i < packs.length; ++i)
            if (packs[i].path === selectionPath) {
                found = i;
                break;
            }
        list.currentIndex = found >= 0 ? found : (packs.length ? 0 : -1);
    }
    ColumnLayout {
        anchors.fill: parent
        anchors.margins: 20
        spacing: 14
        RowLayout {
            Layout.fillWidth: true
            Column {
                spacing: 5
                Text {
                    text: qsTr("Application library")
                    color: Theme.text
                    font.family: Theme.sans
                    font.pixelSize: 22
                    font.weight: Font.DemiBold
                }
                Text {
                    text: qsTr("%1 installed · %2 visible").arg(root.allPacks.length).arg(root.packs.length)
                    color: Theme.dim
                    font.family: Theme.mono
                    font.pixelSize: 11
                }
            }
            Item {
                Layout.fillWidth: true
            }
            CommandButton {
                text: root.importingGames ? "导入中…" : "导入游戏"
                enabled: !root.importingGames
                onClicked: root.importGames()
            }
            CommandButton {
                text: root.scanning ? qsTr("Rescan") : qsTr("Refresh")
                onClicked: root.refresh()
            }
            CommandButton {
                text: qsTr("New window")
                onClicked: root.newWindow()
            }
        }

        RowLayout {
            Layout.fillWidth: true
            Layout.fillHeight: true
            spacing: 14
            Rectangle {
                Layout.fillWidth: true
                Layout.fillHeight: true
                color: Theme.side
                border.color: Theme.line
                Rectangle {
                    id: header
                    x: 1
                    y: 1
                    width: parent.width - 2
                    height: 32
                    color: Theme.card
                    Row {
                        anchors.fill: parent
                        anchors.leftMargin: 14
                        Text {
                            width: header.width * 0.52
                            anchors.verticalCenter: parent.verticalCenter
                            text: qsTr("APPLICATION")
                            color: Theme.mute
                            font.family: Theme.mono
                            font.pixelSize: 10
                        }
                        Text {
                            width: header.width * 0.24
                            anchors.verticalCenter: parent.verticalCenter
                            text: qsTr("BUILD")
                            color: Theme.mute
                            font.family: Theme.mono
                            font.pixelSize: 10
                        }
                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: qsTr("DISPLAY")
                            color: Theme.mute
                            font.family: Theme.mono
                            font.pixelSize: 10
                        }
                    }
                }
                ListView {
                    id: list
                    objectName: "applicationList"
                    anchors {
                        left: parent.left
                        right: parent.right
                        top: header.bottom
                        bottom: parent.bottom
                        margins: 1
                    }
                    clip: true
                    model: root.packs
                    currentIndex: -1
                    boundsBehavior: Flickable.StopAtBounds
                    keyNavigationEnabled: true
                    ScrollBar.vertical: ScrollBar {}
                    onCurrentIndexChanged: if (currentIndex >= 0 && currentIndex < root.packs.length)
                        root.selectionPath = root.packs[currentIndex].path
                    Keys.onReturnPressed: if (root.selectedPack)
                        root.launchRequested(root.selectedPack)
                    Keys.onEnterPressed: if (root.selectedPack)
                        root.launchRequested(root.selectedPack)
                    Keys.onSpacePressed: if (root.selectedPack)
                        root.openPack(root.selectedPack)
                    delegate: ItemDelegate {
                        id: entry
                        required property var modelData
                        required property int index
                        width: ListView.view.width
                        height: 58
                        highlighted: ListView.isCurrentItem
                        Accessible.name: String(modelData.title || "")
                        onClicked: {
                            list.currentIndex = index;
                            list.forceActiveFocus();
                        }
                        onDoubleClicked: root.launchRequested(modelData)
                        Keys.onSpacePressed: root.openPack(modelData)
                        background: Rectangle {
                            color: entry.highlighted ? Theme.brandSoft : entry.hovered ? Theme.cardHi : (entry.index % 2 ? Theme.bg : Theme.side)
                            Rectangle {
                                width: 2
                                height: parent.height
                                color: Theme.brand
                                visible: entry.highlighted
                            }
                            Rectangle {
                                anchors.bottom: parent.bottom
                                width: parent.width
                                height: 1
                                color: Theme.rowLine
                            }
                        }
                        contentItem: Row {
                            Item {
                                width: header.width * 0.52
                                height: parent.height
                                Rectangle {
                                    x: 4
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: 32
                                    height: 32
                                    color: Theme.bg
                                    border.color: Theme.line
                                    Image {
                                        anchors.fill: parent
                                        anchors.margins: 3
                                        source: root.iconOf(entry.modelData)
                                        fillMode: Image.PreserveAspectFit
                                        smooth: false
                                        asynchronous: true
                                    }
                                    Text {
                                        anchors.centerIn: parent
                                        visible: root.iconOf(entry.modelData) === ""
                                        text: String(entry.modelData.title || "?").slice(0, 1)
                                        color: Theme.mute
                                        font.family: Theme.mono
                                    }
                                }
                                Column {
                                    x: 46
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: parent.width - 55
                                    spacing: 4
                                    Text {
                                        width: parent.width
                                        text: entry.modelData.title || qsTr("Untitled")
                                        color: entry.highlighted ? Theme.brandHi : Theme.text
                                        elide: Text.ElideRight
                                        font.family: Theme.sans
                                        font.pixelSize: 13
                                    }
                                    Text {
                                        width: parent.width
                                        text: entry.modelData.library === true ? qsTr("LIBRARY MODULE") : String(entry.modelData.path || "").split(/[\\/]/).pop()
                                        color: Theme.mute
                                        elide: Text.ElideRight
                                        font.family: Theme.mono
                                        font.pixelSize: 10
                                    }
                                }
                            }
                            Text {
                                width: header.width * 0.24
                                height: parent.height
                                verticalAlignment: Text.AlignVCenter
                                text: entry.modelData.build || "—"
                                elide: Text.ElideRight
                                color: Theme.dim
                                font.family: Theme.mono
                                font.pixelSize: 11
                            }
                            Text {
                                height: parent.height
                                verticalAlignment: Text.AlignVCenter
                                text: root.resolution(entry.modelData)
                                color: Theme.dim
                                font.family: Theme.mono
                                font.pixelSize: 11
                            }
                        }
                    }
                }
                Column {
                    anchors.centerIn: list
                    width: Math.max(0, parent.width - 48)
                    spacing: 12
                    visible: root.packs.length === 0
                    Text {
                        width: parent.width
                        horizontalAlignment: Text.AlignHCenter
                        text: root.scanning ? qsTr("Reading application manifests…") : root.allPacks.length ? qsTr("No matching applications") : qsTr("Your library is empty")
                        color: Theme.text
                        font.family: Theme.sans
                        font.pixelSize: 16
                    }
                    Text {
                        width: parent.width
                        horizontalAlignment: Text.AlignHCenter
                        text: root.allPacks.length ? qsTr("Clear the search to see all applications.") : "导入 ZIP 或完整游戏文件夹，支持批量添加并保留资源目录。"
                        color: Theme.dim
                        wrapMode: Text.WordWrap
                        font.family: Theme.sans
                        font.pixelSize: 12
                    }
                    CommandButton {
                        anchors.horizontalCenter: parent.horizontalCenter
                        visible: !root.scanning && root.allPacks.length === 0
                        text: root.importingGames ? "导入中…" : "导入游戏"
                enabled: !root.importingGames
                        onClicked: root.importGames()
                    }
                }
            }
            Rectangle {
                Layout.preferredWidth: 240
                Layout.minimumWidth: 240
                Layout.maximumWidth: 240
                Layout.fillHeight: true
                color: Theme.card
                border.color: Theme.line
                ScrollView {
                    id: inspectorScroll
                    anchors.fill: parent
                    anchors.margins: 16
                    clip: true
                    contentWidth: availableWidth
                    ColumnLayout {
                        width: inspectorScroll.availableWidth
                        height: Math.max(implicitHeight, inspectorScroll.availableHeight)
                        spacing: 12
                        Text {
                            text: qsTr("INSPECTOR")
                            color: Theme.brand
                            font.family: Theme.mono
                            font.pixelSize: 10
                            font.letterSpacing: 2
                        }
                        Rectangle {
                            Layout.fillWidth: true
                            implicitHeight: 80
                            color: Theme.bg
                            border.color: Theme.line
                            Image {
                                anchors.centerIn: parent
                                width: 56
                                height: 56
                                source: root.iconOf(root.selectedPack)
                                fillMode: Image.PreserveAspectFit
                                smooth: false
                                asynchronous: true
                            }
                            Text {
                                anchors.centerIn: parent
                                visible: root.iconOf(root.selectedPack) === ""
                                text: root.selectedPack ? "MOD" : "—"
                                color: Theme.mute
                                font.family: Theme.mono
                                font.pixelSize: 24
                            }
                        }
                        Text {
                            Layout.fillWidth: true
                            text: root.selectedPack ? root.selectedPack.title : qsTr("No selection")
                            color: Theme.text
                            wrapMode: Text.Wrap
                            font.family: Theme.sans
                            font.pixelSize: 18
                            font.weight: Font.DemiBold
                            maximumLineCount: 2
                            elide: Text.ElideRight
                        }
                        Text {
                            text: qsTr("BUILD / DISPLAY")
                            color: Theme.mute
                            font.family: Theme.mono
                            font.pixelSize: 10
                        }
                        Text {
                            objectName: "inspectorMetrics"
                            Layout.fillWidth: true
                            Layout.minimumWidth: 0
                            text: root.selectedPack ? (root.selectedPack.build || "—") + " / " + root.resolution(root.selectedPack) : "—"
                            color: Theme.dim
                            wrapMode: Text.Wrap
                            font.family: Theme.mono
                            font.pixelSize: 11
                        }
                        Text {
                            text: qsTr("MODULE PATH")
                            color: Theme.mute
                            font.family: Theme.mono
                            font.pixelSize: 10
                        }
                        Text {
                            Layout.fillWidth: true
                            text: root.selectedPack ? root.selectedPack.path : "—"
                            color: Theme.dim
                            wrapMode: Text.WrapAnywhere
                            font.family: Theme.mono
                            font.pixelSize: 10
                            maximumLineCount: 3
                            elide: Text.ElideMiddle
                        }
                        Item {
                            Layout.fillHeight: true
                        }
                        CommandButton {
                            objectName: "launchApplication"
                            Layout.fillWidth: true
                            highlighted: true
                            enabled: root.selectedPack !== null
                            text: qsTr("Launch application")
                            onClicked: root.launchRequested(root.selectedPack)
                        }
                        CommandButton {
                            objectName: "configureApplication"
                            Layout.fillWidth: true
                            enabled: root.selectedPack !== null
                            text: qsTr("Configure application")
                            onClicked: root.openPack(root.selectedPack)
                        }
                        Text {
                            Layout.fillWidth: true
                            text: qsTr("↑ ↓ Select · Enter Launch\nSpace Configure")
                            color: Theme.mute
                            font.family: Theme.mono
                            font.pixelSize: 10
                            lineHeight: 1.5
                        }
                    }
                }
            }
        }
    }
}
