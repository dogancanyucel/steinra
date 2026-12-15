import AppKit
import ApplicationServices
// Usage: axpress <app name> <text>: finds the element whose label contains <text>, then presses the button on its row.
//        axpress <app name> --button <text>: presses the button whose own label contains <text> (a row's tick, whose
//        label is "Not selected: <row>" and which sits left of the row's text, so the row form never reaches it).
var args = CommandLine.arguments
let ownButton = args.count == 4 && args[2] == "--button"
if ownButton { args.remove(at: 2) }
guard args.count == 3, let app = NSWorkspace.shared.runningApplications.first(where: { $0.localizedName == args[1] }) else { print("usage/app"); exit(2) }
let root = AXUIElementCreateApplication(app.processIdentifier)
func attr(_ e: AXUIElement, _ a: String) -> AnyObject? { var v: AnyObject?; return AXUIElementCopyAttributeValue(e, a as CFString, &v) == .success ? v : nil }
func label(_ e: AXUIElement) -> String {
    var parts: [String] = []
    for a in ["AXDescription", "AXValue", "AXTitle"] { if let s = attr(e, a) as? String { parts.append(s) } }
    if let s = attr(e, "AXAttributedDescription") as? NSAttributedString { parts.append(s.string) }
    return parts.joined(separator: " ")
}
func frame(_ e: AXUIElement) -> CGRect? {
    guard let p = attr(e, "AXPosition"), let s = attr(e, "AXSize") else { return nil }
    var pt = CGPoint.zero, sz = CGSize.zero
    AXValueGetValue(p as! AXValue, .cgPoint, &pt); AXValueGetValue(s as! AXValue, .cgSize, &sz)
    return CGRect(origin: pt, size: sz)
}
var all: [AXUIElement] = []
func walk(_ e: AXUIElement, _ depth: Int) {
    all.append(e)
    guard depth < 40, let kids = attr(e, "AXChildren") as? [AXUIElement] else { return }
    for k in kids { walk(k, depth + 1) }
}
walk(root, 0)
if ownButton {
    let hits = all.filter { (attr($0, "AXRole") as? String) == "AXButton" && label($0).contains(args[2]) }
    guard hits.count == 1 else { print("\(hits.count) buttons match; need exactly one"); exit(1) }
    print("pressing '\(label(hits[0]).prefix(80))'")
    // A sheet's button that closes its sheet reports an error although it was pressed (seen 2026-12-15): look again.
    print(AXUIElementPerformAction(hits[0], kAXPressAction as CFString) == .success ? "pressed" : "press failed (or its sheet closed; look again)")
    exit(0)
}
guard let row = all.first(where: { (attr($0, "AXRole") as? String) != "AXButton" && label($0).contains(args[2]) }), let rf = frame(row) else { print("row not found"); exit(1) }
let buttons = all.filter { (attr($0, "AXRole") as? String) == "AXButton" }.compactMap { b -> (AXUIElement, CGRect)? in frame(b).map { (b, $0) } }
guard let hit = buttons.filter({ abs($0.1.midY - rf.midY) < 30 && $0.1.minX > rf.maxX - 5 }).max(by: { $0.1.minX < $1.1.minX }) else { print("no button on row \(rf)"); exit(1) }
print("row '\(label(row).prefix(60))' at \(rf.midY); pressing '\(label(hit.0))' at \(hit.1.midX),\(hit.1.midY)")
print(AXUIElementPerformAction(hit.0, kAXPressAction as CFString) == .success ? "pressed" : "press failed")
