import AppKit
import PulseCore
import PulseText
import PulseProbes

/// About (T21): Apple's standard About panel — icon, name, version and build from the bundle, the copyright line
/// (`© 2026 <ThisApp.maker>`, written by scripts/bundle.sh) — with the privacy promise and the studio's links as its
/// credits. The standard panel, not a window of our own, because it is where a Mac user looks (app menu → About) and
/// it already reads the version from the one place bundle.sh writes it.
@MainActor enum AboutPanel {
    static func show() {
        NSApp.activate()
        NSApp.orderFrontStandardAboutPanel(options: [.credits: credits()])
    }

    /// The privacy paragraph names the real data folder (the one every store writes through `StoredJSON.supportURL`),
    /// so it cannot point somewhere the app does not write. What goes online is held by NoNetworkTests, not by this text.
    static func credits() -> NSAttributedString {
        let folder = (StoredJSON<Int>.supportURL("").path as NSString).abbreviatingWithTildeInPath
        let centred = NSMutableParagraphStyle()
        centred.alignment = .center
        centred.paragraphSpacing = 8
        let body: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 11),
                                                   .foregroundColor: NSColor.secondaryLabelColor,
                                                   .paragraphStyle: centred]
        // The links first: the panel's credits box is as tall as nine lines, and below the paragraph they were seen only by who scrolled (T206).
        let text = NSMutableAttributedString()
        var link = body
        link[.foregroundColor] = NSColor.linkColor
        for (i, (title, url)) in [("stonefold.studio", ThisApp.website), ("YouTube", ThisApp.youTube)].enumerated() {
            if i > 0 { text.append(NSAttributedString(string: "  ·  ", attributes: body)) }
            link[.link] = URL(string: url)
            text.append(NSAttributedString(string: title, attributes: link))
        }
        text.append(NSAttributedString(string: "\n" + AboutWords.privacy(folder: folder, updatesItself: SelfUpdater.shared.place != .developmentBuild), attributes: body))
        return text
    }
}
