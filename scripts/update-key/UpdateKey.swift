import AppKit
import CryptoKit
import Foundation
import PulseCore
import PulseProbes
import Security

/// The maker's key for Steinra's updates (T204, DECISIONS 2026-12-22): every installed copy takes only a file this key signed, so
/// whoever takes the GitHub account over can offer nothing. It lives in his login keychain and trusts no program: macOS asks him for
/// his password at each use, so no script or agent on this Mac signs without him. The private half is never printed, logged or
/// written to a file; it leaves once, over the clipboard, for his password manager.
struct UpdateKey {
    static let service = "steinra-update-key", label = "Steinra update key"

    /// nil: the login keychain. A test gives one of its own.
    var keychain: SecKeychain?
    /// Whether the program that stores the key may read it unasked: only a test, which has nobody to answer macOS's question.
    var readableUnasked = false

    enum Trouble: Error, CustomStringConvertible {
        case alreadyMade, notMade, notAKey, notTheAppsKey, refused(OSStatus), notTheRelease(String), unreadable(String)

        var description: String {
            switch self {
            case .alreadyMade: "the keychain already holds the update key: every installed copy takes only what that one signs"
            case .notMade: "no update key in the keychain: the owner makes it once with `make`, or puts his saved copy back with `restore`"
            case .notAKey: "that is not the update key"
            case .notTheAppsKey: "the keychain's key is not the one NewVersion.makersKey names: no installed copy would take what it signs"
            case .refused(let status): "macOS did not hand the key over: \(SecCopyErrorMessageString(status, nil) as String? ?? "\(status)")"
            case .notTheRelease(let name): "a release carries this file as \(name)"
            case .unreadable(let path): "cannot read \(path), or it is larger than an update may be"
            }
        }
    }

    /// Read without a question: the public half stands in the item's open part.
    func publicHalf() throws -> Data? {
        var found: CFTypeRef?
        let status = SecItemCopyMatching(query([kSecReturnAttributes: true]) as CFDictionary, &found)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let half = (found as? [CFString: Any])?[kSecAttrGeneric] as? Data else { throw Trouble.refused(status) }
        return half
    }

    /// Made once for all versions: a second key would leave every installed copy without updates.
    func make() throws -> P256.Signing.PrivateKey {
        let key = P256.Signing.PrivateKey()
        try store(key)
        return key
    }

