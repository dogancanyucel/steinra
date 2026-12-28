import Foundation
import Testing
@testable import PulseCore

/// T338: the video decoder of a job's browser counts with the job.
@Suite struct JobHelpersTests {
    typealias T = ActiveWorkTests
    static let decoder = "/System/Library/Frameworks/VideoToolbox.framework/Versions/A/XPCServices/VTDecoderXPCService.xpc/Contents/MacOS/VTDecoderXPCService"
    /// 600 a job, 601 its browser, 602 the browser's own process for pictures; 700 his Chrome. A decoder for each, and a job without one.
    static let rows = [T.row(600, 1, "/bin/bash", mb: 60), T.row(601, 600, "/x/chrome-headless-shell", mb: 300), T.row(602, 601, "/x/chrome-headless-shell", mb: 140),
                       T.row(650, 1, "/bin/bash", mb: 60), T.row(700, 1, "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome", mb: 500),
                       T.row(900, 1, decoder, mb: 7000), T.row(901, 1, decoder, mb: 900), T.row(902, 1, decoder, mb: 99), T.row(903, 1, "/Applications/X.app/Contents/XPCServices/H.xpc/Contents/MacOS/H", mb: 800)]
    static let client: [Int32: Int32] = [900: 602, 901: 700, 902: 602, 903: 602]

    @Test func aHelpersMemoryIsItsClients() {
        #expect(JobHelpers.bytes(Self.rows) { Self.client[$0] } == [602: 7000 << 20, 700: 900 << 20], "a small one is not asked for, and an app's own helper is no helper of macOS's")
        #expect(JobHelpers.bytes(Self.rows) { $0 }.isEmpty && JobHelpers.bytes(Self.rows) { _ in nil }.isEmpty, "named itself, or nobody: as before")
    }

    @Test func aJobCountsWithItEverywhere() {
        let helpers = JobHelpers.bytes(Self.rows) { Self.client[$0] }
        var most = MostMemory()
        most.take([600, 650], rows: Self.rows, myUID: T.me, helpers: helpers)
        #expect(most[600] == 7500 << 20 && most[650] == 60 << 20, "what the gate keeps for its next run")
        let use = ActiveWork.use(under: [600], rows: Self.rows, previous: [:], interval: 5, now: Date(), helpers: helpers)
        #expect(use[600]?.bytes == 7500 << 20)
        let work = ActiveWork.find(Self.rows, previous: [:], interval: 5, myUID: T.me, gateNames: [600: "look.py"], helpers: helpers, cwd: { _ in nil })
        #expect(work.first { $0.pid == 600 }?.bytes == 7500 << 20, "\(work)")
    }
}
