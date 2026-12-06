import Testing
@testable import PulseCore
@testable import PulseText

@Suite struct MenuLabelTests {
    init() { English.use() }

    @Test func usedAndFreeAddUpAndTheBarRoundsToTwoPercent() {
        let gb: UInt64 = 1 << 30
        let pages = VMPages(internalPages: 12 * gb / 16384, purgeable: 0, external: 0, wired: 0, compressor: 0, free: 0)
        let m = MemorySnapshot(pages: pages, pageSize: 16384, total: 32 * gb, swapUsed: 0, swapTotal: 0, pressure: .normal, freePercent: 90)
        let l = MenuLabel(memory: m)
        #expect(l.used == "12.0 GB" && l.free == "20.0 GB")
        #expect(l.usedFraction == 0.38)   // 12/32 = 0.375 → nearest 2 % step
        #expect(l.level == .normal)
    }

    /// Windows has no `MemorySnapshot` (T51): the same label from plain figures is the Mac's label, word for word.
    @Test func plainFiguresMakeTheSameLabelAsASnapshot() {
        let gb: UInt64 = 1 << 30
        let pages = VMPages(internalPages: 12 * gb / 16384, purgeable: 0, external: 0, wired: 0, compressor: 0, free: 0)
        let m = MemorySnapshot(pages: pages, pageSize: 16384, total: 32 * gb, swapUsed: 0, swapTotal: 0, pressure: .normal, freePercent: 90)
        let items = LabelItems(stored: "ram,cpu,gpu,temperature,disk")
        #expect(MenuLabel(usedBytes: 12 * gb, totalBytes: 32 * gb, level: .normal, cpuPercent: 7, hottest: 60, gpuPercent: 3,
                          diskFree: 200_000_000_000, items: items)
                == MenuLabel(memory: m, cpuPercent: 7, hottestSoC: 60, gpuPercent: 3, diskFree: 200_000_000_000, items: items))
        let unread = MenuLabel(usedBytes: 5 * gb, totalBytes: 0, level: .normal)
        #expect(unread.used == "—" && unread.free == "—" && unread.level == .unknown, "no total is no reading, not 0 GB")
    }

    /// The screen reader's sentence (VoiceOver on the Mac, UI Automation on Windows): the warning first, then the shown
    /// values in the label's order, and nothing for a value not shown.
    @Test func theSpokenLabelPutsTheWarningFirstAndReadsOnlyWhatIsShown() {
        let gb: UInt64 = 1 << 30
        let l = MenuLabel(usedBytes: 12 * gb, totalBytes: 32 * gb, level: .normal, cpuPercent: 7, gpuPercent: 3,
                          warnings: [.disk], items: LabelItems(stored: "ram,cpu"))
        #expect(l.spoken.hasPrefix("Warning: " + WarningReason.disk.text))
        #expect(l.spoken.hasSuffix("Memory: 12.0 GB used, 20.0 GB free, pressure Normal. CPU 7%"), "\(l.spoken)")
        #expect(!l.spoken.contains("GPU"))
    }

    /// Windows has no pressure level and no chip point (T64): its sentence names neither, the Mac's keeps both.
    @Test func windowsSpeaksNoPressureAndNoChipPoint() {
        let gb: UInt64 = 1 << 30
        let l = MenuLabel(usedBytes: 12 * gb, totalBytes: 32 * gb, level: .unknown, hottest: 61,
                          items: LabelItems(stored: "ram,temperature"))
        #expect(l.spoken(for: .windows) == "Memory: 12.0 GB used, 20.0 GB free. Temperature 61°C")
        #expect(l.spoken == "Memory: 12.0 GB used, 20.0 GB free, pressure Unknown. Hottest chip point 61°C")
    }

    /// Windows' disk is the system disk: Narrator read the top bar's "Startup disk 241 GB free", the Mac's name
    /// (T113 part 14, 2026-12-06).
    @Test func windowsSpeaksOfTheSystemDisk() {
        let items = LabelItems(stored: "disk")
        let read = MenuLabel(usedBytes: 0, totalBytes: 0, level: .unknown, diskFree: 241_000_000_000, items: items)
        #expect(read.spoken(for: .windows) == "System disk 241 GB free")
        #expect(read.spoken == "Startup disk 241 GB free")
        #expect(MenuLabel(usedBytes: 0, totalBytes: 0, level: .unknown, items: items).spoken(for: .windows) == "System disk not read yet")
        #expect(LabelItem.disk.spoken(for: .windows) == "free space on the system disk")
        #expect(LabelItem.disk.spoken == "free space on the startup disk")
    }

    @Test func noReadingShowsDashesNotZero() {
        let l = MenuLabel(memory: nil)
        #expect(l.used == "—" && l.free == "—" && l.level == .unknown)
    }

    /// The second row (owner, 2026-11-14): CPU load and the hottest SoC die, whole numbers so the label redraws only
    /// when a shown digit changes.
    @Test func secondRowShowsCPUAndTheHottestDieRounded() {
        let l = MenuLabel(memory: nil, cpuPercent: 23.4, hottestSoC: 51.6)
        #expect(l.cpu == "CPU 23%" && l.temperature == "52°C")
        #expect(MenuLabel(memory: nil, cpuPercent: 23.2, hottestSoC: 51.9) == l, "same shown numbers → no redraw")
    }

    @Test func cpuIsClampedAndMissingReadingsShowDashes() {
        #expect(MenuLabel(memory: nil, cpuPercent: 104).cpu == "CPU 100%")
        #expect(MenuLabel(memory: nil, cpuPercent: -1).cpu == "CPU 0%")
        let none = MenuLabel(memory: nil)
        #expect(none.cpu == "CPU —" && none.temperature == "—", "no reading is a dash, never 0")
    }
}