    func store(_ key: P256.Signing.PrivateKey) throws {
        guard try publicHalf() == nil else { throw Trouble.alreadyMade }
        guard let access = (KeyAccess() as any AccessMaking).access(Self.label, readableUnasked: readableUnasked) else { throw Trouble.refused(errSecInternalComponent) }
        var item: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: Self.service, kSecAttrLabel: Self.label,
                                     kSecAttrAccess: access, kSecAttrGeneric: key.publicKey.rawRepresentation, kSecValueData: Data(Self.text(key).utf8)]
        if let keychain { item[kSecUseKeychain] = keychain }
        let status = SecItemAdd(item as CFDictionary, nil)
        guard status == errSecSuccess else { throw Trouble.refused(status) }
    }

    /// macOS asks the owner here.
    func privateHalf() throws -> P256.Signing.PrivateKey {
        guard let open = try publicHalf() else { throw Trouble.notMade }
        var found: CFTypeRef?
        let status = SecItemCopyMatching(query([kSecReturnData: true]) as CFDictionary, &found)
        guard status == errSecSuccess, let data = found as? Data else { throw Trouble.refused(status) }
        let key = try Self.key(String(decoding: data, as: UTF8.self))
        guard key.publicKey.rawRepresentation == open else { throw Trouble.notAKey }
        return key
    }

    /// The one line his password manager keeps.
    static func text(_ key: P256.Signing.PrivateKey) -> String { key.rawRepresentation.base64EncodedString() }

    static func key(_ text: String) throws -> P256.Signing.PrivateKey {
        guard let raw = Data(base64Encoded: text.trimmingCharacters(in: .whitespacesAndNewlines)),
              let key = try? P256.Signing.PrivateKey(rawRepresentation: raw) else { throw Trouble.notAKey }
        return key
    }

    /// Writes `<file>.sig` beside the file and gives its path. Only a release's own file by its own name, and only with the key the
    /// app names; the result is read back the way an installed copy reads it.
    func sign(_ file: URL, system: NewVersion.System, version: NewVersion.Number, appsKey: Data = NewVersion.makersKey) throws -> URL {
        let name = system.file(version)
        guard file.lastPathComponent == name else { throw Trouble.notTheRelease(name) }
        guard let bytes = (try? file.resourceValues(forKeys: [.fileSizeKey]))?.fileSize, (1...NewVersion.maxFile).contains(bytes),
              let digest = UpdateSignature.sha256(of: file, bytes: bytes) else { throw Trouble.unreadable(file.path) }
        guard try publicHalf() ?? appsKey == appsKey else { throw Trouble.notTheAppsKey }
        let offer = NewVersion.Offer(version: version, system: system, bytes: bytes)
        let signature = Data((try privateHalf().signature(for: offer.statement(sha256: digest)).rawRepresentation.base64EncodedString() + "\n").utf8)
        guard UpdateSignature.holds(offer, file: file, signature: signature, key: appsKey) else { throw Trouble.notTheAppsKey }
        let beside = file.deletingLastPathComponent().appendingPathComponent(name + NewVersion.signatureSuffix)
        try signature.write(to: beside, options: .atomic)
        return beside
    }

    /// Hands the private half to his password manager and reads the saved copy back: a copy nobody has read is no copy, and
    /// without one a new Mac could never send an update again. - ask: shows a line and returns when he pressed Return.
    static func saveCopy(of key: P256.Signing.PrivateKey, on clipboard: SecretClipboard = .init(), ask: (String) -> Void) {
        let secret = text(key)
        clipboard.put(secret)
        ask("The key's private half is on the clipboard of this Mac. Paste it into your password manager as \"\(label)\", save it, then press Return here.")
        clipboard.clear()   // Or the check below would read this copy, not the saved one.
        var again = ""
        while true {
            ask(again + "Now copy it back from your password manager and press Return: the saved copy is checked.")
            if clipboard.text?.trimmingCharacters(in: .whitespacesAndNewlines) == secret { break }
            again = "That was not the key. "
        }
        clipboard.clear()
    }

    /// A new Mac takes the saved copy from the clipboard, which is emptied whatever comes of it: a refusal left the key there (T247).
    func restore(from clipboard: SecretClipboard = .init(), appsKey: Data = NewVersion.makersKey) throws {
        let saved = try Self.key(clipboard.text ?? "")
        clipboard.clear()
        guard saved.publicKey.rawRepresentation == appsKey else { throw Trouble.notTheAppsKey }
        try store(saved)
    }

    private func query(_ what: [CFString: Any]) -> [CFString: Any] {
        var query: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: Self.service]
        if let keychain { query[kSecMatchSearchList] = [keychain] }
        return query.merging(what) { $1 }
    }
}

/// The clipboard for a secret: this Mac only (not the owner's other devices), marked for clipboard histories to leave alone.
struct SecretClipboard {
    var board = NSPasteboard.general
    var text: String? { board.string(forType: .string) }

    func put(_ secret: String) {
        board.prepareForNewContents(with: .currentHostOnly)
        board.setString(secret, forType: .string)
        for mark in ["org.nspasteboard.ConcealedType", "org.nspasteboard.TransientType"] { board.setData(Data(), forType: .init(mark)) }
    }
    func clear() { board.clearContents() }
}

/// While it lives, Ctrl-C, Ctrl-\, `kill` or a closed window takes the private half off the clipboard before the tool ends, and Ctrl-Z does not stop it there. It works beside the main thread, which
/// waits in `readLine`, so it does not stand in main.swift: a closure there belongs to the main actor, and Swift ended the tool in it before the
/// clipboard was emptied (T247, his closed tab of 2026-12-23).
final class ClipboardGuard {
    private let sources: [any DispatchSourceSignal]

    init(_ clipboard: SecretClipboard) {
        let board = clipboard.board.name.rawValue
        signal(SIGTSTP, SIG_IGN)
        sources = [SIGINT, SIGTERM, SIGHUP, SIGQUIT].map { number in
            signal(number, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: number, queue: .global())
            source.setEventHandler { @Sendable in
                SecretClipboard(board: NSPasteboard(name: .init(board))).clear()
                exit(128 + number)
            }
            source.resume()
            return source
        }
    }
}

/// Who may read the item unasked. macOS keeps this only for keychain files, whose calls are marked deprecated; the newer keychain
/// needs an app with a provisioning profile. Behind a protocol, so the build stays free of a warning nobody can act on.
private protocol AccessMaking { func access(_ label: String, readableUnasked: Bool) -> SecAccess? }
private struct KeyAccess: AccessMaking {
    @available(macOS, deprecated: 10.10) func access(_ label: String, readableUnasked: Bool) -> SecAccess? {
        var access: SecAccess?
        // An empty list trusts nobody; none at all would trust the program that stores the key.
        return SecAccessCreate(label as CFString, readableUnasked ? nil : [] as CFArray, &access) == errSecSuccess ? access : nil
    }
}
