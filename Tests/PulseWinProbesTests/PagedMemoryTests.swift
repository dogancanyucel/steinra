import Foundation
import Testing
import WinSDK
@testable import PulseWinProbes

/// T301: what of a process lies compressed or in the page file, by its page tables. No test can make Windows move a page there; that a page never used, one in memory and one on Windows' own
/// lists are none is seen on this process, and the word's meaning on made-up ones.
@Suite(.serialized) struct PagedMemoryTests {
    @Test func aWordSaysWhereAPageLies() {
        #expect(PagedMemory.isPaged(2 << 22) && PagedMemory.isPaged(2 << 22 | 0xFFE))
        for word: UInt in [0, 1, 1 << 22, 3 << 22, 2 << 22 | 1, 1 | 7 << 1] { #expect(!PagedMemory.isPaged(word), "\(word)") }
    }

    @Test func memoryNeverUsedAndMemoryStillThereAreNotInThePageFile() throws {
        let me = GetCurrentProcessId(), size: SIZE_T = 256 << 20
        let before = try #require(PagedMemory.bytes(of: me)), most = try #require(PagedMemory.atMost(me))
        let block = try #require(VirtualAlloc(nil, size, DWORD(MEM_COMMIT | MEM_RESERVE), DWORD(PAGE_READWRITE)))
        defer { VirtualFree(block, 0, DWORD(MEM_RELEASE)) }
        #expect(try #require(PagedMemory.atMost(me)) > most + 200 << 20, "promised")
        // 32 MB of it are used, and taken from this process again: they lie on Windows' list, not in the file yet.
        memset(block, 1, 32 << 20)
        #expect(VirtualUnlock(block, 32 << 20) == false)
        let after = try #require(PagedMemory.bytes(of: me))
        #expect(after < before + 64 << 20, "of 256 MB promised and never used none is in the page file: \(before >> 20) MB before, \(after >> 20) after")
    }

    @Test func whoCannotBeAskedIsLeftOut() {
        #expect(PagedMemory.bytes(of: 4) == nil && PagedMemory.atMost(0xFFFF_FFF0) == nil)
        let found = PagedMemory.read([4, 0xFFFF_FFF0, GetCurrentProcessId()])
        #expect(Set(found.keys).isSubset(of: [GetCurrentProcessId()]))
    }

    /// Up to a second of a core: on a worker, as the page opens, after a Quit and every two minutes; never at each read of the page.
    @Test func thePageAsksOnAWorkerAndSeldom() throws {
        let page = try MeasuringCopyTests.source("FreeUpMemoryPage.swift"), window = try MeasuringCopyTests.source("MainWindow.swift")
        let read = try MeasuringCopyTests.window(page, from: "func readPaged(", to: "\n}\n")
        #expect(MeasuringCopyTests.before("guard !pagedIsAsked, !rows.isEmpty, !(pagedAskedAt?.isWithin(pagedPace, of: now) ?? false) else { return }", "Thread {", in: read))
        #expect(MeasuringCopyTests.before("Thread {", "PagedMemory.read(pids)", in: read) && page.components(separatedBy: "PagedMemory.read(").count == 2)
        #expect(window.contains("if page == .freeUp { lookAtCompression(); pagedAskedAt = nil }") && window.contains("if currentPage == .freeUp { readPaged() }"))
        #expect(try MeasuringCopyTests.window(page, from: "func settleQuit(", to: "\n}\n").contains("pagedAskedAt = nil"))
        #expect(read.contains("WinFreeUp.Held(bytes: $1, started: starts[$0])"), "F5336: each with the start it was read with")
    }
}
