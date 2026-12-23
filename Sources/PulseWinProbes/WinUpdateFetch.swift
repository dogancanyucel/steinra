import Foundation
import PulseCore
import WinSDK

/// The one place where Steinra for Windows goes online (T204; NoNetworkTests refuses it everywhere else), under the Mac's rules
/// (`UpdateFetch`): GitHub's list of Steinra's releases and, from it, one file and its signature. It says "Steinra" and nothing
/// more: no cookie, no sign-in, no version, no language. What comes back is untrusted until `WinUpdateSignature` holds.
/// winhttp.dll is loaded by name from Windows' own folder: its header is not in Swift's WinSDK. Every call blocks: on a worker.
public enum WinUpdateFetch {
    public enum Failure: Error, Equatable, Sendable {
        /// No connection, no answer in time, or one that broke off.
        case noAnswer
        /// GitHub's own refusal: 403 and 429 for asked too often, 404 for a file that is gone.
        case status(Int)
        /// Sent on to an address that is not GitHub's.
        case elsewhere
        /// More than was offered: read no further.
        case tooLarge
        case notSaved
        case diskFull
    }

    public struct Rules: Sendable {
        /// Which addresses may be asked, one the server sends on to included.
        var allowed: @Sendable (URL) -> Bool = NewVersion.mayAsk
        /// The longest wait for the next piece of an answer, in milliseconds.
        var patience: Int32 = 10_000
        /// Asked between two pieces: false ends it (his switch went off while a file comes).
        public var wanted: @Sendable () -> Bool = { true }
        public init() {}
    }

    /// The answer, at most `most` bytes. - rules: only a test gives other addresses.
    public static func data(_ address: String, most: Int, rules: Rules = Rules()) -> Result<Data, Failure> {
        var kept = Data()
        let failure = fetch(address, most: most, wholeWithin: 30, rules: rules) { kept.append(contentsOf: $0); return true }
        return failure.map(Result.failure) ?? .success(kept)
    }

    /// Saves the answer as `file`, which must not exist yet; a failure leaves no file. 30 minutes: a slow line still brings 200 MB.
    public static func save(_ address: String, as file: String, most: Int, rules: Rules = Rules()) -> Failure? {
        // CREATE_NEW: a file or a link already standing there is not written through. Shared with nobody while it comes.
        guard let handle = withWide(file, { CreateFileW($0, DWORD(GENERIC_WRITE) | DWORD(DELETE), 0, nil, DWORD(CREATE_NEW), DWORD(FILE_ATTRIBUTE_NORMAL), nil) }),
              handle != INVALID_HANDLE_VALUE else { return .notSaved }
        var full = false
        var failure = fetch(address, most: most, wholeWithin: 1800, rules: rules) { piece in
            var written: DWORD = 0
            if piece.withUnsafeBytes({ WriteFile(handle, $0.baseAddress, DWORD($0.count), &written, nil) }), Int(written) == piece.count { return true }
            full = [DWORD(ERROR_DISK_FULL), DWORD(ERROR_HANDLE_DISK_FULL)].contains(GetLastError())
            return false
        }
        if full { failure = .diskFull }
        if failure == nil, !FlushFileBuffers(handle) { failure = .notSaved }
        // Marked while it is still nobody else's, so it is gone as it is closed: deleted by its name afterwards, a virus scanner had it open
        // first and the next download found it there (T223). FILE_DISPOSITION_INFO is one BOOLEAN.
        var gone: UInt8 = 1
        if failure != nil { _ = SetFileInformationByHandle(handle, FileDispositionInfo, &gone, 1) }
        CloseHandle(handle)
        return failure
    }

    /// Sent on at most this often: GitHub does it once for a file.
    static let hops = 5

