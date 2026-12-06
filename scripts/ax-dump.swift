import AppKit
import ApplicationServices
let app = NSWorkspace.shared.runningApplications.first { $0.localizedName == "Steinra" }!
let root = AXUIElementCreateApplication(app.processIdentifier)
func attr(_ e: AXUIElement, _ a: String) -> AnyObject? { var v: AnyObject?; return AXUIElementCopyAttributeValue(e, a as CFString, &v) == .success ? v : nil }
var n = 0
func walk(_ e: AXUIElement, _ d: Int) {
    n += 1
    let role = attr(e, "AXRole") as? String ?? "?"
    var names: [String] = []
    var an: CFArray?
    AXUIElementCopyAttributeNames(e, &an)
    for a in (an as? [String]) ?? [] where ["AXDescription","AXValue","AXTitle","AXLabel","AXIdentifier"].contains(a) || a.contains("Description") {
        if let v = attr(e, a) { names.append("\(a)=\(String(describing: v).prefix(50))") }
    }
    if n < 400, role != "AXGroup" || !names.isEmpty { print(String(repeating: " ", count: min(d, 20)), role, names.joined(separator: " ")) }
    for k in (attr(e, "AXChildren") as? [AXUIElement]) ?? [] { walk(k, d + 1) }
}
walk(root, 0)
print("elements", n)
