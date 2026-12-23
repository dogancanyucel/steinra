import Foundation
import PulseWinProbes
import Testing

/// W4 (the Mac's T192 scan): the game frame lists every heavy job (T173), but its Pause and Stop... buttons had ids in
/// two bands of eight (150-157, 160-167) and reachable twins only for those eight: from the ninth job on a click did
/// nothing, and a band widened alone gives the tenth job's Pause the first job's Stop... (160). T202 (G5-1): program
/// ticks were `170 + i`, so the 21st program's tick was Pause all heavy jobs (190) and Quit ticked was the 24th's.
@Suite struct GamerJobIDsTests {
    static let preview = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().appendingPathComponent("Sources/PulseWin/Preview.swift")

    @Test func everyJobsTwoButtonsHaveIdsOfTheirOwn() {
        let ids = (0..<1000).flatMap { [GamerJobIDs.pause($0), GamerJobIDs.stop($0)] }
        #expect(Set(ids).count == ids.count)
        #expect(ids.allSatisfy { $0 >= GamerJobIDs.first && $0 < GamerJobIDs.tickFirst })
    }

    /// 500 jobs and 500 programs: every button id is its own and fits WM_COMMAND's 16 bits; a line past its band gets
    /// no button rather than another line's id.
    @Test func everyProgramsTickHasAnIdNoOtherButtonHas() {
        let jobs = (0..<500).flatMap { [GamerJobIDs.pause($0), GamerJobIDs.stop($0)] }
        let ticks = (0..<500).map(GamerJobIDs.tick)
        let all = jobs + ticks + Array(100...195)
        #expect(Set(all).count == all.count)
        #expect(all.allSatisfy { $0 <= GamerJobIDs.largest })
        #expect(GamerJobIDs.tick(GamerJobIDs.ticks) > GamerJobIDs.largest)
        #expect(GamerJobIDs.pause(GamerJobIDs.jobs) > GamerJobIDs.largest && GamerJobIDs.tick(-1) > GamerJobIDs.largest)
    }

    @Test func lineIdsComeFromTheirBandsAndSitAboveEveryFixedOne() throws {
        let text = try String(contentsOf: Self.preview, encoding: .utf8)
        let start = try #require(text.range(of: "var id: Int32 {"))
        let end = try #require(text.range(of: "var name: String {", range: start.upperBound..<text.endIndex))
        let switchText = String(text[start.upperBound..<end.lowerBound])
        #expect(switchText.contains("case .gamerJobPause(let i): GamerJobIDs.pause(i)"))
        #expect(switchText.contains("case .gamerJobStop(let i): GamerJobIDs.stop(i)"))
        #expect(switchText.contains("case .gamerTick(let i): GamerJobIDs.tick(i)"))
        // Every fixed id is a number after ": " (a band's start, before its "+").
        let fixed = switchText.split(separator: "\n").compactMap { line -> Int32? in
            guard let colon = line.range(of: ": ") else { return nil }
            return Int32(line[colon.upperBound...].prefix { $0.isNumber })
        }
        #expect(fixed.count >= 15, "the id switch was not read")  // 17 fixed ids and bands on 2026-12-21
        // A band's last id: its start plus the largest case it holds (the chips, at most 10).
        #expect(fixed.allSatisfy { $0 + 10 < GamerJobIDs.first })
    }
}
