import Testing
@testable import PulseCore

/// T75: Deep scan lives in Clean up disk's header beside Scan / Scan again, from the first look at the page — the owner
/// found no Deep scan on the unscanned page (2026-11-22), where it once appeared only after a scan.
@Suite struct DiskHeaderTests {
    @Test func deepScanIsAlwaysBesideScan() {
        #expect(DiskHeader.buttons(scanned: false) == [.addFolder, .deepScan, .scan])
        #expect(DiskHeader.buttons(scanned: true) == [.addFolder, .deepScan, .scanAgain])
    }
}
