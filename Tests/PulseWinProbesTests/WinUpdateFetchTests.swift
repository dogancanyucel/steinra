import Foundation
import TestSupport
import Testing
import WinSDK
@testable import PulseCore
@testable import PulseWinProbes

/// T204 on Windows: what Steinra asks the network for, how it takes a bad answer (on a server of the test's own), and that only the
/// maker's own file is taken. The Mac's UpdateFetchTests and UpdateSignatureTests hold the same.
@Suite struct WinUpdateFetchTests {
    let folder = TestFolder("win-update")
    let body = Data((0..<200_000).map { UInt8(truncatingIfNeeded: $0 &* 7) })
    var file: String { native("Steinra-0.1.6-Setup.exe") }

    init() throws { try FileManager.default.createDirectory(at: folder.url, withIntermediateDirectories: true) }

    func native(_ name: String) -> String {
        folder.url.appendingPathComponent(name).withUnsafeFileSystemRepresentation { String(cString: $0!) }.replacingOccurrences(of: "/", with: "\\")
    }
    func isThere(_ path: String) -> Bool { FileManager.default.fileExists(atPath: path) }

    /// GitHub's rule with the test's own server in GitHub's place.
    func rules(_ server: WinTestServer, patience: Int32 = 10_000) -> WinUpdateFetch.Rules {
        var rules = WinUpdateFetch.Rules()
        let port = Int(server.port)
        rules.allowed = { $0.host == "127.0.0.1" && $0.port == port }
        rules.patience = patience
        return rules
    }

