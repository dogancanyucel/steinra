// Windows crashed and is up again (T361): one notice to him, and for an hour a line in the state the agents read. The rule is `SystemCrash`.
import Foundation
import PulseCore
import PulseGateKit
import PulseStore
import PulseWinProbes
import WinSDK

/// The crash of this day, once it was read; the gate's look puts it into its state.
nonisolated(unsafe) var systemCrash: SystemCrash?
private struct SystemCrashNews: Sendable { var crash: SystemCrash, isToTell: Bool }
private let systemCrashInbox = NewestInbox<SystemCrashNews>()

/// Read at the start for the agents, whose chats come back with him, and once more a minute later: Windows writes the record as it comes up, now and then after Steinra stands, and takes no
/// notice yet as he signs in. On a worker: the log took 98 ms (2026-12-28).
/// - before: the state the Steinra before this one left, read before the first look wrote over it.
func startSystemCrashRead(before: GateState?) {
    guard let mainWindow, let store = activityStore else { return }
    let window = UInt(bitPattern: mainWindow)
    Task.detached {
        for (generation, wait) in [0, 60].enumerated() {
            try? await Task.sleep(for: .seconds(wait))
            guard let events = CrashEvents.systemRecords(), let crash = SystemCrash.latest(events, before: before, now: Date()) else { continue }
            let isTold = await store.alerts().contains { $0.key == crash.key }
            systemCrashInbox.put(generation, SystemCrashNews(crash: crash, isToTell: wait > 0 && !isTold))
            PostMessageW(HWND(bitPattern: window), crashWorkMessage, 0, 0)
        }
    }
}

func takeSystemCrash() {
    guard let news = systemCrashInbox.take()?.answer else { return }
    systemCrash = news.crash
    if news.isToTell { raise(Alert(kind: .systemCrash, key: news.crash.key, facts: .systemCrash(news.crash), time: Date())) }
}
