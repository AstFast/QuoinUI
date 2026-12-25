import QtQuick
import QtTest
import Quoin 1.0
Item {
    width: 1000; height: 650
    QtObject {
        id: backend
        property string deviceFile: ":/devices/kddi-w53s.json"
        property string authProfile: ""
        property string platformName: "auto"
        property string carrierName: "auto"
        property string savedPath: ""
        property string problem: ""
        property string document: '{"version":"1.0","identity":{"model_name":"W53S"},"screen":{"width":240,"height":432}}'
        signal settingsChanged()
        function deviceProfiles() { return [{path:"",name:"Default",builtin:true}, {path:":/devices/kddi-w53s.json",name:"W53S",builtin:false,own:false}, {path:"/managed/mine.json",name:"Mine",builtin:false,own:true}] }
        function authProfiles() { return [] }
        function deviceProfileText(path) { return document }
        function devicesDir() { return "/managed" }
        function deviceTitle(path) { return "W53S" }
        function deviceSummary(path) { return "240×432" }
        function deviceCheck(text) { return problem }
        function newDevicePath(stem) { return "/managed/" + stem + ".json" }
        function saveDeviceFile(path,text) { savedPath = path; return true }
        function readTextFile(path) { return document }
    }
    HandsetView { id: view; anchors.fill: parent; bridge: backend }
    TestCase {
        name: "HandsetProfiles"
        when: windowShown
        function init() {
            backend.deviceFile = ":/devices/kddi-w53s.json"
            backend.savedPath = ""
            backend.problem = ""
            backend.document = '{"version":"1.0","identity":{"model_name":"W53S"},"screen":{"width":240,"height":432}}'
            view.source = "all"
            view.reload()
        }
        function test_shippedFilterShowsPackagedProfiles() {
            view.source = "shipped"
            compare(view.entries().length, 1)
            compare(view.entries()[0].path, ":/devices/kddi-w53s.json")
            view.source = "own"
            compare(view.entries().length, 1)
            compare(view.entries()[0].path, "/managed/mine.json")
        }
        function test_editPackagedProfileSavesUserCopy() {
            view.beginEdit(":/devices/kddi-w53s.json")
            view.saveDraft()
            verify(backend.savedPath.indexOf("/managed/") === 0)
            compare(backend.deviceFile, backend.savedPath)
        }
        function test_invalidDocumentNotSaved() {
            view.beginEdit(":/devices/kddi-w53s.json")
            backend.problem = "Invalid JSON"
            view.saveDraft()
            compare(backend.savedPath, "")
            compare(view.verdict, "Invalid JSON")
        }
        function test_missingProfileShowsError() {
            backend.document = '{"error":"profile missing"}'
            view.loadFacts()
            compare(view.factsError, "profile missing")
        }
    }
}
