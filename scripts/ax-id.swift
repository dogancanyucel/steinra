import AppKit
import ApplicationServices
let app = NSWorkspace.shared.runningApplications.first { $0.localizedName == "Steinra" }!
let root = AXUIElementCreateApplication(app.processIdentifier)
func attr(_ e: AXUIElement, _ a: String) -> AnyObject? { var v: AnyObject?; return AXUIElementCopyAttributeValue(e, a as CFString, &v) == .success ? v : nil }
func find(_ e: AXUIElement, _ d: Int) -> AXUIElement? {
    if (attr(e, "AXIdentifier") as? String) == CommandLine.arguments[1] { return e }
    guard d < 30 else { return nil }
    // A confirmation on the menu bar preview is its own window, listed in the app's AXWindows, not its AXChildren
    // (T90-Mac, 2026-12-05: the ⏻ question's buttons read "not found").
    let kids = ((attr(e, "AXChildren") as? [AXUIElement]) ?? []) + (d == 0 ? (attr(e, "AXWindows") as? [AXUIElement]) ?? [] : [])
    for k in kids { if let f = find(k, d + 1) { return f } }
    return nil
}
if let b = find(root, 0) { print(AXUIElementPerformAction(b, kAXPressAction as CFString) == .success ? "pressed" : "failed") } else { print("not found") }
