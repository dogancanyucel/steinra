import Foundation
import Testing

/// The preview is placed when it opens; its height then follows the warning row and the laptop rows. A warning that came
/// while it was open pushed Optimize out of the panel, since nothing placed it again (T113 part 12, 2026-12-06). This
/// reads the PulseWin sources: the strip's 2 s refresh fits the open preview before repainting it, and the fit compares
/// the window's height with the panel's own.
@Suite struct PreviewRefitTests {
    static let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().appendingPathComponent("Sources/PulseWin")

    static func body(_ file: String, of function: String) throws -> String {
        let text = try String(contentsOf: sources.appendingPathComponent(file), encoding: .utf8)
        let start = try #require(text.range(of: "func \(function)("))
        let end = try #require(text.range(of: "\n}", range: start.upperBound..<text.endIndex)).lowerBound
        return String(text[start.upperBound..<end])
    }

    @Test func theOpenPreviewIsFittedOnEachRefresh() throws {
        let refresh = try Self.body("Strip.swift", of: "refresh")
        let fit = try #require(refresh.range(of: "keepPreviewFitted()"), "refresh() does not fit the open preview")
        let paint = try #require(refresh.range(of: "InvalidateRect(preview"))
        #expect(fit.lowerBound < paint.lowerBound, "the preview is repainted before it is fitted")
        let keep = try Self.body("Preview.swift", of: "keepPreviewFitted")
        #expect(keep.contains("previewHeight(scale: k)") && keep.contains("placePreview("), "the fit does not follow the panel's height")
    }
}
