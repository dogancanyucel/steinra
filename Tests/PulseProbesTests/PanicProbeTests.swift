import Foundation
import PulseCore
import Testing
@testable import PulseProbes

/// T352: the folder as macOS leaves it, with other programs' reports beside a panic's.
@Suite struct PanicProbeTests {
    @Test func onlyThisDaysPanicsAreRead() throws {
        let fm = FileManager.default, folder = fm.temporaryDirectory.appendingPathComponent("t352-" + UUID().uuidString)
        defer { try? fm.removeItem(at: folder) }
        #expect(PanicProbe.recent(in: folder.path) == nil, "a folder nobody may read says nothing")
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        #expect(PanicProbe.recent(in: folder.path) == [])
        let now = Date(), format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX"); format.dateFormat = "yyyy-MM-dd HH:mm:ss.SS Z"
        func write(_ name: String, ago: TimeInterval, driver: String) throws {
            let head = "{\"bug_type\":\"210\",\"timestamp\":\"\(format.string(from: now - ago))\"}\n{\"panicString\":\"Kernel Extensions in backtrace:\\n \(driver)(1.0)[A]@0x1\\n\"}"
            let file = folder.appendingPathComponent(name)
            // As long as a real one: only its beginning is read.
            try Data((head + String(repeating: " ", count: 400_000)).utf8).write(to: file)
            try fm.setAttributes([.modificationDate: now - ago], ofItemAtPath: file.path)
        }
        try write("panic-full-new.0002.panic", ago: 60, driver: "com.maker.new")
        try write("panic-full-old.0002.panic", ago: 200_000, driver: "com.maker.old")
        try write("Cairn_new.ips", ago: 60, driver: "com.maker.none")
        let found = try #require(PanicProbe.recent(in: folder.path, now: now))
        let one = try #require(found.first)
        #expect(found.count == 1 && one.driver == "com.maker.new" && abs(one.time.timeIntervalSince(now - 60)) < 1)
    }

    /// Read before the first look writes over the last state, told once a crash, and put into every look's state.
    @Test func theGateReadsItOnceItStarts() throws {
        let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        func source(_ name: String) throws -> String { try String(contentsOf: repo.appendingPathComponent("Sources/Pulse/" + name), encoding: .utf8) }
        let gate = try source("GateKeeper.swift")
        #expect(gate.contains("let before = files.state()\n            timedNotices = TimedNotices(last: before)\n            Task { await readCrash(before: before) }"))
        #expect(gate.contains("for wait in [0, 60] {") && gate.contains("if wait > 0 { tell?(Alert(kind: .systemCrash, key: crash.key,") && gate.contains("crash = systemCrash\n") && gate.contains("app: Self.app, crash: crash,"))
        #expect(try source("Monitor.swift").contains("![.timedJob, .systemCrash].contains(a.kind) || !self.alerts.contains(where: { $0.key == a.key })"))
    }
}
