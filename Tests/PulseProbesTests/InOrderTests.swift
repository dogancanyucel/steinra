import Foundation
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
}
