/// Overview's "Memory by kind" on Windows (T51, the owner's photo of the Mac window, 2026-11-22): the Mac's `AppGroup`s
/// from Windows' facts - a program's executable name and folder - since `Grouper` reads macOS's `.app` bundles. No
/// program lands in `.xcode` (its words name Xcode) or `.electron` (telling an Electron app needs its files read).
public enum WinGroups {
    /// The groups a Windows minute can hold.
    public static let recorded = AppGroup.allCases.filter { $0 != .xcode && $0 != .electron }
    static let browsers: Set<String> = ["chrome", "msedge", "msedgewebview2", "firefox", "brave", "opera", "vivaldi", "arc"]  // not words: programs' names
    static let pythonAI: Set<String> = ["ollama", "ollama app", "llama-server", "llama-cli", "lms", "whisper", "whisper-cli", "uv"]  // not words: programs' names

    public static func group(_ p: WinProgram, windowsFolder: String) -> AppGroup {
        let name = p.plainName
        if name == "claude" { return .claude }
        if browsers.contains(name) { return .browsers }
        if name.hasPrefix("python") || pythonAI.contains(name) { return .pythonAI }
        if name.hasPrefix("blender") || name.hasPrefix("unrealeditor") || name.hasPrefix("shadercompileworker") || name == "unrealtrace" {
            return .blenderUnreal
        }
        if p.path.isEmpty || WinFreeUp.isInside(p.path, folder: windowsFolder) { return .system }
        return .apps
    }

    /// The groups biggest first, each with its programs biggest first (the Mac's `Grouper.summarize` order).
    public static func summarize(_ programs: [WinProgram], windowsFolder: String) -> [GroupSummary] {
        var byGroup: [AppGroup: [WinProgram]] = [:]
        for p in programs { byGroup[group(p, windowsFolder: windowsFolder), default: []].append(p) }
        return byGroup.map { group, members in
            let items = members.sorted { $0.bytes != $1.bytes ? $0.bytes > $1.bytes : $0.name < $1.name }
                .map { GroupItem(name: $0.name, bytes: $0.bytes, processCount: $0.pids.count) }
            return GroupSummary(group: group, bytes: items.reduce(0) { $0 + $1.bytes }, items: items)
        }
        .sorted { $0.bytes != $1.bytes ? $0.bytes > $1.bytes : $0.group < $1.group }
    }
}
