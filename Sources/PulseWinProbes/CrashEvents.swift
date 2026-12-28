import Foundation
import PulseCore
import WinSDK

/// Reads Steinra's crashes from Windows' Application event log (T86, the Mac's `CrashProbe` twin); the app keeps its
/// own list of them (`CrashesPage.swift`, `crashes.json`). Read when Steinra starts and when the Crashes page opens or
/// its Refresh is pressed, never on a timer: Steinra's own crash is seen only by its next start anyway.
public enum CrashEvents {
    /// The person's Steinra and its `steinra` command: this exe, the installed one, and the gate beside them.
    public static func ownPaths() -> WinCrashes.OwnPaths {
        var app: [String] = [], helper: [String] = []
        if let me = moduleFileName() {
            app.append(me)
            let folder = String(me[..<(me.lastIndex(of: "\\") ?? me.endIndex)])
            helper.append(folder + "\\steinra-gate.exe")  // not words: the gate's built file name
        }
        if let local = environmentValue("LOCALAPPDATA") { app.append(local + "\\Programs\\Steinra\\Steinra.exe") }  // not words: the install path
        if let home = environmentValue("USERPROFILE") { helper.append(home + "\\.local\\bin\\steinra.exe") }  // not words: the gate's installed path
        return WinCrashes.OwnPaths(app: app, helper: helper)
    }

    /// Steinra's crashes in the log, or nil when the log cannot be queried (then nothing new is known, which is not
    /// the same as no crash).
    public static func found(own: WinCrashes.OwnPaths = ownPaths(), build: WinCrashes.OwnBuild? = nil) -> [Crashes.Record]? {
        guard let xmls = readLog() else { return nil }
        let events = xmls.compactMap(WinCrashes.parse)
        let folders = WinCrashes.reportFolders(events)
        return events.compactMap { WinCrashes.record($0, own: own, folders: folders, build: build) }
    }

    /// The running exe's link time as Windows logs it (`AppTimeStamp`): the PE header's TimeDateStamp, 8 hex digits.
    public static func ownStamp() -> String? {
        guard let base = GetModuleHandleW(nil) else { return nil }
        let raw = UnsafeRawPointer(base)
        guard raw.load(as: UInt16.self) == 0x5A4D else { return nil }  // "MZ"
        let nt = Int(raw.load(fromByteOffset: 0x3C, as: Int32.self))
        guard raw.load(fromByteOffset: nt, as: UInt32.self) == 0x0000_4550 else { return nil }  // "PE" and two zero bytes
        let stamp = raw.load(fromByteOffset: nt + 8, as: UInt32.self)
        return String(format: "%08x", stamp)
    }

    /// The report Windows archived, while it keeps it: its folder under the machine's or the user's WER folders.
    public static func reportPath(_ r: Crashes.Record) -> String? {
        guard !r.file.isEmpty else { return nil }
        var roots: [String] = []
        if let data = environmentValue("ProgramData") { roots.append(data + "\\Microsoft\\Windows\\WER") }  // not words: WER's folders
        if let local = environmentValue("LOCALAPPDATA") { roots.append(local + "\\Microsoft\\Windows\\WER") }  // not words: WER's folders
        for root in roots {
            for kind in ["ReportArchive", "ReportQueue"] {  // not words: WER's folders
                let path = root + "\\" + kind + "\\" + r.file
                if withWide(path, { GetFileAttributesW($0) }) != INVALID_FILE_ATTRIBUTES { return path }
            }
        }
        return nil
    }

    // MARK: - The event log (wevtapi.dll, loaded by name: its header is not in Swift's WinSDK)

    typealias Query = @convention(c) (HANDLE?, UnsafePointer<WCHAR>?, UnsafePointer<WCHAR>?, DWORD) -> HANDLE?
    typealias Next = @convention(c) (HANDLE?, DWORD, UnsafeMutablePointer<HANDLE?>?, DWORD, DWORD, UnsafeMutablePointer<DWORD>?) -> WindowsBool
    typealias Render = @convention(c) (HANDLE?, HANDLE?, DWORD, DWORD, UnsafeMutableRawPointer?, UnsafeMutablePointer<DWORD>?,
                                       UnsafeMutablePointer<DWORD>?) -> WindowsBool
    typealias Close = @convention(c) (HANDLE?) -> WindowsBool

