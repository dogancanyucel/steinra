import Foundation
import Testing
@testable import PulseCore
@testable import PulseText

/// T361: what he reads after a blue screen.
@Suite struct SystemCrashWordsTests {
    init() { English.use() }
    static let now = Date(timeIntervalSince1970: 1_798_431_330)

    @Test func theNoticeSaysWhenWhichDriverAndWhatWasCutOff() {
        let crash = SystemCrash(back: Self.now - 60, last: Self.now - 140, stop: "0x116", driver: "nvlddmkm.sys", jobs: ["gnomando-first", "cvar-ab"])
        func alert(_ c: SystemCrash) -> Alert { Alert(kind: .systemCrash, key: c.key, facts: .systemCrash(c), time: Self.now) }
        #expect(alert(crash).titleText(.windows) == "Windows crashed at \(Format.moment(crash.at, from: Self.now))" && alert(crash).titleText(.mac).hasPrefix("macOS crashed at "))
        #expect(alert(crash).bodyText(.windows) == "It names this driver: nvlddmkm.sys. These jobs were cut off: gnomando-first and cvar-ab.")
        #expect(alert(SystemCrash(back: Self.now)).bodyText(.windows).isEmpty)
        #expect(!alert(SystemCrash(back: Self.now, jobs: ["a", "b", "c", "d", "e"])).bodyText(.windows).contains("e."), "four names are enough for a notice")
        #expect(AlertKind.systemCrash.title(.windows) == "System crash")
    }
}
