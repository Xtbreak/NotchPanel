@testable import NotchPanelUI
import Testing

struct RecordingSummaryBodyTests {
    @Test("只去掉同名首行与后续空行，保留二级标题、缩进、换行及后续标题")
    func stripsOnlyMatchingHeading() {
        let title = "总结 🎙️"
        let body = "## 核心结论\r\n\r\n- 事项\r\n\r\n# 总结 🎙️\r\n"
        for prefix in ["# \(title)\n", "#  \(title)  \r\n \t\r\n", "# \(title)\n\n\n"] {
            let summary = RecordingSummaryBody(prefix + body, title: title)
            #expect(summary.content == body)
            #expect(summary.titlePrefix == prefix)
        }
        let code = RecordingSummaryBody("# 代码\n\n    print(1)\n", title: "代码")
        #expect(code.content == "    print(1)\n")
        #expect(RecordingSummaryBody("# 标题", title: "标题").content.isEmpty)
    }

    @Test("不同标题、小节、围栏及纯文本原样保留", arguments: [
        "# 另一个标题\n正文", "## 同名\n下一节", "同名\n正文", "    # 同名\n", "~~~\n# 同名\n~~~", ""
    ])
    func preserveBody(_ markdown: String) {
        let summary = RecordingSummaryBody(markdown, title: "同名")
        #expect(summary.content == markdown)
        #expect(summary.titlePrefix.isEmpty)
    }
}
