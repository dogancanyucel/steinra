import Testing
@testable import PulseCore

/// When Windows' memory is red (T286): full and strained. The runs were recorded on the 16 GB laptop on 2026-12-24 (PLAN.md "T286 the line with compression on"), every second
/// reading of them: seconds, MB available, pages read back a second.
@Suite struct WinMemoryRuleTests {
    typealias Run = [(at: Double, mb: UInt64, pages: Double)]
    /// The seconds at which memory strained.
    static func strained(_ run: Run) -> [Double] {
        var s = WinMemoryRule.Strain()
        return run.compactMap { s.take(available: $0.mb << 20, readBack: $0.pages, at: $0.at) == true ? $0.at : nil }
    }

    /// Everything went as fast as alone in these three, and by 7 or by 4 % available each was red.
    @Test func aMemoryThatIsOnlyFullDoesNotStrain() {
        // A program of 7.8 GB, and a job of 1.5 GB beside it.
        let beside: Run = [
            (51, 809, 320), (53, 942, 281), (55, 952, 574), (57, 973, 422), (59, 973, 8), (61, 983, 0), (63, 973, 0), (65, 973, 0), (67, 983, 144), (69, 952, 16),
            (71, 1034, 1), (73, 1024, 0), (75, 1034, 3), (77, 1044, 29), (79, 1024, 0), (81, 942, 242), (83, 963, 3205), (85, 963, 8), (87, 963, 8), (89, 963, 0),
            (91, 1004, 0), (93, 1014, 26), (95, 993, 1736), (97, 993, 9), (99, 983, 0), (101, 973, 0), (103, 973, 23),
        ]
        // Three programs use 10.5 to 11 GB of noise, all of it all the time.
        let used: Run = [
            (9, 911, 7501), (11, 911, 96), (13, 686, 159), (15, 717, 49), (17, 696, 148), (19, 512, 1251), (21, 604, 14), (23, 594, 155), (26, 481, 454), (28, 532, 15),
            (30, 543, 348), (32, 543, 520), (34, 502, 581), (36, 430, 6170), (38, 481, 923), (40, 502, 627), (42, 481, 365), (44, 471, 348), (46, 481, 347),
            (48, 471, 390),
        ]
        // A program holds 12.7 GB and uses 1.5.
        let rests: Run = [
            (16, 358, 1388), (18, 246, 624), (20, 276, 32), (22, 276, 12), (24, 276, 148), (26, 236, 9077), (28, 246, 1780), (30, 256, 1705), (32, 256, 87),
            (34, 276, 137), (36, 266, 41),
        ]
        #expect(Self.strained(beside).isEmpty && Self.strained(used).isEmpty && Self.strained(rests).isEmpty)
    }

    /// Programs use more than RAM holds, and take 15 to 160 times as long.
    @Test func aStrainedMemoryIsSeenAtOnceAndWithoutABreak() {
        // The program of 12.7 GB uses all of it: Windows' compressed store strains, the disk is hardly read.
        let packed: Run = [
            (40, 205, 34), (42, 205, 585), (44, 102, 5027), (46, 82, 621), (48, 82, 101), (50, 82, 165), (52, 82, 10931), (54, 82, 30), (56, 82, 678), (58, 82, 63),
            (60, 82, 13463), (62, 92, 461), (64, 82, 50), (66, 72, 460), (68, 82, 10583), (70, 82, 11),
        ]
        // Three programs of noise, 11.5 GB and more: it is read from the disk by the gigabyte.
        let noise: Run = [
            (13, 451, 203), (15, 31, 3757), (17, 20, 36802), (20, 41, 77642), (22, 317, 96461), (24, 266, 88809), (26, 358, 98532), (28, 61, 105884), (30, 389, 87646),
            (32, 276, 96956), (34, 297, 93523), (36, 307, 97915), (38, 287, 82768), (40, 51, 80042), (42, 82, 53721), (44, 246, 44487), (46, 205, 68338),
        ]
        let a = Self.strained(packed), b = Self.strained(noise)
        #expect(a == packed.map(\.at).filter { $0 >= a.first ?? 0 } && a.first ?? .infinity <= packed[0].at + 6, "\(a)")
        #expect(b == noise.map(\.at).filter { $0 >= b.first ?? 0 } && b.first ?? .infinity <= noise[0].at + 4, "\(b)")
    }

    @Test func eachSignCountsForTenSecondsAndNeedsNoOther() {
        func after(_ run: Run) -> Bool? {
            var s = WinMemoryRule.Strain(), said: Bool?
            for x in run { said = s.take(available: x.mb << 20, readBack: x.pages, at: x.at) }
            return said
        }
        #expect(after([(0, 149, 0), (2, 400, 0), (10, 400, 0)]) == true, "one reading under 150 MB")
        #expect(after([(0, 149, 0), (2, 400, 0), (10.1, 400, 0)]) == false && after([(0, 150, 0)]) == false)
        #expect(after([(0, 400, 0), (2, 400, 5_000), (4, 400, 5_000), (6, 400, 5_000), (8, 400, 5_000)]) == true)
        #expect(after([(0, 400, 0), (2, 400, 5_000), (4, 400, 5_000), (6, 400, 5_000), (8, 400, 4_996)]) == false, "on the average")
        #expect(after([(0, 400, 0), (2, 400, 90_000), (4, 400, 90_000)]) == false, "a program that starts")
        #expect(after([(0, 400, 0), (2, 400, 10), (17, 400, 6_000)]) == true, "fifteen seconds in which strained memory held Steinra up")
        var unread = WinMemoryRule.Strain()
        #expect(unread.take(available: 400 << 20, readBack: nil, at: 0) == nil && unread.take(available: 100 << 20, readBack: nil, at: 2) == true)
    }

    @Test func itAsksAnewOnlyWhileTheAnswerCounts() {
        #expect(WinMemoryRule.looksAgain(after: nil, free: 12 << 30, total: 16 << 30), "the first reading")
        #expect(!WinMemoryRule.looksAgain(after: 86_400, free: 12 << 30, total: 16 << 30), "a memory with room")
        #expect(!WinMemoryRule.looksAgain(after: 59, free: 1 << 30, total: 16 << 30))
        #expect(WinMemoryRule.looksAgain(after: 60, free: 1 << 30, total: 16 << 30))
    }
}
