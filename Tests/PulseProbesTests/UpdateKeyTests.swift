import AppKit
import CryptoKit
import Foundation
import Security
import Testing
import TestSupport
@testable import PulseCore
@testable import PulseProbes
@testable import PulseUpdateKey

/// T204: the maker's key, always in a keychain file of the test's own: his login keychain is never opened, and macOS may ask nothing.
@Suite struct UpdateKeyTests {
    let folder = TestFolder("update-key")
    let keychain: SecKeychain
    var key: UpdateKey { UpdateKey(keychain: keychain, readableUnasked: true) }

    init() throws {
        try FileManager.default.createDirectory(at: folder.url, withIntermediateDirectories: true)
        keychain = try #require((TestKeychain() as any KeychainMaking).make(folder.url.appendingPathComponent("test.keychain-db").path))
    }

    /// The whole point of the item's access list: a script or an agent on this Mac cannot sign without him.
    @Test func thePrivateHalfIsNotReadUnasked() throws {
        let shipped = UpdateKey(keychain: keychain)
        let made = try shipped.make()
        #expect(try shipped.publicHalf() == made.publicKey.rawRepresentation, "the public half needs no question")
        #expect(throws: UpdateKey.Trouble.self) { try shipped.privateHalf() }
        #expect(UpdateKey().readableUnasked == false && UpdateKey().keychain == nil, "what the tool itself uses")
    }

    @Test func aFileSignedHereIsTakenByAnInstalledCopy() throws {
        let made = try key.make(), version = try #require(NewVersion.Number("0.1.6")), mine = made.publicKey.rawRepresentation
        for system in NewVersion.System.allCases {
            let file = folder.url.appendingPathComponent(system.file(version))
            try Data("a release for \(system.rawValue)".utf8).write(to: file)
            let beside = try key.sign(file, system: system, version: version, appsKey: mine)
            #expect(beside.lastPathComponent == file.lastPathComponent + ".sig")
            let offer = NewVersion.Offer(version: version, system: system, bytes: try Data(contentsOf: file).count)
            #expect(UpdateSignature.holds(offer, file: file, signature: try Data(contentsOf: beside), key: mine))
        }
    }