    struct EventLog: @unchecked Sendable { let query: Query, next: Next, render: Render, close: Close }

    static let eventLog: EventLog? = {
        guard let dll = withWide("wevtapi.dll", { LoadLibraryW($0) }) else { return nil }  // not words: a DLL name
        func proc<T>(_ name: String, _ type: T.Type) -> T? { GetProcAddress(dll, name).map { unsafeBitCast($0, to: type) } }
        guard let q = proc("EvtQuery", Query.self), let n = proc("EvtNext", Next.self),  // not words: API names
              let r = proc("EvtRender", Render.self), let c = proc("EvtClose", Close.self) else { return nil }  // not words: API names
        return EventLog(query: q, next: n, render: r, close: c)
    }()

    static let channelPath: DWORD = 0x1, renderXML: DWORD = 1

    /// Every 1000 and 1001 event's XML that names Steinra (case-insensitive); nil when the log cannot be queried.
    static func readLog() -> [String]? { read("Application", WinCrashes.query) { $0.range(of: "steinra", options: .caseInsensitive) != nil } }  // not words: a log's name, a match

    /// What Windows wrote of a crash of the whole PC within the last day (`SystemCrash`); nil when the log cannot be queried.
    public static func systemRecords() -> [WinCrashes.Event]? { read("System", WinCrashes.systemQuery) { _ in true }?.compactMap(WinCrashes.parse) }  // not words: a log's name

    private static func read(_ channel: String, _ query: String, keeps: (String) -> Bool) -> [String]? {
        guard let api = eventLog else { return nil }
        guard let results = withWide(channel, { channel in withWide(query) { api.query(nil, channel, $0, channelPath) } })
        else { return nil }
        defer { _ = api.close(results) }
        var xmls: [String] = []
        var batch = [HANDLE?](repeating: nil, count: 64)
        var buffer = [UInt16](repeating: 0, count: 8192)
        while true {
            var got: DWORD = 0
            guard batch.withUnsafeMutableBufferPointer({ api.next(results, DWORD($0.count), $0.baseAddress, 0, 0, &got) }).boolValue
            else { break }  // ERROR_NO_MORE_ITEMS, or a read error: what was read so far stands
            for i in 0..<Int(got) {
                defer { _ = api.close(batch[i]) }
                guard let xml = render(api, batch[i], &buffer) else { continue }
                if keeps(xml) { xmls.append(xml) }
            }
        }
        return xmls
    }

    static func render(_ api: EventLog, _ event: HANDLE?, _ buffer: inout [UInt16]) -> String? {
        var used: DWORD = 0, count: DWORD = 0
        let bytes = DWORD(buffer.count * 2)
        if !buffer.withUnsafeMutableBytes({ api.render(nil, event, renderXML, bytes, $0.baseAddress, &used, &count) }).boolValue {
            guard GetLastError() == DWORD(ERROR_INSUFFICIENT_BUFFER) else { return nil }
            buffer = [UInt16](repeating: 0, count: Int(used) / 2 + 1)
            let more = DWORD(buffer.count * 2)
            guard buffer.withUnsafeMutableBytes({ api.render(nil, event, renderXML, more, $0.baseAddress, &used, &count) }).boolValue
            else { return nil }
        }
        let units = Int(used) / 2
        return String(decoding: buffer.prefix(units).prefix { $0 != 0 }, as: UTF16.self)
    }

    static func moduleFileName() -> String? {
        var buffer = [WCHAR](repeating: 0, count: 32_768)
        let length = GetModuleFileNameW(nil, &buffer, DWORD(buffer.count))
        guard length > 0 else { return nil }
        return String(decoding: buffer.prefix(Int(length)), as: UTF16.self)
    }
}
