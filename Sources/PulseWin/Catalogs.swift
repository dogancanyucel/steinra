import Foundation
import PulseCore
import PulseWinProbes
import WinSDK

enum Catalogs {
    /// The language catalogs: `Strings` beside the exe in an installed copy; in a build, the repository's
    /// `Resources/Strings`, found by walking up from `.build\<config>\Steinra.exe` - only from a build folder: an installed
    /// copy walked up to `C:\Resources\Strings`, which any account on the PC may make (T202, G5-9).
    static func folder() -> URL? {
        var buffer = [WCHAR](repeating: 0, count: 32_768)
        let length = GetModuleFileNameW(nil, &buffer, DWORD(buffer.count))
        guard length > 0 else { return nil }
        var folder = URL(fileURLWithPath: String(decoding: buffer.prefix(Int(length)), as: UTF16.self)).deletingLastPathComponent()
        let beside = folder.appendingPathComponent("Strings")
        if FileManager.default.fileExists(atPath: beside.appendingPathComponent("en.json").path) { return beside }
        guard folder.pathComponents.contains(".build") else { return nil }  // not words: SwiftPM's folder
        for _ in 0..<6 {
            folder.deleteLastPathComponent()
            let repository = folder.appendingPathComponent("Resources/Strings")
            if FileManager.default.fileExists(atPath: repository.appendingPathComponent("en.json").path) { return repository }
        }
        return nil
    }

    /// Without its catalogs every sentence would read as its key; a missing folder is a broken copy, so it says so and
    /// stops. The one sentence that cannot come from a catalog, so it is English.
    static func missing() -> Never {
        let text = "The Strings folder is missing beside \(ThisApp.name).exe; reinstall \(ThisApp.name)."  // not words: no catalog to read
        _ = withWide(text) { words in withWide(ThisApp.name) { MessageBoxW(nil, words, $0, UINT(MB_ICONERROR)) } }
        exit(1)
    }
}
