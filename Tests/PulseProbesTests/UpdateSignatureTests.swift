import CryptoKit
import Foundation
import Testing
import TestSupport
@testable import PulseCore
@testable import PulseProbes

/// T204: only the maker's own file is taken for an update, whatever else GitHub's account holder puts there.
@Suite struct UpdateSignatureTests {
    let folder = TestFolder("update")
    let maker = P256.Signing.PrivateKey()
    var file: URL { folder.url.appendingPathComponent("Steinra-0.1.6.dmg") }
    let content = Data((0..<3_000_000).map { UInt8(truncatingIfNeeded: $0 &* 31) })

    init() throws {
        try FileManager.default.createDirectory(at: folder.url, withIntermediateDirectories: true)
        try content.write(to: file)
    }

    func offer(_ version: String = "0.1.6", _ system: NewVersion.System = .mac, bytes: Int? = nil) throws -> NewVersion.Offer {
        NewVersion.Offer(version: try #require(NewVersion.Number(version)), system: system, bytes: bytes ?? content.count)
    }
    func sign(_ offer: NewVersion.Offer, by key: P256.Signing.PrivateKey) throws -> Data {
        let sha = SHA256.hash(data: content).map { String(format: "%02x", $0) }.joined()
        return Data((try key.signature(for: offer.statement(sha256: sha)).rawRepresentation.base64EncodedString() + "\n").utf8)
    }
    func holds(_ offer: NewVersion.Offer, _ signature: Data) -> Bool {
        UpdateSignature.holds(offer, file: file, signature: signature, key: maker.publicKey.rawRepresentation)
    }

    @Test func theMakersOwnFileIsTaken() throws {
        #expect(holds(try offer(), try sign(offer(), by: maker)))
    }

    /// Mistyped or emptied, it would leave every copy that carries it without updates for good.
    @Test func theAppHoldsTheMakersKey() throws {
        #expect(NewVersion.makersKey.base64EncodedString() == "7AyRfgLsnCt73kITp3u2/WOhyqDrR/U22q/d1AmdDuZXW4Y7QQmZWmnaCZP6RuqAXd6z9jTGPiQfoq8kV8mdNQ==")
        #expect(try P256.Signing.PublicKey(rawRepresentation: NewVersion.makersKey).rawRepresentation == NewVersion.makersKey, "a point of the curve")
        #expect(!UpdateSignature.holds(try offer(), file: file, signature: try sign(offer(), by: maker), key: NewVersion.makersKey), "nobody else's signature")
    }

    @Test func anotherKeyVersionSystemOrFileIsRefused() throws {
        let good = try sign(offer(), by: maker)
        #expect(!holds(try offer(), try sign(offer(), by: P256.Signing.PrivateKey())), "another key")
        #expect(!holds(try offer("0.1.7"), good), "an old file offered as a new version")
        #expect(!holds(try offer("0.1.6", .windows), good), "the other system's")
        for bad in [Data(), Data("not base64".utf8), Data(good.prefix(40)), Data(repeating: 0x41, count: NewVersion.maxSignature + 1)] { #expect(!holds(try offer(), bad)) }
        #expect(!UpdateSignature.holds(try offer(), file: file, signature: good, key: Data()), "no key, nothing is taken")
        var changed = content
        changed[2_999_999] ^= 1
        try changed.write(to: file)
        #expect(!holds(try offer(), good), "one bit of the file changed")
    }

    /// The same answers as Windows' check (BCrypt) on one file both suites read: a signature made here must hold there.
    @Test func theSharedVectorHolds() throws {
        struct Vector: Decodable { struct Row: Decodable { var system, version, statement, signature: String }; var content, sha256, publicKey: String; var bytes: Int; var rows: [Row] }
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let v = try JSONDecoder().decode(Vector.self, from: Data(contentsOf: root.appendingPathComponent("shared-vectors/update-signature.json")))
        try Data(v.content.utf8).write(to: file)
        #expect(v.rows.count == NewVersion.System.allCases.count)
        for r in v.rows {
            let o = try offer(r.version, try #require(NewVersion.System(rawValue: r.system)), bytes: v.bytes)
            #expect(o.statement(sha256: v.sha256) == Data(r.statement.utf8))
            #expect(UpdateSignature.holds(o, file: file, signature: Data(r.signature.utf8), key: try #require(Data(base64Encoded: v.publicKey))), "\(r.system)")
        }
    }

    @Test func aFileOfAnotherLengthOrGoneIsRefused() throws {
        let good = try sign(offer(), by: maker)
        try content.dropLast().write(to: file)
        #expect(!holds(try offer(), good), "a download cut short")
        try (content + Data([0])).write(to: file)
        #expect(!holds(try offer(), good))
        try FileManager.default.removeItem(at: file)
        #expect(!holds(try offer(), good))
    }
}
