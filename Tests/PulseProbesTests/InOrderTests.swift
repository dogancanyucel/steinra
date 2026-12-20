import Foundation
import Synchronization
import Testing
@testable import PulseProbes

@Suite struct InOrderTests {
    actor Log {
        var values: [Int] = []
        func add(_ v: Int) { values.append(v) }
    }

    /// Each job takes a different time; the earlier ones are the slow ones, so jobs left to race would finish newest
    /// first and the oldest value would be written last.
    @MainActor @Test func jobsFinishInTheOrderTheyWereAskedFor() async {
        let queue = InOrder(), log = Log()
        for i in 0..<20 {
            queue.run {
                try? await Task.sleep(for: .milliseconds(20 - i))
                await log.add(i)
            }
        }
        await queue.drain()
        #expect(await log.values == Array(0..<20))
    }

    /// At quit: a save asked for before the final one and run after it must not write over it.
    @MainActor @Test func nothingIsSavedAfterTheLastSave() async {
        let queue = InOrder(), saves = LastSave(), log = Log()
        let written = Written()
        queue.run {
            try? await Task.sleep(for: .milliseconds(50))
            saves.save { written.set("older") }
            await log.add(1)
        }
        saves.save { written.set("first") }
        saves.last { written.set("last") }
        await queue.drain()
        #expect(await log.values == [1], "the queued job did run")
        #expect(written.value == "last")
    }

    final class Written: Sendable {
        private let text = Mutex("")
        var value: String { text.withLock { $0 } }
        func set(_ v: String) { text.withLock { $0 = v } }
    }
}
