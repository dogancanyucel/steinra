import Foundation
import Testing
@testable import PulseCore
@testable import PulseText

/// T329: why a thing stayed out of a Recycle Bin that has no room for it, said in the question before the clean-up as well.
@Suite struct BinRoomWordsTests {
    init() { English.use() }

    @Test func itSaysTheRoomAndWhatWindowsWouldDo() {
        #expect(Refusal.recycleBinFull(room: 2_500_000_000).text == "Room left in the Recycle Bin: \(Format.diskBytes(2_500_000_000)). What does not fit stays where it is: to take it, Windows would delete the oldest items in the bin for good.")
    }
}
