import QtQuick
import QtTest
import "../../../../shared/release-notice.mjs" as Notice

TestCase {
    name: "ReleaseNoticePolicy"
    function source(sequence) { return JSON.stringify({schema:1,enabled:true,version:"test",sequence:sequence,platforms:["qt","web"],content:{en:{title:"Notes",items:["Literal <b>text</b>"]}}}) }
    function test_emptyNotice() {
        compare(Notice.parseNotice("", "test", "qt"), null)
        var result = Notice.planNotice("  \n", "test", "qt", "", 172800000)
        compare(result.show, false)
        compare(result.notice, null)
        compare(result.next, null)
    }
    function test_samePolicyInQtEngine() {
        var text=source(2)
        verify(Notice.parseNotice(text,"test","qt") !== null)
        compare(Notice.parseNotice(text,"other","qt"),null)
        compare(Notice.planNotice(text,"test","qt","",172800000).show,false)
        var result=Notice.planNotice(text,"test","qt",JSON.stringify({sequence:1,lastShown:0,disabled:false}),172800000)
        verify(result.show)
        compare(Notice.planNotice(text,"test","qt",JSON.stringify(result.next),345600000).show,false)
        compare(Notice.noticeContent(result.notice,"ja").items[0],"Literal <b>text</b>")
    }
    function test_noCommandsOrNagging() {
        var data=JSON.parse(source(2));data.url="https://example.com"
        compare(Notice.parseNotice(JSON.stringify(data),"test","qt"),null)
        compare(Notice.planNotice(source(2),"test","qt",JSON.stringify({sequence:1,lastShown:0,disabled:true}),172800000).show,false)
        compare(Notice.planNotice(source(2),"test","qt",JSON.stringify({sequence:1,lastShown:172799999,disabled:false}),172800000).show,false)
    }
}