    /// A mistake here would reach every installed copy as a refused update.
    @Test func theWrongFileNameOrKeyIsNotSigned() throws {
        let made = try key.make(), version = try #require(NewVersion.Number("0.1.6")), mine = made.publicKey.rawRepresentation
        let old = folder.url.appendingPathComponent("Steinra-0.1.5.dmg"), file = folder.url.appendingPathComponent("Steinra-0.1.6.dmg")
        try Data("x".utf8).write(to: old)
        #expect(throws: UpdateKey.Trouble.self) { try key.sign(old, system: .mac, version: version, appsKey: mine) }
        #expect(throws: UpdateKey.Trouble.self, "no such file") { try key.sign(file, system: .mac, version: version, appsKey: mine) }
        try Data("x".utf8).write(to: file)
        #expect(throws: UpdateKey.Trouble.self, "the app names another key") {
            try key.sign(file, system: .mac, version: version, appsKey: P256.Signing.PrivateKey().publicKey.rawRepresentation)
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.hasSuffix(".sig") } == [])
        _ = try key.sign(file, system: .mac, version: version, appsKey: mine)
    }

    @Test func aSecondKeyIsNeverMade() throws {
        let made = try key.make()
        #expect(throws: UpdateKey.Trouble.self) { try key.make() }
        #expect(try key.privateHalf().rawRepresentation == made.rawRepresentation)
    }

    /// The copy in his password manager is the only way back to the key: it counts once it was read back from there.
    @Test func theSavedCopyIsReadBackBeforeItCounts() throws {
        let made = P256.Signing.PrivateKey(), board = NSPasteboard(name: .init("steinra-test-\(UUID().uuidString)"))
        defer { board.releaseGlobally() }
        let clipboard = SecretClipboard(board: board)
        var saved: String?, asked: [String] = []
        UpdateKey.saveCopy(of: made, on: clipboard) { line in
            asked.append(line)
            switch asked.count {
            case 1:
                saved = clipboard.text
                #expect(board.types?.contains(.init("org.nspasteboard.ConcealedType")) == true)
            case 2: #expect(clipboard.text == nil, "the first copy is gone, so the check cannot pass on it")
            case 3: clipboard.put("something else")
            default: clipboard.put((saved ?? "") + "\n")
            }
            #expect(!line.contains(UpdateKey.text(made)), "never printed")
        }
        #expect(asked.count == 4 && clipboard.text == nil)
        #expect(try UpdateKey.key(try #require(saved)).rawRepresentation == made.rawRepresentation, "`restore` gives the same key back")
        #expect(throws: UpdateKey.Trouble.self) { try UpdateKey.key("not a key") }
    }

    /// T247: Swift ended the tool in its own handler, and the private half stayed on the clipboard. The real program, stopped in each of the four ways,
    /// over a pasteboard of the test's own.
    @Test(arguments: [SIGINT, SIGTERM, SIGHUP, SIGQUIT]) func aStoppedToolTakesTheSecretOffTheClipboard(_ number: Int32) throws {
        let name = "steinra-test-\(UUID().uuidString)", board = NSPasteboard(name: .init(name)), tool = Process(), input = Pipe()
        defer { board.releaseGlobally() }
        tool.executableURL = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent(".build/debug/PulseUpdateKey")
        (tool.arguments, tool.standardInput) = (["hold", name], input)
        try tool.run()
        defer { if tool.isRunning { kill(tool.processIdentifier, SIGKILL) } }
        soon { board.string(forType: .string) != nil || !tool.isRunning }
        try #require(board.string(forType: .string) == "stand-in", "the tool holds it")
        kill(tool.processIdentifier, SIGTSTP)   // Ctrl-Z: it would stand still with the key on the clipboard, and answer none of the others.
        kill(tool.processIdentifier, number)
        try #require(Subprocess.waitForExit(tool, seconds: 60), "it ends at a stop")
        #expect(tool.terminationReason == .exit && tool.terminationStatus == 128 + number, "by itself, not by a trap: \(tool.terminationStatus)")
        #expect(board.string(forType: .string) == nil, "nothing is left to paste")
    }

    /// What was copied for `restore` leaves the clipboard also when the key is refused; anything that is no key is the owner's and stays.
    @Test func aRefusedCopyLeavesTheClipboardToo() throws {
        let board = NSPasteboard(name: .init("steinra-test-\(UUID().uuidString)")), saved = P256.Signing.PrivateKey()
        defer { board.releaseGlobally() }
        let clipboard = SecretClipboard(board: board), mine = saved.publicKey.rawRepresentation
        clipboard.put("a shopping list")
        #expect(throws: UpdateKey.Trouble.self) { try key.restore(from: clipboard, appsKey: mine) }
        #expect(clipboard.text == "a shopping list")
        clipboard.put(UpdateKey.text(P256.Signing.PrivateKey()))
        #expect(throws: UpdateKey.Trouble.self, "not the app's key") { try key.restore(from: clipboard, appsKey: mine) }
        #expect(try clipboard.text == nil && key.publicHalf() == nil)
        clipboard.put(UpdateKey.text(saved))
        try key.restore(from: clipboard, appsKey: mine)
        #expect(try clipboard.text == nil && key.publicHalf() == mine)
        clipboard.put(UpdateKey.text(saved))
        #expect(throws: UpdateKey.Trouble.self, "the keychain holds it already") { try key.restore(from: clipboard, appsKey: mine) }
        #expect(clipboard.text == nil)
    }

    /// `release.sh` never puts out a version nobody can be updated to: the key is looked for before the build, the file signed after it.
    @Test func aReleaseIsSignedOrNotMade() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let script = try String(contentsOf: root.appendingPathComponent("scripts/release.sh"), encoding: .utf8)
        func place(_ text: String) throws -> String.Index { try #require(script.range(of: text), "\(text)").lowerBound }
        let look = try place("PulseUpdateKey show"), build = try place("scripts/bundle.sh --sign"), sign = try place("PulseUpdateKey sign \"$DMG\" mac \"$VERSION\"")
        let lastChange = try #require(script.range(of: "stapler staple -q \"$DMG\"")).lowerBound
        #expect(look < build && lastChange < sign, "stapling changes the file: a signature made before it holds for nothing")
        for line in script.split(separator: "\n") where line.contains("PulseUpdateKey s") { #expect(line.contains("|| fail 7") || line.hasSuffix("\\"), "\(line)") }
    }
}

/// A keychain file's calls are marked deprecated; nothing newer makes one (see `KeyAccess`).
private protocol KeychainMaking { func make(_ path: String) -> SecKeychain? }
private struct TestKeychain: KeychainMaking {
    @available(macOS, deprecated: 10.10) func make(_ path: String) -> SecKeychain? {
        // This process only: a question would stand on the owner's screen with the suite waiting behind it.
        SecKeychainSetUserInteractionAllowed(false)
        var keychain: SecKeychain?
        let password = "throwaway"
        return SecKeychainCreate(path, UInt32(password.utf8.count), password, false, nil, &keychain) == errSecSuccess ? keychain : nil
    }
}
