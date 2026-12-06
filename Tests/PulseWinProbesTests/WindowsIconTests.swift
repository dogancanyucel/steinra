import Foundation
import Testing

/// Parity gate between the Mac's icon and Steinra.exe's (T80): the committed Steinra.res must carry every image of
/// Resources/AppIcon.ico byte for byte, so a new Mac icon that was not compiled with scripts/windows/make-icon.ps1
/// fails here instead of shipping the old icon in the exe.
@Suite struct WindowsIconTests {
    static let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent()

    /// The image bytes of each entry in an .ico file (ICONDIR, then 16-byte ICONDIRENTRYs: width, height, colours,
    /// reserved, planes, bit count, byte size, offset), with its pixel width (0 means 256).
    static func images(_ ico: Data) -> [(width: Int, bytes: Data)] {
        let b = [UInt8](ico)
        func u16(_ i: Int) -> Int { Int(b[i]) | Int(b[i + 1]) << 8 }
        func u32(_ i: Int) -> Int { u16(i) | u16(i + 2) << 16 }
        guard b.count >= 6, u16(2) == 1 else { return [] }
        return (0..<u16(4)).compactMap { n in
            let entry = 6 + 16 * n
            guard entry + 16 <= b.count else { return nil }
            let size = u32(entry + 8), offset = u32(entry + 12)
            guard offset + size <= b.count else { return nil }
            return (b[entry] == 0 ? 256 : Int(b[entry]), Data(b[offset..<offset + size]))
        }
    }

    @Test func theExeResourceCarriesTheMacIcon() throws {
        let ico = try Data(contentsOf: Self.repo.appendingPathComponent("Resources/AppIcon.ico"))
        let res = try Data(contentsOf: Self.repo.appendingPathComponent("Resources/windows/Steinra.res"))
        let images = Self.images(ico)
        #expect(images.map(\.width) == [16, 20, 24, 32, 40, 48, 64, 256])
        for image in images {
            #expect(res.range(of: image.bytes) != nil, "Steinra.res lacks the \(image.width) px image: run make-icon.ps1")
        }
    }
}
