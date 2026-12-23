import Foundation
import Testing
@testable import PulseCore

/// The Windows rail lists the Mac's pages in the Mac's order with the Mac's icons, drawn by Steinra (T51, owner
/// 2026-11-22, his photo of the Mac's open rail).
@Suite struct RailPageTests {
    /// The Mac's names for the pages Windows names differently.
    static let macName: [RailPage: String] = [.freeUp: "optimize"]
    /// The SF Symbol each LineIcon stands for.
    static let symbol: [LineIcon: String] = [
        .gauge: "gauge.with.dots.needle.67percent", .stethoscope: "stethoscope", .chart: "chart.xyaxis.line",
        .bellBadge: "bell.badge", .hourglass: "hourglass", .boltCircle: "bolt.circle", .drive: "internaldrive",
        .stack: "square.stack.3d.down.right", .powerCircle: "power.circle", .binSquare: "trash.square",
        .arrowsCircle: "arrow.triangle.2.circlepath", .laptop: "laptopcomputer", .gear: "gearshape",
        .exclamationOctagon: "exclamationmark.octagon",
        .heart: "heart", .arrowDownCircle: "arrow.down.circle", .ladybug: "ladybug",
    ]

    static func macWindow() throws -> String {
        try String(contentsOf: ThisAppTests.repo.appendingPathComponent("Sources/Pulse/MainWindow.swift"), encoding: .utf8)
    }

    static func name(_ page: RailPage) -> String { macName[page] ?? "\(page)" }
    /// The Mac's pages Windows does not list at the Mac's place: Update apps (Homebrew) is done on Windows by its own
    /// Update drivers & apps after Uninstall apps (T94, owner 2026-11-29).
    static let notOnWindowsRail: Set<String> = ["updateApps"]

    @Test func thePagesAreTheMacsInTheMacsOrder() throws {
        let mac = try Self.macWindow()
        let line = try #require(mac.split(separator: "\n").first { $0.contains("case overview,") })
        let macOrder = line.replacingOccurrences(of: "case", with: "").split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !Self.notOnWindowsRail.contains($0) }
        #expect(RailPage.macPages.map(Self.name) == macOrder)
        #expect(RailPage.listed(laptop: false).filter { $0 != .updates } == RailPage.macPages.filter { $0 != .settings })
    }

    /// Update drivers & apps (T94) is Windows' own page on every PC, right after Uninstall apps.
    @Test func updatesFollowsUninstallAppsOnEveryPC() {
        for laptop in [false, true] {
            let pages = RailPage.listed(laptop: laptop)
            #expect(pages.firstIndex(of: .updates) == pages.firstIndex(of: .uninstall).map { $0 + 1 })
        }
        #expect(!RailPage.macPages.contains(.updates))
    }

    /// Laptop (G-Helper's job, T82) is Windows' own page: last of the top list on an ASUS laptop, absent elsewhere.
    @Test func laptopIsListedLastOnlyOnAnAsusLaptop() {
        let asus = RailPage.listed(laptop: true)
        #expect(asus.count == 13 && asus.last == .laptop && !asus.contains(.settings))
        #expect(!RailPage.listed(laptop: false).contains(.laptop))
        #expect(!RailPage.macPages.contains(.laptop))
    }

    @Test func eachPageHasTheMacsIcon() throws {
        let mac = try Self.macWindow()
        for page in RailPage.macPages {
            let symbol = try #require(Self.symbol[page.icon])
            #expect(mac.contains("case .\(Self.name(page)): \"\(symbol)\""), "\(page) should be \(symbol) as on the Mac")
        }
        // The links at the bottom: the Mac's railLink calls.
        for link in RailLink.allCases {
            let symbol = try #require(Self.symbol[link.icon])
            #expect(mac.contains("railLink(\"\(symbol)\""), "\(link) should be \(symbol) as on the Mac")
        }
    }

    @Test func everyIconIsUsedOnceAndDrawnDifferently() {
        let used = RailPage.allCases.map(\.icon) + RailLink.allCases.map(\.icon)
        #expect(Set(used).count == used.count)
        #expect(Set(used) == Set(LineIcon.allCases))
        let masks = LineIcon.allCases.map { $0.mask(size: 18) }
        #expect(Set(masks.map { $0.map { ($0 * 10).rounded() } }).count == masks.count)
    }

    /// Windows' own place for a page's job is a Settings page, kept only where the page sends the person there (Open at
    /// login's card for the entries only Settings switches).
    @Test func windowsSettingsAreSettingsPagesOnlyWhereAPageSendsThere() {
        #expect(RailPage.allCases.filter { $0.windowsSettings != nil } == [.login, .updates])
        #expect(RailPage.login.windowsSettings?.hasPrefix("ms-settings:") == true)
        #expect(RailPage.updates.windowsSettings == "ms-settings:windowsupdate")
    }

    /// T192 W7: a Free up memory quit waiting for its answer, or its Force Quit… standing (until the program ends or is
    /// forced), adds the process walk on every page and takes no page's own read away; before, My jobs, History and
    /// Laptop read nothing while it stood, and a job started meanwhile got no row.
    @Test func aWaitingQuitAddsTheWalkAndKeepsThePagesOwnRead() {
        #expect(RailPage.jobs.ownRead == .jobs && RailPage.history.ownRead == .history && RailPage.laptop.ownRead == .laptop)
        for page in RailPage.allCases {
            #expect(page.walksPrograms(quitWaiting: true), "\(page) loses a waiting quit's answer")
            #expect(page.walksPrograms(quitWaiting: false) == (page.ownRead == .programs), "\(page) walks for nothing")
        }
        // Clean up disk's 5 s walk cost 1.01-1.25 % of a core against the 1 % budget (2026-11-22).
        #expect(RailPage.disk.ownRead == .nothing && !RailPage.disk.walksPrograms(quitWaiting: false))
        #expect([RailPage.overview, .freeUp, .login].allSatisfy { $0.ownRead == .programs })
        #expect(PageRead.jobs.repaints && PageRead.history.repaints && PageRead.repaint.repaints)
        #expect(!PageRead.laptop.repaints && !PageRead.nothing.repaints)
    }
}

