import Testing
@testable import PulseCore
@testable import PulseText

/// T26: the owner picks which values the menu bar label shows.
@Suite struct LabelItemsTests {
    init() { English.use() }

    @Test func neverStoredOrUnreadableMeansTodaysLabelNotAnEmptyOne() {
        #expect(LabelItems(stored: nil) == .standard)
        #expect(LabelItems(stored: "") == .standard, "nothing readable is not a choice to show nothing")
        #expect(LabelItems(stored: "fan,,") == .standard)
        #expect(LabelItems.standard.ordered == [.ram, .cpu, .temperature])
    }

    @Test func storedChoiceRoundTripsInLabelOrderAndSkipsUnknownNames() {
        let read = LabelItems(stored: "disk,gpu,fan")
        #expect(read.ordered == [.gpu, .disk], "label order, not the stored order; a later version's name is skipped")
        #expect(read.stored == "gpu,disk")
        #expect(LabelItems(stored: read.stored) == read)
    }

    @Test func theLastValueShownCannotBeTurnedOff() {
        let one = LabelItems(stored: "cpu")
        #expect(!one.canTurnOff(.cpu))
        #expect(one.toggling(.cpu) == one, "an empty label is an item nobody can click")
        let two = one.toggling(.gpu)
        #expect(two.ordered == [.cpu, .gpu] && two.canTurnOff(.cpu))
        #expect(two.toggling(.cpu).ordered == [.gpu])
    }

    @Test func valuesNotShownAreBlankSoTheyNeverRedrawTheLabel() {
        let cpuOnly = LabelItems(stored: "cpu")
        let a = MenuLabel(memory: nil, cpuPercent: 40, gpuPercent: 10, diskFree: 200_000_000_000, items: cpuOnly)
        #expect(a == MenuLabel(memory: nil, cpuPercent: 40, gpuPercent: 90, diskFree: 100_000_000_000, items: cpuOnly))
        #expect(a.gpu.isEmpty && a.disk.isEmpty && a.used.isEmpty && a.temperature.isEmpty)
        let withGPU = cpuOnly.toggling(.gpu)
        #expect(MenuLabel(memory: nil, gpuPercent: 10, items: withGPU) != MenuLabel(memory: nil, gpuPercent: 90, items: withGPU))
    }

    @Test func memoryHiddenMeansAMemoryChangeDoesNotRedraw() {
        let gb: UInt64 = 1 << 30
        func mem(_ used: UInt64, _ p: PressureLevel) -> MemorySnapshot {
            MemorySnapshot(pages: VMPages(internalPages: used * gb / 16384, purgeable: 0, external: 0, wired: 0, compressor: 0, free: 0),
                           pageSize: 16384, total: 32 * gb, swapUsed: 0, swapTotal: 0, pressure: p, freePercent: 50)
        }
        let cpu = LabelItems(stored: "cpu")
        #expect(MenuLabel(memory: mem(8, .normal), items: cpu) == MenuLabel(memory: mem(20, .critical), items: cpu))
        #expect(MenuLabel(memory: mem(8, .normal)) != MenuLabel(memory: mem(20, .critical)), "shown, it does redraw")
    }

    @Test func gpuAndDiskTextAndTheirMissingReadings() {
        let all = LabelItems(stored: "ram,cpu,gpu,temperature,disk")
        let l = MenuLabel(memory: nil, gpuPercent: 12.4, diskFree: 214_300_000_000, items: all)
        #expect(l.gpu == "GPU 12%" && l.disk == "Disk 214 GB")
        let none = MenuLabel(memory: nil, items: all)
        #expect(none.gpu == "GPU —" && none.disk == "Disk —", "no reading is a dash, never 0")
        #expect(MenuLabel(memory: nil, gpuPercent: 130, items: all).gpu == "GPU 100%")
    }

    @Test func partsFollowTheChoiceInLabelOrder() {
        let l = MenuLabel(memory: nil, cpuPercent: 5, hottestSoC: 50, items: LabelItems(stored: "temperature,ram"))
        #expect(l.parts == [.ram(used: "—", free: "—"), .text("50°C")])
    }

    /// The label's width is what can push it behind the notch: the wider of the two rows is kept as narrow as it gets.
    @Test func splitKeepsTheWiderRowNarrowest() {
        // Today's label: RAM (86) alone on top, "CPU 43%  97°C" below.
        #expect(MenuLabel.split([86, 34, 25], gap: 9) == 1)
        // Four short values: two and two.
        #expect(MenuLabel.split([34, 34, 25, 50], gap: 9) == 2)
        // All five: RAM alone on top would leave a 170 pt bottom row; RAM + CPU on top is narrower.
        #expect(MenuLabel.split([86, 34, 34, 25, 50], gap: 9) == 2)
        // One value: one row; with a job running, the job goes below it.
        #expect(MenuLabel.split([40], gap: 9) == 1)
        #expect(MenuLabel.split([40], gap: 9, bottomExtra: 30) == 1)
        // The job's time left counts toward the bottom row.
        #expect(MenuLabel.split([30, 30, 30], gap: 9, bottomExtra: 40) == 2)
        #expect(MenuLabel.split([], gap: 9) == 0)
    }
}
