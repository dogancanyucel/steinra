import CryptoKit
import Foundation
import PulseCore

/// Whether a downloaded update is the maker's (T204): its size, its SHA-256 and his signature over both, for that version and system.
public enum UpdateSignature {
    /// - signature: the `.sig` file as it came: base64 of the 64 bytes of an ECDSA P-256 signature.
    /// - key: his public key, 64 bytes. Anything unreadable is refused.
    public static func holds(_ offer: NewVersion.Offer, file: URL, signature: Data, key: Data) -> Bool {
        guard signature.count <= NewVersion.maxSignature, let raw = Data(base64Encoded: signature, options: .ignoreUnknownCharacters),
              let signed = try? P256.Signing.ECDSASignature(rawRepresentation: raw),
              let key = try? P256.Signing.PublicKey(rawRepresentation: key),
              let digest = sha256(of: file, bytes: offer.bytes) else { return false }
        return key.isValidSignature(signed, for: offer.statement(sha256: digest))
    }

    /// nil when the file cannot be read or is not `bytes` long.
    public static func sha256(of file: URL, bytes: Int) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return nil }
        defer { try? handle.close() }
        var hash = SHA256(), read = 0
        while autoreleasepool(invoking: {
            guard read <= bytes, let piece = try? handle.read(upToCount: 1 << 20), !piece.isEmpty else { return false }
            hash.update(data: piece)
            read += piece.count
            return true
        }) {}
        return read == bytes ? hash.finalize().map { String(format: "%02x", $0) }.joined() : nil
    }
}
