import QtQuick
import Quoin 1.0
import QtQuick.Controls

Flickable {
    id: root
    property string version: ""
    property string dataDir: ""
    property string inputMapPath: ""
    property bool noticeAvailable: false
    property bool noticeEnabled: true
    property bool noticePreferenceError: false
    signal showNotice()
    signal noticeEnabledChangedByUser(bool enabled)

    contentWidth: width
    contentHeight: column.height + 44
    clip: true
    boundsBehavior: Flickable.StopAtBounds
    ScrollBar.vertical: ScrollBar {}

    Column {
        id: column
        x: 22
        y: 22
        width: root.width - 44
        spacing: 16
        Row {
            spacing: 12
            Button { text: qsTr("Release notes"); enabled: root.noticeAvailable; onClicked: root.showNotice() }
            CheckBox { text: qsTr("Show release notes after updates"); checked: root.noticeEnabled; onClicked: { root.noticeEnabledChangedByUser(checked); checked = Qt.binding(function() { return root.noticeEnabled }) } }
        }
        Text { visible: root.noticePreferenceError; text: qsTr("Could not save this preference."); textFormat: Text.PlainText; color: Theme.err }

        QPanel {
            width: parent.width
            title: "Quoin"
            hint: "CORE " + root.version

            QRow {
                title: qsTr("Version")
                description: qsTr("Desktop front end")
                value: root.version
            }

            QRow {
                title: qsTr("HLE core")
                description: qsTr("ARM interpreter plus optional native hot-path compilation")
                value: "quoin-core " + root.version
            }

            QRow {
                title: qsTr("Graphics backend")
                description: qsTr("Qt Quick scene graph · nearest-neighbour integer scaling")
                value: "RHI"
            }

            QRow {
                title: qsTr("Data directory")
                description: qsTr("Where the configuration, screenshots and saves live")
                value: root.dataDir
            }

            QRow {
                title: qsTr("Input mapping")
                description: qsTr("Where keys and chords are saved")
                value: root.inputMapPath
            }
        }

        QPanel {
            width: parent.width
            title: qsTr("Notes")
            hint: "DEMO"

            Item {
                width: parent.width
                implicitHeight: note.implicitHeight + 22
                Text {
                    id: note
                    x: 0
                    y: 0
                    width: parent.width
                    text: qsTr("This build exercises the interface and the render path: the library reads real .mod metadata and the running picture comes from a synthetic session. A real HLE session is not wired in yet; the launch button starts the demo.")
                    color: Theme.dim
                    font.pixelSize: 12
                    font.family: Theme.sans
                    wrapMode: Text.WordWrap
                    lineHeight: 1.65
                }
            }
        }
    }
}
