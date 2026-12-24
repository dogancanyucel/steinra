/// A job's name as an agent or a script gave it, made safe to show: one line in My jobs and in `steinra status`, which
/// other agents read. Unbounded, one name with line breaks filled the page and could pass for more lines of status (T150).
public enum JobName {
    public static let limit = 120

    /// Line breaks, control characters and marks that turn the writing direction become a space, runs of spaces one;
    /// cut at `limit`. nil when nothing is left.
    public static func tidy(_ name: String) -> String? {
        let plain = String(String.UnicodeScalarView(name.unicodeScalars.prefix(limit * 8).map { turns($0) ? " " : $0 }))
        let line = plain.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return line.isEmpty ? nil : String(line.prefix(limit))
    }

    /// The same marks out of a folder's path, never cut: a path is read to its end, and one with a line break in it printed
    /// lines of its own in `steinra status`, which scripts read (T196).
    public static func oneLine(_ path: String) -> String {
        String(String.UnicodeScalarView(path.unicodeScalars.map { turns($0) ? " " : $0 }))
    }

    /// Unicode's own line and paragraph separators too: a folder's name may hold them on both systems, and a reader that splits lines there sees one of the
    /// name's own. And the tag letters: nobody sees them, a model reads them (T283).
    private static func turns(_ s: Unicode.Scalar) -> Bool {
        switch s.properties.generalCategory {
        case .control, .lineSeparator, .paragraphSeparator: true
        default: (0x202A...0x202E).contains(s.value) || (0x2066...0x2069).contains(s.value) || (0xE0000...0xE007F).contains(s.value)
        }
    }
}

extension GateState {
    /// Its names as they may be shown. Steinra writes the file from requests it has tidied, but while it is closed the file is as much any program's word as a
    /// request is: a name with line breaks in it printed lines of status of its own (T283, check A6 of the scan road).
    public var tidied: GateState {
        func name(_ s: String) -> String { JobName.tidy(s) ?? "?" }
        var state = self
        for i in state.running.indices { state.running[i].name = name(state.running[i].name) }
        for i in state.waiting.indices {
            state.waiting[i].name = name(state.waiting[i].name)
            switch state.waiting[i].wait {
            case .nearLine(let first, let gap)?: state.waiting[i].wait = .nearLine(first: name(first), gap: gap)
            case .cpuBusy(let percent, let behind)?: state.waiting[i].wait = .cpuBusy(percent: percent, behind: name(behind))
            case .behind(let job)?: state.waiting[i].wait = .behind(job: name(job))
            default: break
            }
        }
        return state
    }
}