    private static func fetch(_ address: String, most: Int, wholeWithin: TimeInterval, rules: Rules, take: (ArraySlice<UInt8>) -> Bool) -> Failure? {
        guard var url = URL(string: address), rules.allowed(url) else { return .elsewhere }
        // 4 = WINHTTP_ACCESS_TYPE_AUTOMATIC_PROXY: the proxy the user's Windows is set to.
        guard let http = WinHTTP.library, let session = withWide(ThisApp.name, { http.open($0, 4, nil, nil, 0) }) else { return .noAnswer }
        defer { _ = http.close(session) }
        guard http.timeouts(session, rules.patience, rules.patience, rules.patience, rules.patience).boolValue else { return .noAnswer }
        let end = GetTickCount64() + UInt64(wholeWithin * 1000)
        for _ in 0...hops {
            switch ask(http, session, url, most: most, end: end, rules: rules, take: take) {
            case .ended(let failure): return failure
            case .sentOn(let place):
                // Each place it is sent on to is held to the same rule before it is asked.
                guard let next = URL(string: place, relativeTo: url)?.absoluteURL, rules.allowed(next) else { return .elsewhere }
                url = next
            }
        }
        return .elsewhere
    }

    private enum Step { case ended(Failure?), sentOn(String) }

    private static func ask(_ http: WinHTTP, _ session: WinHTTP.Handle, _ url: URL, most: Int, end: UInt64, rules: Rules, take: (ArraySlice<UInt8>) -> Bool) -> Step {
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: true), let host = parts.host else { return .ended(.elsewhere) }
        let secure = parts.scheme?.lowercased() == "https"
        let path = (parts.percentEncodedPath.isEmpty ? "/" : parts.percentEncodedPath) + (parts.percentEncodedQuery.map { "?" + $0 } ?? "")
        guard let connection = withWide(host, { http.connect(session, $0, WORD(parts.port ?? (secure ? 443 : 80)), 0) }) else { return .ended(.noAnswer) }
        defer { _ = http.close(connection) }
        // WINHTTP_FLAG_SECURE (0x00800000): the certificate checks stay Windows' own, none switched off. WINHTTP_FLAG_ESCAPE_DISABLE
        // (0x40): the address is escaped already.
        guard let request = withWide("GET", { verb in withWide(path) { http.request(connection, verb, $0, nil, nil, nil, 0x40 | (secure ? 0x0080_0000 : 0)) } })
        else { return .ended(.noAnswer) }
        defer { _ = http.close(request) }
        // WINHTTP_OPTION_DISABLE_FEATURE (63): cookies 1, following by itself 2, sign-ins 4.
        var off: DWORD = 1 | 2 | 4
        guard http.option(request, 63, &off, DWORD(MemoryLayout<DWORD>.size)).boolValue,
              http.send(request, nil, 0, nil, 0, 0, 0).boolValue, http.receive(request, nil).boolValue,
              let status = number(http, request, 19) else { return .ended(.noAnswer) }  // WINHTTP_QUERY_STATUS_CODE
        if [301, 302, 303, 307, 308].contains(status) { return text(http, request, 33).map(Step.sentOn) ?? .ended(.noAnswer) }  // WINHTTP_QUERY_LOCATION
        guard status == 200 else { return .ended(.status(Int(status))) }
        let said = number(http, request, 5).map(Int.init)  // WINHTTP_QUERY_CONTENT_LENGTH, when the server gives one
        if let said, said > most { return .ended(.tooLarge) }
        var received = 0, piece = [UInt8](repeating: 0, count: 1 << 16)
        while true {
            var got: DWORD = 0
            guard rules.wanted(), GetTickCount64() < end, http.read(request, &piece, DWORD(piece.count), &got).boolValue else { return .ended(.noAnswer) }
            if got == 0 { return .ended(said.map { $0 == received } ?? true ? nil : .noAnswer) }
            received += Int(got)
            guard received <= most else { return .ended(.tooLarge) }
            guard take(piece[..<Int(got)]) else { return .ended(.notSaved) }
        }
    }

    /// A header as a number (WINHTTP_QUERY_FLAG_NUMBER, 0x20000000); nil when the answer has none.
    private static func number(_ http: WinHTTP, _ request: WinHTTP.Handle, _ header: DWORD) -> DWORD? {
        var value: DWORD = 0, size = DWORD(MemoryLayout<DWORD>.size)
        return http.header(request, header | 0x2000_0000, nil, &value, &size, nil).boolValue ? value : nil
    }

    private static func text(_ http: WinHTTP, _ request: WinHTTP.Handle, _ header: DWORD) -> String? {
        var value = [WCHAR](repeating: 0, count: 8192), size = DWORD(value.count * 2)
        guard http.header(request, header, nil, &value, &size, nil).boolValue else { return nil }
        return String(decoding: value.prefix(Int(size) / 2), as: UTF16.self)
    }
}

