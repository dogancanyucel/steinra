import Testing
@testable import PulseWinProbes

/// T202 (G3-1): a process's parameters address comes from its own PEB, which it can write. A field's address past the
/// end of memory is no address: before, `address + 0x38` trapped and Steinra ended at every read of that process.
@Suite struct PebFieldTests {
    @Test func aFieldPastUserMemoryIsNoAddress() {
        let wide = WorkProbe.Parameters(address: 0xFFFF_FFFF_FFFF_FFF0, pointer: 8)
        #expect(wide.field(wide.currentDirectory) == nil)
        #expect(wide.field(wide.standardInput) == nil)
        #expect(WorkProbe.Parameters(address: 0x7FFF_FFFF_FFF0, pointer: 8).field(0x38) == nil, "kernel addresses")
        let narrow = WorkProbe.Parameters(address: 0xFFFF_FFF0, pointer: 4)
        #expect(narrow.field(narrow.currentDirectory) == nil, "a 32-bit program's 4 GB")
    }

    @Test func anOrdinaryAddressIsKept() {
        let wide = WorkProbe.Parameters(address: 0x0000_01F3_2A40_0000, pointer: 8)
        #expect(wide.field(wide.currentDirectory) == 0x0000_01F3_2A40_0038)
        let narrow = WorkProbe.Parameters(address: 0x0060_1000, pointer: 4)
        #expect(narrow.field(narrow.standardInput) == 0x0060_1018)
    }
}
