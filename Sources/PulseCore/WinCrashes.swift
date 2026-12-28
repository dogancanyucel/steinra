import Foundation

/// Steinra's own crashes on Windows (T86, the Mac's T81 twin; owner 2026-11-29). Windows writes no file a user reads
/// like the Mac's `.ips`; it logs each crash in the Application event log - "Application Error" event 1000 (the
/// program, its version, the faulting module, the exception code, its path, a report id) - and Windows Error Reporting
/// event 1001 names the report folder it archived (`ReportArchive\AppCrash_Steinra.exe_...\Report.wer`, text). This is
/// the pure part: an event's XML into its fields, and the fields into the Mac's `Crashes.Record`, which the shared
/// `Crashes.merge`, `unseen`, `markSeen` and `reportLine` then treat as the Mac does. Measured on the laptop 2026-12-05:
/// 1,415 events 1000/1001 back to 2026-08-20, two of them Steinra's (2026-11-29) plus the UI spike's four.
public enum WinCrashes {
    /// An event's `<Data Name='...'>value</Data>` pairs and its `TimeCreated SystemTime`, from the XML Windows renders.
    public struct Event: Sendable, Equatable {
        public var id: Int
        public var time: Date
        public var data: [String: String]

        public init(id: Int, time: Date, data: [String: String]) { self.id = id; self.time = time; self.data = data }
    }

    /// Where the person's Steinra and its `steinra` command live, to tell this Steinra's crash from another program
    /// of the same file name: by the whole path, never by the name alone (the Mac's rule, `Crashes.mightBeOurs`).
    public struct OwnPaths: Sendable, Equatable {
        public var app: [String]
        public var helper: [String]

        public init(app: [String], helper: [String]) { self.app = app; self.helper = helper }
    }

    /// One rendered event, or nil when it is not a whole event (no id, no time).
    public static func parse(_ xml: String) -> Event? {
        guard let idText = between(xml, "<EventID", "</EventID>").map({ String($0.drop { $0 != ">" }.dropFirst()) }),
              let id = Int(idText.trimmingCharacters(in: .whitespaces)),
              let stamp = attribute(xml, element: "TimeCreated", name: "SystemTime"), let time = systemTime(stamp)
        else { return nil }
        var data: [String: String] = [:]
        var rest = Substring(xml)
        while let open = rest.range(of: "<Data Name='") {  // not words: Event Log XML
            let afterName = rest[open.upperBound...]
            guard let nameEnd = afterName.firstIndex(of: "'") else { break }
            let name = String(afterName[..<nameEnd])
            let afterQuote = afterName[afterName.index(after: nameEnd)...]
            if afterQuote.hasPrefix("/>") {
                data[name] = ""
                rest = afterQuote.dropFirst(2)
                continue
            }
            guard afterQuote.hasPrefix(">"), let close = afterQuote.range(of: "</Data>") else { break }
            data[name] = unescape(String(afterQuote[afterQuote.index(after: afterQuote.startIndex)..<close.lowerBound]))
            rest = afterQuote[close.upperBound...]
        }
        return Event(id: id, time: time, data: data)
    }

    /// The running Steinra's build, to name the version of a crash of this same build: Steinra's exe carries no
    /// version resource, so Windows logs "0.0.0.0", but it logs the exe's link time (`AppTimeStamp`), which is this
    /// build's own when the crashed exe is the running one.
    public struct OwnBuild: Sendable, Equatable {
        /// The exe header's link time as Windows writes it, eight hex digits ("6b0babe2").
        public var stamp: String
        /// "0.1.0 (612)", the installed version (`version.txt`); nil for a build run in place.
        public var version: String?

        public init(stamp: String, version: String?) { self.stamp = stamp; self.version = version }
    }

    /// Steinra's crash from an "Application Error" event 1000, or nil when the event is another program's.
    /// - folders: report ids (`IntegratorReportId`) to their archived folder, from the 1001 events (`reportFolders`).
    public static func record(_ e: Event, own: OwnPaths, folders: [String: String] = [:], build: OwnBuild? = nil) -> Crashes.Record? {
        guard e.id == 1000, let path = e.data["AppPath"], let reportID = e.data["IntegratorReportId"], !reportID.isEmpty
        else { return nil }
        let part: Crashes.Part
        if own.app.contains(where: { same(path, $0) }) { part = .app }
        else if own.helper.contains(where: { same(path, $0) }) { part = .helper }
        else { return nil }
        let id = reportID.lowercased()
        let sameBuild = build.flatMap { b in e.data["AppTimeStamp"].map { $0.lowercased() == b.stamp.lowercased() } } ?? false
        return Crashes.Record(id: id, date: e.time, part: part,
                              version: version(e.data["AppVersion"]) ?? (part == .app && sameBuild ? build?.version : nil),
                              kind: kind(code: e.data["ExceptionCode"], module: e.data["ModuleName"]),
                              file: folders[id].map { $0 + "\\" + reportFile } ?? "")
    }

