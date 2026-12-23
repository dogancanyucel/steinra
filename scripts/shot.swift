// Prints "<windowID> <width>x<height> <title>" for every on-screen window of the process named in argv[1] (or of that pid), so
// `screencapture -l <id>` can photograph the app's panel and windows (used to verify the UI; see CLAUDE.md).
import CoreGraphics
import Foundation
let owner = CommandLine.arguments.dropFirst().first ?? "Steinra"   // the process name is ThisApp.name (scripts cannot import the package)
let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
for w in list where (w[kCGWindowOwnerName as String] as? String) == owner || (w[kCGWindowOwnerPID as String] as? Int).map(String.init) == owner {
    let b = w[kCGWindowBounds as String] as? [String: Double] ?? [:]
    print(w[kCGWindowNumber as String] ?? 0, "\(Int(b["Width"] ?? 0))x\(Int(b["Height"] ?? 0))", w[kCGWindowLayer as String] ?? "", w[kCGWindowName as String] ?? "")
}