/// winhttp.dll's functions, by name.
private struct WinHTTP: @unchecked Sendable {
    typealias Handle = UnsafeMutableRawPointer
    typealias Text = UnsafePointer<WCHAR>
    typealias Open = @convention(c) (Text?, DWORD, Text?, Text?, DWORD) -> Handle?
    typealias Timeouts = @convention(c) (Handle, Int32, Int32, Int32, Int32) -> WindowsBool
    typealias Option = @convention(c) (Handle, DWORD, UnsafeMutableRawPointer?, DWORD) -> WindowsBool
    typealias Connect = @convention(c) (Handle, Text?, WORD, DWORD) -> Handle?
    typealias Request = @convention(c) (Handle, Text?, Text?, Text?, Text?, UnsafeRawPointer?, DWORD) -> Handle?
    typealias Send = @convention(c) (Handle, Text?, DWORD, UnsafeRawPointer?, DWORD, DWORD, UInt) -> WindowsBool
    typealias Receive = @convention(c) (Handle, UnsafeMutableRawPointer?) -> WindowsBool
    typealias Header = @convention(c) (Handle, DWORD, Text?, UnsafeMutableRawPointer?, UnsafeMutablePointer<DWORD>, UnsafeMutablePointer<DWORD>?) -> WindowsBool
    typealias Read = @convention(c) (Handle, UnsafeMutableRawPointer?, DWORD, UnsafeMutablePointer<DWORD>) -> WindowsBool
    typealias Close = @convention(c) (Handle) -> WindowsBool

    let open: Open, timeouts: Timeouts, option: Option, connect: Connect, request: Request, send: Send, receive: Receive, header: Header, read: Read, close: Close

    static let library: WinHTTP? = {
        guard let dll = SystemLibrary("winhttp.dll"),  // not words: a DLL name
              let open = dll.function("WinHttpOpen", Open.self), let timeouts = dll.function("WinHttpSetTimeouts", Timeouts.self),
              let option = dll.function("WinHttpSetOption", Option.self), let connect = dll.function("WinHttpConnect", Connect.self),
              let request = dll.function("WinHttpOpenRequest", Request.self), let send = dll.function("WinHttpSendRequest", Send.self),
              let receive = dll.function("WinHttpReceiveResponse", Receive.self), let header = dll.function("WinHttpQueryHeaders", Header.self),
              let read = dll.function("WinHttpReadData", Read.self), let close = dll.function("WinHttpCloseHandle", Close.self) else { return nil }
        return WinHTTP(open: open, timeouts: timeouts, option: option, connect: connect, request: request, send: send, receive: receive, header: header, read: read, close: close)
    }()
}

/// A library of Windows' own, never one of the same name beside the program or in the current folder.
struct SystemLibrary {
    private let module: HMODULE

    init?(_ name: String) {
        guard let module = withWide(name, { LoadLibraryExW($0, nil, 0x800) }) else { return nil }  // LOAD_LIBRARY_SEARCH_SYSTEM32
        self.module = module
    }

    func function<T>(_ name: String, _ type: T.Type) -> T? { GetProcAddress(module, name).map { unsafeBitCast($0, to: type) } }
}
