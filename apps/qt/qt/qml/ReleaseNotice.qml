import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quoin 1.0
import "qrc:/release/release-notice.mjs" as Notice

Popup {
    id: root
    property var backend: null
    property var notice: null
    property var noticeState: ({ sequence: 0, lastShown: 0, disabled: false })
    property bool preferenceError: false
    readonly property var content: notice ? Notice.noticeContent(notice, backend && backend.languageInEffect ? backend.languageInEffect : Qt.locale().name) : ({ title: "", items: [] })
    readonly property bool automaticEnabled: !noticeState.disabled
    modal: true
    focus: true
    closePolicy: Popup.CloseOnEscape | Popup.CloseOnPressOutside
    parent: Overlay.overlay
    width: Math.min(560, parent ? parent.width - 40 : 560)
    height: Math.min(440, parent ? parent.height - 40 : 440)
    anchors.centerIn: parent
    padding: 24
    background: Rectangle { color: Theme.card; border.color: Theme.line; radius: 8 }
    Overlay.modal: Rectangle { color: "#b3000000" }

    function initialize() {
        if (!backend) return
        var previous = backend.readReleaseNoticeState()
        var plan = Notice.planNotice(backend.releaseNoticeSource, backend.version, "qt", previous, Date.now())
        notice = plan.notice
        noticeState = plan.next || Notice.readNoticeState(backend.readReleaseNoticeState())
        if (plan.next && backend.claimReleaseNoticeState(previous, JSON.stringify(plan.next)) && plan.show && !backend.running) open()
    }
    function setAutomatic(enabled) {
        var saved = backend && backend.setReleaseNoticeDisabled(!enabled)
        preferenceError = !saved
        if (saved) noticeState = Notice.readNoticeState(backend.readReleaseNoticeState())
    }
    function showNotes() { if (notice) open() }
    Component.onCompleted: Qt.callLater(initialize)

    contentItem: ColumnLayout {
        spacing: 12
        Text { Layout.fillWidth: true; text: root.content.title; textFormat: Text.PlainText; color: Theme.text; font.pixelSize: 21; wrapMode: Text.Wrap }
        Text { text: root.notice ? "Quoin · " + root.notice.version : ""; textFormat: Text.PlainText; color: Theme.mute; font.pixelSize: 12 }
        ScrollView {
            Layout.fillWidth: true
            Layout.fillHeight: true
            clip: true
            contentWidth: availableWidth
            Column {
                width: parent.width
                spacing: 12
                Repeater {
                    model: root.content.items
                    Text { required property string modelData; width: parent.width; text: "• " + modelData; textFormat: Text.PlainText; color: Theme.text; wrapMode: Text.Wrap; font.pixelSize: 14; lineHeight: 1.4 }
                }
            }
        }
        CheckBox { text: qsTr("Show release notes after updates"); checked: root.automaticEnabled; onClicked: { root.setAutomatic(checked); checked = Qt.binding(function() { return root.automaticEnabled }) } }
        Text { visible: root.preferenceError; Layout.fillWidth: true; text: qsTr("Could not save this preference."); textFormat: Text.PlainText; color: Theme.err; wrapMode: Text.Wrap }
        Button { text: qsTr("Got it"); onClicked: root.close() }
    }
}
