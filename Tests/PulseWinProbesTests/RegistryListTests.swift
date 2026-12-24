import Foundation
import Testing
import WinSDK
@testable import PulseCore
@testable import PulseWinProbes

/// T283: a registry key deleted while Steinra lists it: an uninstaller at work under Uninstall apps, a Store app being updated under Open at login. Windows answers
/// ERROR_KEY_DELETED for every number then (measured 2026-12-24, 100,000 of 100,000); the lists ended at "no more items" alone, spun a core for hours and trapped at the overflow.
@Suite struct RegistryListTests {
    /// Its own key with two values and two subkeys, open.
    static func opened(_ key: String) throws -> HKEY {
        for sub in ["a", "b"] {
            var made: HKEY?
            try #require(withWide(key + "\\" + sub) { RegCreateKeyExW(HKEY_CURRENT_USER, $0, 0, nil, 0, REGSAM(0x2001F), nil, &made, nil) } == ERROR_SUCCESS)
            RegCloseKey(made)
            try #require(withWide(key) { k in withWide(sub) { name in withWide("x") { RegSetKeyValueW(HKEY_CURRENT_USER, k, name, DWORD(REG_SZ), $0, 4) } } } == ERROR_SUCCESS)
        }
        return try #require(Registry.open(HKEY_CURRENT_USER, key).0)
    }

    /// What `work` answers within ten seconds; nil while it is still at it.
    static func soon<T: Sendable>(_ work: @escaping @Sendable () -> T) -> T? {
        let done = DispatchSemaphore(value: 0)
        nonisolated(unsafe) var answer: T?
        Thread { answer = work(); done.signal() }.start()
        return done.wait(timeout: .now() + 10) == .success ? answer : nil
    }

    @Test func aKeyDeletedUnderItsReaderEndsTheList() throws {
        let key = "Software\\SteinraTest-" + UUID().uuidString, handle = try Self.opened(key), bits = UInt(bitPattern: handle)
        defer { RegCloseKey(handle); _ = withWide(key) { RegDeleteTreeW(HKEY_CURRENT_USER, $0) } }
        #expect(try Registry.read(handle).get().map(\.name).sorted() == ["a", "b"] && Registry.subkeys(handle)?.sorted() == ["a", "b"], "setup: it is read while it is there")
        try #require(withWide(key) { RegDeleteTreeW(HKEY_CURRENT_USER, $0) } == ERROR_SUCCESS)
        let values = try #require(Self.soon { (try? Registry.read(HKEY(bitPattern: bits)!).get())?.count ?? -1 }, "it still asks for one value after the other")
        #expect(values == 0, "a key that is gone holds nothing")
        let subkeys = try #require(Self.soon { Registry.subkeys(HKEY(bitPattern: bits)!)?.count ?? -1 }, "it still asks for one subkey after the other")
        #expect(subkeys == 0)
    }

    /// One too large for the buffer is passed over, and any other answer is Windows' last word.
    @Test func theListEndsAtAnyOtherAnswer() {
        var asked: [DWORD] = []
        func each(_ answers: [LSTATUS]) -> LSTATUS { asked = []; return Registry.each { asked.append($0); return Int($0) < answers.count ? answers[Int($0)] : ERROR_NO_MORE_ITEMS } }
        #expect(each([ERROR_SUCCESS, ERROR_MORE_DATA, ERROR_SUCCESS, ERROR_NO_MORE_ITEMS]) == ERROR_NO_MORE_ITEMS && asked == [0, 1, 2, 3])
        #expect(each([ERROR_SUCCESS, ERROR_KEY_DELETED]) == ERROR_KEY_DELETED && asked == [0, 1])
        #expect(each([ERROR_ACCESS_DENIED]) == ERROR_ACCESS_DENIED && asked == [0])
        #expect(Registry.listed([1, 2], endedBy: ERROR_NO_MORE_ITEMS) == [1, 2] && Registry.listed([1, 2], endedBy: ERROR_KEY_DELETED) == [], "half of an entry is none")
        #expect(Registry.listed([1, 2], endedBy: ERROR_ACCESS_DENIED) == nil, "unread is not empty")
    }

    /// Every list of a key goes through it, or gives up at the first answer that is no item.
    @Test func noListWaitsForNoMoreItemsAlone() throws {
        for file in try FileManager.default.contentsOfDirectory(at: MainWindowTimerTests.sources.deletingLastPathComponent().appendingPathComponent("PulseWinProbes"), includingPropertiesForKeys: nil)
        where file.pathExtension == "swift" {
            let source = try String(contentsOf: file, encoding: .utf8), lists = source.components(separatedBy: "= RegEnum").count - 1
            guard lists > 0 else { continue }
            #expect(source.components(separatedBy: ".each { ").count + source.components(separatedBy: "= each { ").count - 2 == lists
                    || source.contains("if code == ERROR_NO_MORE_ITEMS { break }\n            guard code == ERROR_SUCCESS else { return false }"), "\(file.lastPathComponent)")
        }
    }
}
