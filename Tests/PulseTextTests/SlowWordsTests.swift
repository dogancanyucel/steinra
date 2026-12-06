import Foundation
import Testing
@testable import PulseCore
@testable import PulseText

/// T42's sentence: the cause first, then who is behind it when known; the button names the page it opens.
@Suite struct SlowWordsTests {
    init() { English.use() }
    let gb: UInt64 = 1_000_000_000

    @Test func redMemoryNamesTheBiggestGroupAsThePressureAlertDoes() {
        let text = SlowCause.memoryFull(biggest: GroupMemory(group: .browsers, bytes: 9 * gb)).text
        #expect(text.hasPrefix("Memory pressure is red"))
        #expect(text.contains("Biggest now: Browsers"))
        #expect(!SlowCause.memoryFull(biggest: nil).text.contains("Biggest"))
    }

    @Test func busyProcessorNamesTheApp() {
        let chrome = AppCPU(name: "Google Chrome", group: .browsers, percent: 42, appPath: "/Applications/Google Chrome.app")
        let text = SlowCause.cpuBusy(total: 93, top: chrome).text
        #expect(text.contains("The processor is busy (93"))
        #expect(text.contains("Google Chrome uses 42"))
        #expect(SlowAction.quit(name: "Google Chrome", appPath: "/x").title == "Quit Google Chrome")
    }

    @Test func nothingAndNotKnownSayWhichAndNameTheApp() {
        #expect(SlowCause.nothingFound.text.contains(ThisApp.name))
        #expect(SlowCause.notKnown.text.hasPrefix("Not known"))
        #expect(SlowCause.nothingFound.text != SlowCause.notKnown.text)
    }

    @Test func buttonsUseThePagesOwnNames() {
        #expect(SlowAction.freeMemory.title == t(.sectionOptimize))
        #expect(SlowAction.cleanDisk.title == t(.sectionDisk))
        #expect(SlowAction.myJobs.title == t(.sectionJobs))
    }

    /// No argument left unfilled in any cause's sentence.
    @Test func noBracesLeft() {
        let causes: [SlowCause] = [.memoryFull(biggest: nil), .hot(top: nil), .diskFull(percentFree: 9),
                                   .memoryTight(swap: 6 * gb), .spotlight(percent: 25), .cpuBusy(total: 90, top: nil),
                                   .gpuBusy(percent: 97), .nothingFound, .notKnown]
        for c in causes { #expect(!c.text.contains("{"), "\(c)") }
    }
}
