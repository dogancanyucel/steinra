import AppKit
import ApplicationServices
// Opens a menu button and picks a line of its menu, by their words: axmenu <app name or pid> <text of the button> <text of the line>   (My jobs: "Order · suite" "#2").
// swiftc -O -o <file> scripts/ax-menu.swift once. Outside the sandbox, with nobody at the Mac: the menu stands open for half a second. A line it does not find closes the menu again.
let args = CommandLine.arguments
guard args.count == 4, let app = NSWorkspace.shared.runningApplications.first(where: { $0.localizedName == args[1] || String($0.processIdentifier) == args[1] }) else { print("usage/app"); exit(2) }
let root = AXUIElementCreateApplication(app.processIdentifier)
// An open menu keeps the app from answering the press that opened it.
AXUIElementSetMessagingTimeout(root, 1)
func attr(_ e: AXUIElement, _ a: String) -> AnyObject? { var v: AnyObject?; return AXUIElementCopyAttributeValue(e, a as CFString, &v) == .success ? v : nil }
func role(_ e: AXUIElement) -> String { attr(e, "AXRole") as? String ?? "" }
func label(_ e: AXUIElement) -> String {
    (["AXDescription", "AXValue", "AXTitle"].compactMap { attr(e, $0) as? String } + [(attr(e, "AXAttributedDescription") as? NSAttributedString)?.string].compactMap { $0 }).joined(separator: " ")
}
func all(_ e: AXUIElement, _ depth: Int = 0) -> [AXUIElement] { [e] + (depth < 40 && role(e) != "AXMenuBar" ? (attr(e, "AXChildren") as? [AXUIElement] ?? []).flatMap { all($0, depth + 1) } : []) }
let buttons = all(root).filter { ["AXMenuButton", "AXPopUpButton"].contains(role($0)) && label($0).contains(args[2]) }
guard let button = buttons.first else { print("no menu button '\(args[2])'"); exit(1) }
// SwiftUI's menu button knows no press, only this; its open menu stands in the window's tree.
AXUIElementPerformAction(button, kAXShowMenuAction as CFString)
var lines: [AXUIElement] = []
for _ in 0..<20 where lines.isEmpty { usleep(100_000); lines = all(root).filter { role($0) == "AXMenuItem" } }
print("lines: " + lines.map(label).filter { !$0.isEmpty }.joined(separator: " | "))
guard let line = lines.first(where: { label($0).contains(args[3]) }) else {
    for menu in all(root) where role(menu) == "AXMenu" { AXUIElementPerformAction(menu, kAXCancelAction as CFString) }
    print("no line '\(args[3])'"); exit(1)
}
print("picking '\(label(line))'")
let answer = AXUIElementPerformAction(line, kAXPressAction as CFString)
print(answer == .success || answer == .cannotComplete ? "picked" : "not picked: \(answer.rawValue)")
