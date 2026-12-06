import AppKit
import SwiftUI
import PulseCore

extension View {
    /// Keeps the menu bar preview's window exactly as tall as the preview (T74, `PanelFit` says why).
    func fitsWindowHeight() -> some View { modifier(PanelWindowFit()) }
}

private struct PanelWindowFit: ViewModifier {
    @State private var window: NSWindow?
    @State private var height: CGFloat = 0

    func body(content: Content) -> some View {
        content
            .background(WindowFinder { window = $0; fit() })
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0; fit() }
            // The window keeps its frame while closed; a row that came or went meanwhile is fitted on the next opening.
            .onAppear { fit() }
    }

    private func fit() {
        guard let window, let rect = PanelFit.contentRect(current: window.contentRect(forFrameRect: window.frame), height: height)
        else { return }
        window.setFrame(window.frameRect(forContentRect: rect), display: true)
    }
}

/// Hands over the window this view lands in; SwiftUI gives no other way to reach a `MenuBarExtra`'s window.
private struct WindowFinder: NSViewRepresentable {
    let found: (NSWindow?) -> Void

    final class Probe: NSView {
        var found: ((NSWindow?) -> Void)?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            found?(window)
        }
    }

    func makeNSView(context: Context) -> Probe {
        let v = Probe()
        v.found = found
        return v
    }

    func updateNSView(_ v: Probe, context: Context) { v.found = found }
}