@Suite struct LineIconTests {
    @Test func everyPointLiesOnTheGridWithRoomForTheLine() {
        for icon in LineIcon.allCases {
            #expect(!icon.strokes.isEmpty)
            for stroke in icon.strokes {
                for p in stroke.points {
                    let margin = stroke.width / 2
                    #expect(p.x - margin >= 0 && p.x + margin <= LineIcon.grid, "\(icon) \(p)")
                    #expect(p.y - margin >= 0 && p.y + margin <= LineIcon.grid, "\(icon) \(p)")
                }
            }
        }
    }

    /// On a line the pixel is covered; a line's width away it is not; half a pixel past the line's edge it is half.
    @Test func coverageFollowsTheLine() {
        let icon = LineIcon.chart  // its x axis runs along y = 20.5 from x = 3.5 to 21
        #expect(icon.coverage(x: 12, y: 20.5, pixel: 1) == 1)
        #expect(icon.coverage(x: 12, y: 20.5 + LineIcon.line, pixel: 1) == 0)
        #expect(abs(icon.coverage(x: 12, y: 20.5 + LineIcon.line / 2, pixel: 1) - 0.5) < 1e-9)
        #expect(icon.coverage(x: 1, y: 1, pixel: 1) == 0)
    }

    /// The rail's 18 pt icon at 100 % and 150 %: a real drawing, neither empty nor a filled square.
    @Test func aMaskHasInkButIsMostlyClear() {
        for icon in LineIcon.allCases {
            for size in [18, 27] {
                let mask = icon.mask(size: size)
                let ink = mask.reduce(0, +) / Float(mask.count)
                #expect(mask.count == size * size)
                #expect(ink > 0.08 && ink < 0.5, "\(icon) at \(size) px covers \(ink)")
            }
        }
        #expect(LineIcon.gauge.mask(size: 0).isEmpty)
    }
}