    /// Windows Error Reporting's event 1001: its report id to the folder it archived (the folder's last part only:
    /// the record keeps no path of this PC). Reports Windows keeps in its queue are found the same way.
    public static func reportFolders(_ events: [Event]) -> [String: String] {
        var folders: [String: String] = [:]
        for e in events where e.id == 1001 {
            guard let id = e.data["ReportId"], !id.isEmpty, let store = e.data["StorePath"], !store.isEmpty else { continue }
            let last = store.split(separator: "\\").last.map(String.init) ?? ""
            // One plain folder name: any program can write to the Application log, and a `/` or `..` in it led Show in
            // File Explorer out of WER's folders (T202, G5-13).
            if last.hasPrefix("AppCrash_"), !last.contains(".."), !last.contains(where: { "/:*?\"<>|".contains($0) }) {  // not words: WER's folder prefix
                folders[id.lowercased()] = last
            }
        }
        return folders
    }

    /// The text file inside a report folder, which the person can read before attaching it.
    public static let reportFile = "Report.wer"  // not words: Windows' file name

    /// The XPath query for both events. The reader asks oldest first (no reverse flag), so a report's later 1001 - its
    /// archived folder after its queued one - is the one `reportFolders` keeps.
    public static let query = "*[System[(EventID=1000 or EventID=1001)]]"  // not words: Event Log XPath
    /// Windows' word of its own crash, as it starts again (`SystemCrash`), a day back at the most.
    public static let systemQuery = "*[System[Provider[@Name='Microsoft-Windows-WER-SystemErrorReporting'] and (EventID=1001 or EventID=1019) and TimeCreated[timediff(@SystemTime) <= 86400000]]]"  // not words: Event Log XPath

    // MARK: - Inside

    /// Windows' "0.0.0.0" is no version: the exe carries no version resource.
    static func version(_ v: String?) -> String? {
        guard let v, !v.isEmpty, v != "0.0.0.0" else { return nil }
        return v
    }

    /// "0xc000001d in swiftCore.dll": the exception and where, as Windows names them (a maintainer searches them).
    static func kind(code: String?, module: String?) -> String? {
        guard let code, !code.isEmpty else { return nil }
        let shown = code.hasPrefix("0x") ? code : "0x" + code
        guard let module, !module.isEmpty else { return shown }
        return shown + " in " + module  // not words: a maintainer's line, the same in every language (the Mac's kind)
    }

    /// Paths compare as Windows does: case-insensitive, either slash, an optional `\\?\` prefix.
    static func same(_ a: String, _ b: String) -> Bool { normal(a) == normal(b) }

    static func normal(_ p: String) -> String {
        var s = p.replacingOccurrences(of: "/", with: "\\")
        if s.hasPrefix("\\\\?\\") { s.removeFirst(4) }
        return s.lowercased()
    }

    static func between(_ s: String, _ start: String, _ end: String) -> Substring? {
        guard let a = s.range(of: start), let b = s[a.upperBound...].range(of: end) else { return nil }
        return s[a.upperBound..<b.lowerBound]
    }

    static func attribute(_ s: String, element: String, name: String) -> String? {
        guard let open = s.range(of: "<" + element + " "), let close = s[open.upperBound...].firstIndex(of: ">") else { return nil }
        let tag = s[open.upperBound..<close]
        for quote in ["'", "\""] {
            if let a = tag.range(of: name + "=" + quote), let b = tag[a.upperBound...].firstIndex(of: Character(quote)) {
                return String(tag[a.upperBound..<b])
            }
        }
        return nil
    }

    /// "2026-11-29T04:39:37.4905711Z": seven fraction digits, which ISO8601DateFormatter does not take.
    static func systemTime(_ s: String) -> Date? {
        var text = s
        if let dot = text.firstIndex(of: "."), let z = text.lastIndex(of: "Z"), dot < z {
            let fraction = text[text.index(after: dot)..<z]
            let seconds = Double("0." + fraction) ?? 0
            text = String(text[..<dot]) + "Z"
            let f = ISO8601DateFormatter()
            return f.date(from: text).map { $0.addingTimeInterval(seconds) }
        }
        return ISO8601DateFormatter().date(from: text)
    }

    static func unescape(_ s: String) -> String {
        guard s.contains("&") else { return s }
        return s.replacingOccurrences(of: "&lt;", with: "<").replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"").replacingOccurrences(of: "&apos;", with: "'")
            .replacingOccurrences(of: "&amp;", with: "&")
    }
}
