import QtQuick
import QtTest
import Quoin 1.0

Item {
    width: 1000
    height: 650
    LibraryView { id: library; anchors.fill: parent }
    SignalSpy { id: launched; target: library; signalName: "launchRequested" }
    SignalSpy { id: configured; target: library; signalName: "openPack" }
    TestCase {
        name: "DesktopLibrary"
        when: windowShown
        property var first: ({ title: "中文应用 / 한글", path: "D:/library/a/main.mod", build: "1.0", width: 240, height: 320 })
        property var second: ({ title: "日本語 / Application", path: "D:/library/b/main.mod", build: "2.0", width: 176, height: 220 })
        function init() {
            library.allPacks = [first, second]
            library.packs = [first, second]
            wait(20)
            var list = findChild(library, "applicationList")
            list.currentIndex = 0
            launched.clear()
            configured.clear()
        }
        function test_keyboardLaunchAndConfigure() {
            var list = findChild(library, "applicationList")
            list.forceActiveFocus()
            keyClick(Qt.Key_Down)
            compare(library.selectedPack.path, second.path)
            keyClick(Qt.Key_Return)
            compare(launched.count, 1)
            compare(launched.signalArguments[0][0].path, second.path)
            keyClick(Qt.Key_Space)
            compare(configured.count, 1)
        }
        function test_emptySearchDisablesActions() {
            library.packs = []
            wait(20)
            compare(library.selectedPack, null)
            verify(!findChild(library, "launchApplication").enabled)
            verify(!findChild(library, "configureApplication").enabled)
            library.packs = [second]
            wait(20)
            compare(library.selectedPack.path, second.path)
        }
        function test_selectionFollowsPathOnSort() {
            var list = findChild(library, "applicationList")
            list.currentIndex = 1
            compare(library.selectedPack.path, second.path)
            library.packs = [second, first]
            wait(20)
            compare(library.selectedPack.path, second.path)
        }
        function test_largeLibraryVirtualizesRows() {
            var rows = []
            for (var i = 0; i < 1000; i++) rows.push({ title: "Application " + i, path: "D:/library/" + i + ".mod", build: "1" })
            library.packs = rows
            wait(50)
            var list = findChild(library, "applicationList")
            compare(list.count, 1000)
            verify(list.contentItem.children.length < 100, "offscreen rows must not all be instantiated")
            list.currentIndex = 999
            list.positionViewAtIndex(999, ListView.Contain)
            wait(20)
            compare(library.selectedPack.path, rows[999].path)
            verify(list.currentItem.width > 0)
        }
        function test_launchButtonUsesSelection() {
            var button = findChild(library, "launchApplication")
            mouseClick(button)
            compare(launched.count, 1)
            compare(launched.signalArguments[0][0].path, first.path)
        }
    }
}
