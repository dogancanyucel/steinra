import Foundation
import PulseCore
import WinSDK

/// The page's and the elevated copy's halves of their files in the owner's `%LOCALAPPDATA%\Steinra` (T202, rules in
/// `ElevatedFiles`): the page writes the request and makes an empty report, the copy reads the request only while its
/// digest still matches and writes only into the very report file the page made.
public enum ElevatedHandoff {
    /// A request larger than this is not read: the page writes a few kilobytes.
    static let requestLimit = 4 << 20

    /// Writes the request and returns its SHA-256, for the command line.
    public static func writeRequest(_ text: String, to path: String) throws -> String {
        let bytes = Array(text.utf8)
        try AtomicFile.replace(URL(fileURLWithPath: path), with: Data(bytes))
        return Sha256.hex(bytes)
    }

    /// Removes an earlier report and makes a new empty one; its id, nil when it could not be made.
    public static func newReport(_ path: String) -> String? {
        _ = withWide(path) { DeleteFileW($0) }
        let handle = withWide(path) {
            CreateFileW($0, DWORD(GENERIC_READ) | DWORD(GENERIC_WRITE), DWORD(FILE_SHARE_READ), nil, DWORD(CREATE_NEW),
                        DWORD(FILE_ATTRIBUTE_NORMAL), nil)
        }
        guard let handle, handle != INVALID_HANDLE_VALUE else { return nil }
        defer { CloseHandle(handle) }
        return fileID(handle)
    }

    /// The request's text, when it still gives `sha`; nil for a file rewritten since, missing or too large.
    public static func readRequest(_ path: String, sha: String) -> String? {
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)), data.count <= requestLimit else { return nil }
        return ElevatedFiles.verified(Array(data), sha: sha)
    }

    /// Writes `text` into the report file whose id is `id`, replacing what it held; false - nothing written - when the
    /// path now names another file (a junction or link put there, a file made again) or cannot be opened. The last part
    /// is opened as itself, never followed, and the file is never made here: only the page makes it.
    public static func writeReport(_ text: String, to path: String, id: String) -> Bool {
        let handle = withWide(path) {
            CreateFileW($0, DWORD(GENERIC_READ) | DWORD(GENERIC_WRITE), 0, nil, DWORD(OPEN_EXISTING),
                        DWORD(FILE_ATTRIBUTE_NORMAL) | DWORD(FILE_FLAG_OPEN_REPARSE_POINT), nil)
        }
        guard let handle, handle != INVALID_HANDLE_VALUE else { return false }
        defer { CloseHandle(handle) }
        guard fileID(handle) == id else { return false }
        var start = LARGE_INTEGER()
        guard SetFilePointerEx(handle, start, &start, DWORD(FILE_BEGIN)), SetEndOfFile(handle) else { return false }
        let bytes = Array(text.utf8)
        var written: DWORD = 0
        let ok = bytes.withUnsafeBufferPointer { WriteFile(handle, $0.baseAddress, DWORD($0.count), &written, nil) }
        return ok && Int(written) == bytes.count
    }

    /// The report's text, read only from the file the page made; nil for another file or none.
    public static func readReport(_ path: String, id: String) -> String? {
        let handle = withWide(path) {
            CreateFileW($0, DWORD(GENERIC_READ), DWORD(FILE_SHARE_READ | FILE_SHARE_WRITE), nil, DWORD(OPEN_EXISTING),
                        DWORD(FILE_ATTRIBUTE_NORMAL) | DWORD(FILE_FLAG_OPEN_REPARSE_POINT), nil)
        }
        guard let handle, handle != INVALID_HANDLE_VALUE else { return nil }
        defer { CloseHandle(handle) }
        guard fileID(handle) == id else { return nil }
        var size = LARGE_INTEGER()
        guard GetFileSizeEx(handle, &size), size.QuadPart >= 0, size.QuadPart <= Int64(requestLimit) else { return nil }
        var bytes = [UInt8](repeating: 0, count: Int(size.QuadPart))
        var read: DWORD = 0
        let ok = bytes.withUnsafeMutableBufferPointer { ReadFile(handle, $0.baseAddress, DWORD($0.count), &read, nil) }
        guard ok, Int(read) == bytes.count else { return nil }
        return String(validating: bytes, as: UTF8.self)
    }

    /// `<volume serial>-<file index>`, lowercase hex (`ElevatedFiles.isFileID`).
    static func fileID(_ handle: HANDLE) -> String? {
        var info = BY_HANDLE_FILE_INFORMATION()
        guard GetFileInformationByHandle(handle, &info) else { return nil }
        func hex(_ v: UInt64, _ digits: Int) -> String {
            let s = String(v, radix: 16)
            return String(repeating: "0", count: max(0, digits - s.count)) + s
        }
        let index = UInt64(info.nFileIndexHigh) << 32 | UInt64(info.nFileIndexLow)
        return hex(UInt64(info.dwVolumeSerialNumber), 8) + "-" + hex(index, 16)
    }
}
