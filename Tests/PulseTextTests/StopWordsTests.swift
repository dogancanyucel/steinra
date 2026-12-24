import Foundation
import Testing
@testable import PulseCore
@testable import PulseText

/// T229: what he is told before a Stop is what it does.
@Suite struct StopWordsTests {
    init() { English.use() }
    static func item(_ kind: WorkItem.Kind, _ name: String) -> WorkItem { WorkItem(kind: kind, name: name, detail: "Gnomando", cpuPercent: nil, bytes: 0, started: nil, pid: 7) }

    @Test func aChatsJobsAreNotSaidToEndWithIt() {
        let chat = StopWords.withoutWindow(Self.item(.claudeSession, "Claude Code"))
        #expect(chat == t(.jobStopChatWindows) && chat.contains("row of their own go on") && !chat.contains("everything"), "\(chat)")
        for kind in [WorkItem.Kind.command, .render] {
            #expect(StopWords.withoutWindow(Self.item(kind, "make")) == tf(.jobStopNoWindowWindows, ["job": "make"]))
        }
    }
}
