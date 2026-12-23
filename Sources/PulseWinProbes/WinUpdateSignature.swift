import Foundation
import PulseCore
import WinSDK

/// Whether a downloaded Setup is the maker's (T204), as the Mac's `UpdateSignature`: its size, its SHA-256 and his signature over
/// both, for that version and Windows. Windows' own cryptography (bcrypt.dll): its header is not in Swift's WinSDK.
public enum WinUpdateSignature {
    /// The file opened for reading with nobody allowed to write, rename or delete it until the handle is closed, so what was
    /// checked is what is started. nil when it is not the maker's.
    /// - signature: the `.sig` file as it came: base64 of the 64 bytes of an ECDSA P-256 signature.
    /// - key: his public key, 64 bytes. Anything unreadable is refused.
    public static func opened(_ offer: NewVersion.Offer, file: String, signature: Data, key: Data = NewVersion.makersKey) -> HANDLE? {
        guard signature.count <= NewVersion.maxSignature, key.count == 64,
              let raw = Data(base64Encoded: signature, options: .ignoreUnknownCharacters), raw.count == 64,
              let handle = withWide(file, { CreateFileW($0, DWORD(GENERIC_READ), DWORD(FILE_SHARE_READ), nil, DWORD(OPEN_EXISTING), DWORD(FILE_ATTRIBUTE_NORMAL), nil) }),
              handle != INVALID_HANDLE_VALUE else { return nil }
        if let crypto = BCrypt.library, let digest = sha256(handle, bytes: offer.bytes, crypto),
           let signed = crypto.sha256({ $0(offer.statement(sha256: digest.map { String(format: "%02x", $0) }.joined())) }),
           crypto.verifies(signed, signature: [UInt8](raw), key: [UInt8](key)) { return handle }
        CloseHandle(handle)
        return nil
    }

    public static func holds(_ offer: NewVersion.Offer, file: String, signature: Data, key: Data = NewVersion.makersKey) -> Bool {
        guard let handle = opened(offer, file: file, signature: signature, key: key) else { return false }
        CloseHandle(handle)
        return true
    }

    /// nil when the file cannot be read or is not `bytes` long.
    private static func sha256(_ handle: HANDLE, bytes: Int, _ crypto: BCrypt) -> [UInt8]? {
        var read = 0, whole = false, piece = [UInt8](repeating: 0, count: 1 << 20)
        let digest = crypto.sha256 { add in
            while read <= bytes {
                var got: DWORD = 0
                guard ReadFile(handle, &piece, DWORD(piece.count), &got, nil) else { return }
                if got == 0 { whole = true; return }
                read += Int(got)
                add(Data(piece[..<Int(got)]))
            }
        }
        return whole && read == bytes ? digest : nil
    }
}

/// bcrypt.dll's functions, by name.
private struct BCrypt: @unchecked Sendable {
    typealias Handle = UnsafeMutableRawPointer
    typealias Bytes = UnsafeMutablePointer<UInt8>
    typealias OpenAlgorithm = @convention(c) (UnsafeMutablePointer<Handle?>, UnsafePointer<WCHAR>, UnsafePointer<WCHAR>?, ULONG) -> Int32
    typealias CloseAlgorithm = @convention(c) (Handle, ULONG) -> Int32
    typealias CreateHash = @convention(c) (Handle, UnsafeMutablePointer<Handle?>, Bytes?, ULONG, Bytes?, ULONG, ULONG) -> Int32
    typealias HashBytes = @convention(c) (Handle, Bytes?, ULONG, ULONG) -> Int32
    typealias Destroy = @convention(c) (Handle) -> Int32
    typealias ImportKey = @convention(c) (Handle, Handle?, UnsafePointer<WCHAR>, UnsafeMutablePointer<Handle?>, Bytes?, ULONG, ULONG) -> Int32
    typealias Verify = @convention(c) (Handle, UnsafeRawPointer?, Bytes?, ULONG, Bytes?, ULONG, ULONG) -> Int32

    let open: OpenAlgorithm, close: CloseAlgorithm, create: CreateHash, add: HashBytes, finish: HashBytes, destroyHash: Destroy,
        importKey: ImportKey, verify: Verify, destroyKey: Destroy

    static let library: BCrypt? = {
        guard let dll = SystemLibrary("bcrypt.dll"),  // not words: a DLL name
              let open = dll.function("BCryptOpenAlgorithmProvider", OpenAlgorithm.self), let close = dll.function("BCryptCloseAlgorithmProvider", CloseAlgorithm.self),
              let create = dll.function("BCryptCreateHash", CreateHash.self), let add = dll.function("BCryptHashData", HashBytes.self),
              let finish = dll.function("BCryptFinishHash", HashBytes.self), let destroyHash = dll.function("BCryptDestroyHash", Destroy.self),
              let importKey = dll.function("BCryptImportKeyPair", ImportKey.self), let verify = dll.function("BCryptVerifySignature", Verify.self),
              let destroyKey = dll.function("BCryptDestroyKey", Destroy.self) else { return nil }
        return BCrypt(open: open, close: close, create: create, add: add, finish: finish, destroyHash: destroyHash, importKey: importKey, verify: verify, destroyKey: destroyKey)
    }()

    private func algorithm(_ name: String) -> Handle? {
        var handle: Handle?
        return withWide(name) { open(&handle, $0, nil, 0) } == 0 ? handle : nil
    }

    /// The digest of everything `feed` hands over; nil when Windows refused a step.
    func sha256(_ feed: ((Data) -> Void) -> Void) -> [UInt8]? {
        guard let algorithm = algorithm("SHA256") else { return nil }  // not words: an algorithm's name
        defer { _ = close(algorithm, 0) }
        var hash: Handle?
        guard create(algorithm, &hash, nil, 0, nil, 0, 0) == 0, let hash else { return nil }
        defer { _ = destroyHash(hash) }
        var good = true
        feed { data in
            var bytes = [UInt8](data)
            if add(hash, &bytes, ULONG(bytes.count), 0) != 0 { good = false }
        }
        var digest = [UInt8](repeating: 0, count: 32)
        return good && finish(hash, &digest, 32, 0) == 0 ? digest : nil
    }

    func verifies(_ digest: [UInt8], signature: [UInt8], key: [UInt8]) -> Bool {
        guard let algorithm = algorithm("ECDSA_P256") else { return false }  // not words: an algorithm's name
        defer { _ = close(algorithm, 0) }
        // BCRYPT_ECCKEY_BLOB: "ECS1" (a public P-256 key), 32 bytes a number, then x and y.
        var blob: [UInt8] = [0x45, 0x43, 0x53, 0x31, 32, 0, 0, 0] + key, digest = digest, signature = signature, imported: Handle?
        guard withWide("ECCPUBLICBLOB", { importKey(algorithm, nil, $0, &imported, &blob, ULONG(blob.count), 0) }) == 0, let imported else { return false }
        defer { _ = destroyKey(imported) }
        return verify(imported, nil, &digest, ULONG(digest.count), &signature, ULONG(signature.count), 0) == 0
    }
}
