import Foundation
import WinSDK

/// Where a line may break in Khmer and Lao (T265). Both are written without spaces between words, and GDI, which draws every text here, breaks a line at spaces alone: a phrase
/// was one word to it, up to 426 pt, and ran out of the preview's 256. Thai and Burmese it breaks by itself. Windows' own ICU (`icu.dll`, since Windows 10 1903) has both
/// languages' dictionaries; between two of their letters where it lets a line break stands U+200B, which GDI heeds and which has no width.
public enum LineBreaks {
    /// The languages whose sentences need it, by their codes.
    public static let scripts: Set<String> = ["km", "lo"]
    static let mark: UInt16 = 0x200B

    /// The sentence with its marks; as it was when Windows has no ICU, or for one that has marks of its own.
    public static func marked(_ text: String, language: String) -> String {
        guard scripts.contains(language), let icu = ICU.library else { return text }
        let units = Array(text.utf16)
        guard !units.contains(mark) else { return text }
        let places = icu.lineBreaks(units, language: language).filter { $0 > 0 && $0 < units.count && isLetter(units[$0 - 1]) && isLetter(units[$0]) }
        guard !places.isEmpty else { return text }
        var out: [UInt16] = [], from = 0
        for place in places { out += units[from..<place] + [mark]; from = place }
        return String(decoding: out + units[from...], as: UTF16.self)
    }

    /// Khmer (U+1780 to U+17FF) and Lao (U+0E80 to U+0EFF): never beside a name, a number or a `{word}` to be filled in.
    static func isLetter(_ unit: UInt16) -> Bool { (0x1780...0x17FF).contains(unit) || (0x0E80...0x0EFF).contains(unit) }
}

/// icu.dll's break iterator, by name.
private struct ICU: @unchecked Sendable {
    typealias Iterator = OpaquePointer
    typealias Open = @convention(c) (Int32, UnsafePointer<CChar>?, UnsafePointer<UInt16>?, Int32, UnsafeMutablePointer<Int32>) -> Iterator?
    typealias Next = @convention(c) (Iterator) -> Int32
    typealias Close = @convention(c) (Iterator) -> Void
    let open: Open, next: Next, close: Close

    static let library: ICU? = {
        guard let module = withWide("icu.dll", { LoadLibraryExW($0, nil, DWORD(LOAD_LIBRARY_SEARCH_SYSTEM32)) }),  // not words: a DLL name
              let open = GetProcAddress(module, "ubrk_open"), let next = GetProcAddress(module, "ubrk_next"), let close = GetProcAddress(module, "ubrk_close") else { return nil }
        return ICU(open: unsafeBitCast(open, to: Open.self), next: unsafeBitCast(next, to: Next.self), close: unsafeBitCast(close, to: Close.self))
    }()

    /// UBRK_LINE (2): every place a line may break, the end included.
    func lineBreaks(_ units: [UInt16], language: String) -> [Int] {
        var status: Int32 = 0
        return units.withUnsafeBufferPointer { text in
            guard let iterator = open(2, language, text.baseAddress, Int32(text.count), &status) else { return [] }
            defer { close(iterator) }
            var places: [Int] = []
            // Above zero is an error, below a note (a language's rules taken from its parent's).
            while status <= 0 { let place = next(iterator); if place < 0 { break }; places.append(Int(place)) }
            return places
        }
    }
}
