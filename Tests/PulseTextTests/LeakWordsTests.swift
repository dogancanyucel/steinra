import Foundation
import Testing
@testable import PulseCore
@testable import PulseText

/// T43's notification: the app by name, how much it grew in how long, and what frees it — never a certainty.
@Suite struct LeakWordsTests {
    init() { English.use() }
    let gb: UInt64 = 1_073_741_824

    func leak(_ app: String) -> Alert {
        Alert(kind: .leak, key: "leak:1:2", facts: .leak(app: app, fromBytes: 2 * gb, toBytes: 3 * gb + gb / 5, hours: 4),
              time: Date(timeIntervalSince1970: 1_800_000_000))
    }

    @Test func theNotificationNamesTheAppTheGrowthAndTheCure() {
        let a = leak("Google Chrome")
        #expect(a.titleText == "Google Chrome keeps taking memory")
        #expect(a.bodyText.contains("from 2.0 GB to 3.2 GB"))
        #expect(a.bodyText.contains("4"))
        #expect(a.bodyText.contains("Quitting and reopening it"))
        #expect(!a.titleText.contains("{") && !a.bodyText.contains("{"))
    }

    /// The memory no readable process holds has its own words in every list; the alert reads it the same way.
    @Test func theRemainderReadsAsInTheLists() {
        #expect(leak(RunningList.remainderName).titleText.hasPrefix(t(.groupKernelAndRoot)))
    }

    /// The week's list names the kind, and the menu bar warning does not light for it (a one-off notice).
    @Test func theKindHasANameAndLightsNoWarning() {
        #expect(AlertKind.leak.title == "Memory leak")
        #expect(WarningReason.current(holding: [.leak], hot: false).isEmpty)
    }
}
