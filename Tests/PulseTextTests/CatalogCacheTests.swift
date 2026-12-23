import Synchronization
import Testing
@testable import PulseText

/// T202 (G8-5): a catalog read empty - held by a scanner right after an install, or not there yet - was kept for the
/// session, so every screen showed raw keys (English's file) or English (another language's) until Steinra restarted.
@Suite struct CatalogCacheTests {
    @Test func aCatalogReadEmptyIsReadAgain() {
        let cache = Mutex<[Language: [String: String]]>([:])
        var reads = 0
        var file: [String: String] = [:]
        func lookup() -> [String: String] {
            Strings.table(for: .en, in: cache) { _ in reads += 1; return file }
        }
        #expect(lookup().isEmpty)
        file = ["quit": "Quit"]
        #expect(lookup() == ["quit": "Quit"], "the empty read was kept")
        #expect(lookup() == ["quit": "Quit"] && reads == 2, "a catalog that read is kept: \(reads) reads")
    }
}