    @Test func theAnswerComesWholeAndNothingAboutTheUserIsSent() throws {
        let body = body, server = try WinTestServer { $0 == "/list?per_page=10" ? WinTestServer.ok(body) : WinTestServer.refusal(404) }
        let address = server.address + "/list?per_page=10"
        for _ in 0..<2 { #expect(WinUpdateFetch.data(address, most: body.count, rules: rules(server)) == .success(body)) }
        #expect(WinUpdateFetch.save(address, as: file, most: body.count, rules: rules(server)) == nil)
        #expect(try Data(contentsOf: URL(fileURLWithPath: file)) == body)
        // Red once, on 2026-12-24, with nothing said of what had come (T263).
        #expect(server.requests.count == 3, "\(server.requests)")
        for head in server.requests {
            let lines = head.split(separator: "\r\n").map { $0.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) } }
            let said = Dictionary(lines.dropFirst().filter { $0.count == 2 }.map { ($0[0].lowercased(), $0[1]) }, uniquingKeysWith: { $0 + $1 })
            #expect(lines.first?.first == "GET /list?per_page=10 HTTP/1.1")
            #expect(said["user-agent"] == "Steinra" && said["cookie"] == nil, "\(head)")
            #expect(Set(said.keys).isSubset(of: ["host", "user-agent", "connection"]), "\(head)")
        }
    }

    @Test func moreThanWasOfferedIsNotTaken() throws {
        let body = body, server = try WinTestServer { $0 == "/said" ? WinTestServer.ok(body) : WinTestServer.endless(body) }
        for path in ["/said", "/unsaid"] {
            #expect(WinUpdateFetch.data(server.address + path, most: body.count - 1, rules: rules(server)) == .failure(.tooLarge), "\(path)")
            #expect(WinUpdateFetch.save(server.address + path, as: file, most: body.count - 1, rules: rules(server)) == .tooLarge, "\(path)")
            #expect(!isThere(file), "nothing is left of it")
        }
        #expect(WinUpdateFetch.data(server.address + "/unsaid", most: body.count, rules: rules(server)) == .success(body))
    }

    @Test func anotherAddressIsNeverAsked() throws {
        let body = body, other = try WinTestServer { _ in WinTestServer.ok(body) }, away = other.address
        let server = try WinTestServer { path in
            switch path {
            case "/away": WinTestServer.sentOn(to: away + "/x")
            case "/here": WinTestServer.sentOn(to: "/file?a=%2F")
            case "/round": WinTestServer.sentOn(to: "/round")
            default: WinTestServer.ok(body)
            }
        }
        #expect(WinUpdateFetch.data(server.address + "/here", most: body.count, rules: rules(server)) == .success(body), "sent on within the same server")
        #expect(server.requests.last?.hasPrefix("GET /file?a=%2F HTTP") == true, "an escaped address is asked as it was given")
        #expect(WinUpdateFetch.data(server.address + "/away", most: body.count, rules: rules(server)) == .failure(.elsewhere))
        #expect(WinUpdateFetch.data(server.address + "/round", most: body.count, rules: rules(server)) == .failure(.elsewhere), "sent round for ever")
        #expect(WinUpdateFetch.data(away, most: body.count) == .failure(.elsewhere), "the app's own rule: GitHub only")
        #expect(other.requests == [])
    }

    @Test func aRefusalOrABrokenAnswerLeavesNoFile() throws {
        let body = body, server = try WinTestServer { path in
            switch path {
            case "/often": WinTestServer.refusal(403)
            case "/gone": WinTestServer.refusal(404)
            case "/cut": WinTestServer.ok(Data(body.prefix(1000)), length: body.count)
            default: nil
            }
        }
        let wanted: [(String, WinUpdateFetch.Failure)] = [("/often", .status(403)), ("/gone", .status(404)), ("/cut", .noAnswer), ("/silent", .noAnswer)]
        for (path, failure) in wanted {
            #expect(WinUpdateFetch.save(server.address + path, as: file, most: body.count, rules: rules(server, patience: 1000)) == failure, "\(path)")
            #expect(!isThere(file), "\(path)")
        }
    }

    /// A virus scanner opens a file the moment it is let go. Deleted by its name after that, a broken download stayed until the scanner had
    /// closed it, and the next one could not be saved over it (T223, seen once in a loaded suite).
    @Test func aBrokenDownloadIsGoneWhoeverWaitsForIt() throws {
        let body = body, server = try WinTestServer { _ in WinTestServer.ok(Data(body.prefix(1000)), length: body.count) }
        let wide = Array((file + "\0").utf16), scanner = Scanner()
        Thread { scanner.watch(wide) }.start()
        defer { scanner.end() }
        for _ in 0..<5 {
            #expect(WinUpdateFetch.save(server.address + "/cut", as: file, most: body.count, rules: rules(server)) == .noAnswer)
            #expect(GetFileAttributesW(wide) == INVALID_FILE_ATTRIBUTES)
        }
        #expect(scanner.opened == 0, "it could be opened between the writing and the deleting")
    }

    /// Opens the file as soon as it can and keeps it for a moment.
    final class Scanner: @unchecked Sendable {
        private let lock = NSLock()
        private var ended = false, times = 0
        var opened: Int { lock.withLock { times } }
        func end() { lock.withLock { ended = true } }
        func watch(_ wide: [WCHAR]) {
            while !lock.withLock({ ended }) {
                let sharing = DWORD(FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE)
                guard let handle = CreateFileW(wide, DWORD(GENERIC_READ), sharing, nil, DWORD(OPEN_EXISTING), 0, nil), handle != INVALID_HANDLE_VALUE else { continue }
                lock.withLock { times += 1 }
                Sleep(300)
                CloseHandle(handle)
            }
        }
    }

    @Test func aFileAlreadyThereIsNotWrittenOver() throws {
        let body = body, server = try WinTestServer { _ in WinTestServer.ok(body) }
        try Data("mine".utf8).write(to: URL(fileURLWithPath: file))
        #expect(WinUpdateFetch.save(server.address + "/file", as: file, most: body.count, rules: rules(server)) == .notSaved)
        #expect(try Data(contentsOf: URL(fileURLWithPath: file)) == Data("mine".utf8) && server.requests == [])
    }

    /// The owner's switch goes off while a file comes.
    @Test func aDownloadNoLongerWantedEndsAndLeavesNothing() throws {
        let body = body, server = try WinTestServer { _ in WinTestServer.ok(body) }
        var rules = rules(server)
        rules.wanted = { false }
        #expect(WinUpdateFetch.save(server.address + "/file", as: file, most: body.count, rules: rules) == .noAnswer)
        #expect(!isThere(file))
    }

    struct Vector: Decodable { struct Row: Decodable { var system, version, statement, signature: String }; var content, sha256, publicKey: String; var bytes: Int; var rows: [Row] }
    static func vector() throws -> Vector {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return try JSONDecoder().decode(Vector.self, from: Data(contentsOf: root.appendingPathComponent("shared-vectors/update-signature.json")))
    }

    /// The same answers as the Mac's check on the file both suites read, and each thing the signature covers refused when it differs.
    @Test func onlyTheMakersOwnFileIsTaken() throws {
        let v = try Self.vector(), key = try #require(Data(base64Encoded: v.publicKey))
        try Data(v.content.utf8).write(to: URL(fileURLWithPath: file))
        func holds(_ version: String, _ system: NewVersion.System, bytes: Int? = nil, _ signature: Data, _ key: Data) throws -> Bool {
            WinUpdateSignature.holds(NewVersion.Offer(version: try #require(NewVersion.Number(version)), system: system, bytes: bytes ?? v.bytes), file: file, signature: signature, key: key)
        }
        #expect(v.rows.count == NewVersion.System.allCases.count)
        for r in v.rows {
            let system = try #require(NewVersion.System(rawValue: r.system))
            #expect(try holds(r.version, system, Data(r.signature.utf8), key), "\(r.system)")
        }
        let r = try #require(v.rows.first { $0.system == "windows" }), good = Data(r.signature.utf8)
        #expect(try !holds("0.1.11", .windows, good, key), "an old file offered as a new version")
        #expect(try !holds(r.version, .mac, good, key), "the other system's")
        #expect(try !holds(r.version, .windows, bytes: v.bytes + 1, good, key) && !holds(r.version, .windows, bytes: v.bytes - 1, good, key), "another length")
        for bad in [Data(), Data("not base64".utf8), Data(good.prefix(40)), Data(repeating: 0x41, count: NewVersion.maxSignature + 1)] { #expect(try !holds(r.version, .windows, bad, key)) }
        var other = key
        other[63] ^= 1
        #expect(try !holds(r.version, .windows, good, other) && !holds(r.version, .windows, good, Data()), "another key, and none")
        try Data(v.content.replacingOccurrences(of: "not a", with: "now a").utf8).write(to: URL(fileURLWithPath: file))
        #expect(try !holds(r.version, .windows, good, key), "the file changed, its length kept")
        #expect(DeleteFileW(Array((file + "\0").utf16)))
        #expect(try !holds(r.version, .windows, good, key), "gone")
    }

    /// What was checked is what is started: nobody writes, renames or deletes the file while its handle is held.
    @Test func aCheckedFileCannotBeChangedBeforeItIsStarted() throws {
        let v = try Self.vector(), r = try #require(v.rows.first { $0.system == "windows" })
        try Data(v.content.utf8).write(to: URL(fileURLWithPath: file))
        let offer = NewVersion.Offer(version: try #require(NewVersion.Number(r.version)), system: .windows, bytes: v.bytes)
        let key = try #require(Data(base64Encoded: v.publicKey))
        let handle = try #require(WinUpdateSignature.opened(offer, file: file, signature: Data(r.signature.utf8), key: key))
        let wide = Array((file + "\0").utf16)
        #expect(CreateFileW(wide, DWORD(GENERIC_WRITE), DWORD(FILE_SHARE_READ | FILE_SHARE_WRITE), nil, DWORD(OPEN_EXISTING), 0, nil) == INVALID_HANDLE_VALUE)
        #expect(!DeleteFileW(wide) && !MoveFileW(wide, Array((file + ".old\0").utf16)))
        CloseHandle(handle)
        #expect(DeleteFileW(wide))
    }
}
