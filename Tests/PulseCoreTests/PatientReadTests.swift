import Foundation
import PulseCore
import Testing

/// T346: one question to macOS hung for minutes, and the gate's look and every waiting job with it.
@MainActor @Suite struct PatientReadTests {
    /// A read that comes back when it is let go, or by itself after 5 s, so that a wait without its limit ends red.
    @MainActor final class Held {
        var go: CheckedContinuation<Void, Never>?
        var asked = 0
        func read() async -> Int {
            asked += 1
            Task { try? await Task.sleep(for: .seconds(5)); letGo() }
            await withCheckedContinuation { go = $0 }
            return 7
        }
        func letGo() { go?.resume(); go = nil }
    }

    @Test func aReadInTimeIsGiven() async {
        var told = 0
        let list = PatientRead(hangs: { told += 1 }, back: { _ in told += 1 })
        #expect(await list.run(within: .seconds(30)) { 7 } == 7)
        #expect(await list.run(within: .seconds(30)) { 8 } == 8 && list.hangsSince == nil && told == 0)
    }

    @Test func aReadThatHangsIsNotWaitedForAndNoSecondBegins() async throws {
        var hung = 0, came: [TimeInterval] = []
        let list = PatientRead(hangs: { hung += 1 }, back: { came.append($0) }), held = Held()
        let began = Date()
        #expect(await list.run(within: .milliseconds(50)) { await held.read() } == nil)
        #expect(list.hangsSince.map { $0 >= began && $0 <= Date() } == true && hung == 1 && came.isEmpty)
        // The next looks go on at once, and leave no thread behind.
        #expect(await list.run(within: .seconds(30)) { await held.read() } == nil)
        #expect(held.asked == 1 && hung == 1)
        // It is back: the next look reads again, and is not cut off by the limit of the one before.
        held.letGo()
        for _ in 0..<500 where list.hangsSince != nil { try await Task.sleep(for: .milliseconds(10)) }
        #expect(list.hangsSince == nil && came.count == 1 && came.first ?? 0 >= 0.05)
        #expect(await list.run(within: .seconds(30)) { 9 } == 9 && hung == 1)
    }

    /// The limit of a read that came back in time is over with it: it cuts off no later one.
    @Test func theLimitOfOneReadIsNotTheNextOnes() async {
        var hung = 0
        let list = PatientRead(hangs: { hung += 1 })
        #expect(await list.run(within: .seconds(1)) { 1 } == 1)
        #expect(await list.run(within: .seconds(30)) { try? await Task.sleep(for: .milliseconds(1_500)); return 2 } == 2 && hung == 0 && list.hangsSince == nil)
    }
}
