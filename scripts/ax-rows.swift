// Prints every text (T), button (B) and other label (D) of Steinra's windows in order, whole; ax-dump.swift stops at 400 elements and 50 letters.
// swiftc -O -o <file> scripts/ax-rows.swift once, then run it after each scripts/ax-id.swift <sidebar symbol>. Outside the sandbox.
// Another Steinra beside his: its pid as the argument.
import AppKit
import ApplicationServices
let pid = CommandLine.arguments.dropFirst().first.flatMap(Int32.init) ?? NSWorkspace.shared.runningApplications.first { $0.localizedName == "Steinra" }!.processIdentifier
let root = AXUIElementCreateApplication(pid)
func attr(_ e: AXUIElement, _ a: String) -> AnyObject? { var v: AnyObject?; return AXUIElementCopyAttributeValue(e, a as CFString, &v) == .success ? v : nil }
func walk(_ e: AXUIElement) {
    let role = attr(e, "AXRole") as? String ?? "?"
    if role == "AXMenuBar" { return }
    if let v = attr(e, "AXValue") as? String, !v.isEmpty { print("T", v.replacingOccurrences(of: "\n", with: " / ")) }
    if let s = attr(e, "AXAttributedDescription") as? NSAttributedString { print(role == "AXButton" ? "B" : "D", s.string) }
    for k in (attr(e, "AXChildren") as? [AXUIElement]) ?? [] { walk(k) }
}
walk(root)
