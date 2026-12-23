import Foundation

/// T204 (owner, 2026-12-22): Steinra installs its own updates, for everyone who uses it. The rules both systems share: which
/// release may be installed, what its signature covers, when to look. GitHub's answer is text anyone who took the account over
/// could write, so only the version and the size are taken from it, and a file counts only with the signature of a key that is
/// never on GitHub (DECISIONS).
public enum NewVersion {
    /// Releases are per system: GitHub's "latest" was Windows' 0.1.3 while 0.1.5 was the Mac's alone.
    public enum System: String, Sendable, CaseIterable {
        case mac, windows

        /// The file a release carries for this system, as `release.sh` and `make-installer.ps1` name it.
        public func file(_ version: Number) -> String {
            switch self {
            case .mac: "\(ThisApp.name)-\(version).dmg"
            case .windows: "\(ThisApp.name)-\(version)-Setup.exe"
            }
        }
    }

    /// "0.1.10" compared as numbers (above 0.1.9). nil for anything but two to four numbers, which also makes it safe in a file
    /// name and an address.
    public struct Number: Sendable, Comparable, CustomStringConvertible {
        public let description: String
        private let parts: [Int]

        public init?(_ text: String) {
            let pieces = text.split(separator: ".", omittingEmptySubsequences: false)
            let parts = pieces.compactMap { p in p.count <= 6 && !p.isEmpty && p.utf8.allSatisfy { (48...57).contains($0) } ? Int(p) : nil }
            guard (2...4).contains(pieces.count), parts.count == pieces.count else { return nil }
            description = text
            self.parts = Array(parts.reversed().drop { $0 == 0 }.reversed())   // 0.2 and 0.2.0 are one version
        }

        public static func == (a: Number, b: Number) -> Bool { a.parts == b.parts }
        public static func < (a: Number, b: Number) -> Bool { a.parts.lexicographicallyPrecedes(b.parts) }
    }

    /// A release this system may install once its file's signature holds.
    public struct Offer: Sendable, Equatable {
        public var version: Number
        public var system: System
        public var bytes: Int

        public init(version: Number, system: System, bytes: Int) { (self.version, self.system, self.bytes) = (version, system, bytes) }

        /// Built from the version alone, never an address out of GitHub's answer.
        public var file: String { ThisApp.releases + "/download/v\(version)/" + system.file(version) }
        public var signature: String { file + NewVersion.signatureSuffix }

        /// What the maker's key signs: the file by its size and SHA-256, for one system and one version, so an old file cannot be
        /// offered as a new version nor one system's as the other's.
        public func statement(sha256: String) -> Data {
            Data("\(ThisApp.name) update\n\(system.rawValue)\n\(version)\n\(bytes)\n\(sha256.lowercased())\n".utf8)
        }
    }

    public enum Look: Sendable, Equatable {
        case newer(Offer)
        case nothingNewer
        /// The answer is not a list of releases: never said as "up to date".
        case unknown
    }

    public static let signatureSuffix = ".sig"
    /// The public half of the maker's key (made 2026-12-22): x and y, 32 bytes each. The private half stays in his keychain and his password
    /// manager (scripts/update-key). Never changed: every installed copy takes only what this key signed.
    public static let makersKey = Data(base64Encoded: "7AyRfgLsnCt73kITp3u2/WOhyqDrR/U22q/d1AmdDuZXW4Y7QQmZWmnaCZP6RuqAXd6z9jTGPiQfoq8kV8mdNQ==") ?? Data()
    /// No answer, signature or file larger than these is read: ten releases were 37 KB and the largest file 20.8 MB on 2026-12-22.
    public static let maxList = 1 << 20, maxSignature = 1 << 10, maxFile = 200 << 20

    /// - releases: GitHub's list as it came. - installed: this copy's version.
    public static func look(releases: Data, system: System, installed: String) -> Look {
        guard let have = Number(installed), releases.count <= maxList,
              let list = try? JSONSerialization.jsonObject(with: releases) as? [[String: Any]] else { return .unknown }
        var known = false
        let offers = list.compactMap { release -> Offer? in
            guard let tag = release["tag_name"] as? String, tag.hasPrefix("v"), let version = Number(String(tag.dropFirst())),
                  let assets = release["assets"] as? [[String: Any]] else { return nil }
            known = true
            guard release["draft"] as? Bool == false, release["prerelease"] as? Bool == false else { return nil }
            func size(_ name: String) -> Int? {
                assets.first { $0["name"] as? String == name && $0["state"] as? String == "uploaded" }.flatMap { $0["size"] as? Int }
            }
            let file = system.file(version)
            guard let bytes = size(file), (1...maxFile).contains(bytes), size(file + signatureSuffix) != nil else { return nil }
            return Offer(version: version, system: system, bytes: bytes)
        }
        guard known else { return .unknown }
        guard let newest = offers.max(by: { $0.version < $1.version }), newest.version > have else { return .nothingNewer }
        return .newer(newest)
    }

    /// Whether this address may be asked, one GitHub sends on to included: GitHub's own over HTTPS. The files come from
    /// release-assets.githubusercontent.com (2026-12-22), once from objects.githubusercontent.com.
    public static func mayAsk(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https", url.user == nil, url.password == nil, url.port ?? 443 == 443, let host = url.host?.lowercased() else { return false }
        return host == "github.com" || host == "api.github.com" || host.hasSuffix(".githubusercontent.com")
    }
}
