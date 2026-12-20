import AppKit
import SwiftUI
import PulseCore
import PulseText

// Pulse's design language (owner, 2026-11-12: "like Apple / Steve Jobs … a nice mix with the
// system on gaming laptops"): Apple's restraint — generous spacing, one type family, clear hierarchy, continuous corners — carrying a
// gaming overlay's character — graphite surfaces, glowing ring gauges, sparklines, colour that changes at thresholds.
// Two themes the owner picks (2026-11-12: "dark should be a choice … the dock design in Apple's glass colour"):
// Graphite — opaque, always dark, the gaming look; Glass — Apple's translucent material, follows light/dark.
// The data colours (cyan / amber / red) are the same in both. See DECISIONS.md.

/// Gaming-overlay palette. Fixed colours, not system ones: the panel is always dark so the neon reads the same in light
/// and dark mode.
enum Neon {
    static let background = Color(red: 0.039, green: 0.047, blue: 0.063)   // #0A0C10
    static let card = Color(red: 0.078, green: 0.094, blue: 0.122)         // #14181F
    static let track = Color.white.opacity(0.08)
    static let text = Color.white
    static let dim = Color.white.opacity(0.55)
    static let cyan = Color(red: 0.0, green: 0.898, blue: 1.0)             // #00E5FF — normal
    static let amber = Color(red: 1.0, green: 0.702, blue: 0.0)            // #FFB300 — warning
    static let red = Color(red: 1.0, green: 0.239, blue: 0.341)            // #FF3D57 — danger
    static let green = Color(red: 0.20, green: 0.84, blue: 0.40)           // free memory, as in the menu bar

    /// A reading's colour by its level (`Levels`, the one rule for Overview and the preview); dim when not read.
    static func color(_ level: Level?) -> Color {
        switch level {
        case nil: dim
        case .normal: cyan
        case .attention: amber
        case .danger: red
        }
    }
}

extension Neon {
    static let surface = LinearGradient(colors: [Color(red: 0.11, green: 0.125, blue: 0.16), Color(red: 0.078, green: 0.09, blue: 0.118)],
                                        startPoint: .top, endPoint: .bottom)
    static let hairline = Color.white.opacity(0.07)
}

enum PulseTheme: String, CaseIterable, Identifiable {
    case graphite, glass
    static let storageKey = "theme"
    var id: String { rawValue }
    var title: String { t(self == .graphite ? .settingsGraphite : .settingsGlass) }
    /// Graphite is always dark; Glass follows the system.
    var colorScheme: ColorScheme? { self == .graphite ? .dark : nil }
    var text: Color { self == .graphite ? .white : .primary }
    var dim: Color { self == .graphite ? Color.white.opacity(0.55) : .secondary }
    var track: Color { self == .graphite ? Color.white.opacity(0.08) : Color.primary.opacity(0.10) }
}

private struct ThemeKey: EnvironmentKey { static let defaultValue = PulseTheme.graphite }
extension EnvironmentValues {
    var pulseTheme: PulseTheme {
        get { self[ThemeKey.self] }
        set { self[ThemeKey.self] = newValue }
    }
}

extension View {
    /// The surface of a card or panel in the current theme. Glass uses macOS 26's Liquid Glass where present, the
    /// system material before it.
    @ViewBuilder func pulseSurface(_ theme: PulseTheme, radius: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        switch theme {
        case .graphite:
            self.background(Neon.surface, in: shape).overlay(shape.strokeBorder(Neon.hairline, lineWidth: 1))
        case .glass:
            if #available(macOS 26.0, *) {
                // A hairline edge keeps the card visible where the glass sits on a plain background.
                self.glassEffect(.regular, in: shape).overlay(shape.strokeBorder(Color.white.opacity(0.14), lineWidth: 1))
            } else {
                self.background(.regularMaterial, in: shape).overlay(shape.strokeBorder(Color.primary.opacity(0.08), lineWidth: 1))
            }
        }
    }
}

/// Every page's scroll area. In Glass its content is one glass group (`GlassEffectContainer`): each `glassEffect`
/// alone is its own glass layer, redrawn and re-animated whenever a card's text changes — My jobs' rows change every
/// 5 s and cost ~1.3 % of a core more in Glass than in Graphite (T57, measured 2026-11-21). The group must sit inside
/// the ScrollView: around it (on the window's page area) it measured no gain. Spacing 0: cards 8 pt apart never blend.
struct PageScroll<Content: View>: View {
    @Environment(\.pulseTheme) private var theme
    @ViewBuilder var content: Content

    var body: some View {
        ScrollView {
            if theme == .glass, #available(macOS 26.0, *) {
                GlassEffectContainer(spacing: 0) { content }
            } else {
                content
            }
        }
    }
}

/// A card: continuous 20 pt corners (apple-style §2 "Section"), graphite or glass.
struct NeonCard<Content: View>: View {
    @Environment(\.pulseTheme) private var theme
    var padding: CGFloat = 16
    @ViewBuilder var content: Content
    var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .pulseSurface(theme, radius: 20)
    }
}

/// A row's facts and its buttons: side by side while the facts keep `RowControls.macMinimum`, else the buttons go under
/// them, at the row's end. Decided by the buttons' width alone, so a CPU reading that grows a digit never moves them.
/// Children: the facts, then the buttons; a row whose job is gone has no buttons.
struct RowWithControls: Layout {
    var minimum = RowControls.macMinimum
    private static let gap: CGFloat = 10, lineGap: CGFloat = 8

    private struct Measured { let inline: Bool, factsWidth: CGFloat, facts: CGSize, controls: CGSize }

    private func measure(_ width: CGFloat, _ subviews: Subviews) -> Measured {
        guard subviews.count > 1 else {
            return Measured(inline: true, factsWidth: width, facts: subviews[0].sizeThatFits(ProposedViewSize(width: width, height: nil)), controls: .zero)
        }
        let controls = subviews[1].sizeThatFits(.unspecified)
        let inline = RowControls(widths: [Double(controls.width)], left: 0, end: Double(width),
                                 minimum: minimum, gap: Double(Self.gap)).inline
        let factsWidth = inline ? width - controls.width - Self.gap : width
        return Measured(inline: inline, factsWidth: factsWidth,
                        facts: subviews[0].sizeThatFits(ProposedViewSize(width: factsWidth, height: nil)), controls: controls)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let width = proposal.width, width.isFinite else {
            let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
            return CGSize(width: proposal.width ?? sizes.map(\.width).reduce(-Self.gap) { $0 + Self.gap + $1 },
                          height: sizes.map(\.height).max() ?? 0)
        }
        let m = measure(width, subviews)
        return CGSize(width: width, height: m.inline ? max(m.facts.height, m.controls.height)
            : m.facts.height + Self.lineGap + m.controls.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let m = measure(bounds.width, subviews)
        let facts = ProposedViewSize(width: m.factsWidth, height: m.facts.height)
        if m.inline {
            subviews[0].place(at: CGPoint(x: bounds.minX, y: bounds.midY), anchor: .leading, proposal: facts)
            if subviews.count > 1 { subviews[1].place(at: CGPoint(x: bounds.maxX, y: bounds.midY), anchor: .trailing, proposal: .unspecified) }
        } else {
            subviews[0].place(at: CGPoint(x: bounds.minX, y: bounds.minY), anchor: .topLeading, proposal: facts)
            subviews[1].place(at: CGPoint(x: bounds.maxX, y: bounds.maxY), anchor: .bottomTrailing, proposal: .unspecified)
        }
    }
}

/// Children one after another, on a new line when the next one would pass the edge (a bar's legend).
struct FlowRow: Layout {
    var spacing: CGFloat = 12
    var lineSpacing: CGFloat = 4

    private func places(_ width: CGFloat, _ subviews: Subviews) -> (points: [CGPoint], size: CGSize) {
        var points: [CGPoint] = [], x: CGFloat = 0, y: CGFloat = 0, line: CGFloat = 0, widest: CGFloat = 0
        for s in subviews {
            let size = s.sizeThatFits(ProposedViewSize(width: width, height: nil))
            if x > 0, x + size.width > width { x = 0; y += line + lineSpacing; line = 0 }
            points.append(CGPoint(x: x, y: y))
            x += size.width + spacing
            line = max(line, size.height)
            widest = max(widest, x - spacing)
        }
        return (points, CGSize(width: widest, height: y + line))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        places(proposal.width ?? .infinity, subviews).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (s, p) in zip(subviews, places(bounds.width, subviews).points) {
            s.place(at: CGPoint(x: bounds.minX + p.x, y: bounds.minY + p.y), anchor: .topLeading,
                    proposal: ProposedViewSize(width: bounds.width, height: nil))
        }
    }
}

/// Small uppercase label used above every value.
struct Eyebrow: View {
    @Environment(\.pulseTheme) private var theme
    let text: String
    var body: some View {
        // By the language's rules: Turkish "İ", never "I" (`capitals`).
        Text(capitals(text)).font(.system(size: 10, weight: .semibold, design: .rounded)).tracking(captionTracking(text, 1.6))
            .foregroundStyle(theme.dim)
    }
}

/// The preview's smaller caption: 9 pt, its colour the place's own.
struct SmallCaption: View {
    let text: String
    var body: some View {
        Text(capitals(text)).font(.system(size: 9, weight: .semibold, design: .rounded)).tracking(captionTracking(text, 1.5))
    }
}

struct StatusPill: View {
    let text: String
    let color: Color
    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(text).font(.system(size: 11, weight: .semibold, design: .rounded)).foregroundStyle(color)
        }
        .padding(.horizontal, 10).padding(.vertical, 5)
        .background(color.opacity(0.12), in: Capsule())
        .overlay(Capsule().strokeBorder(color.opacity(0.25), lineWidth: 1))
        .accessibilityElement(children: .combine)
    }
}

extension PressureLevel {
    var neon: Color {
        switch self {
        case .normal: Neon.cyan
        case .warning: Neon.amber
        case .critical: Neon.red
        case .unknown: Neon.dim
        }
    }
}

/// A 270° dial with a glowing arc. No animation: the value changes every 2 s and an animation would draw 60 frames for
/// each change — that is the panel's whole CPU budget.
struct RingGauge: View {
    @Environment(\.pulseTheme) private var theme
    let fraction: Double?
    let color: Color
    var lineWidth: CGFloat = 7
    private let sweep = 0.75

    var body: some View {
        let f = min(max(fraction ?? 0, 0), 1)
        ZStack {
            Circle().trim(from: 0, to: sweep)
                .stroke(theme.track, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
            // The glow is a wider, faint stroke under the arc — not a blurred shadow, which is re-rendered on every
            // update (measured 2026-11-12: four shadowed gauges kept the open panel above its 1 % CPU budget).
            Circle().trim(from: 0, to: sweep * f)
                .stroke(color.opacity(0.18), style: StrokeStyle(lineWidth: lineWidth * 2.2, lineCap: .round))
            Circle().trim(from: 0, to: sweep * f)
                .stroke(AngularGradient(colors: [color.opacity(0.35), color], center: .center,
                                        startAngle: .degrees(0), endAngle: .degrees(360 * sweep * max(f, 0.01))),
                        style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
        }
        .rotationEffect(.degrees(135))
        .padding(4)
    }
}

/// The last 10 minutes as a line with a soft fill. One line per run (`RingBuffer.runs`): a sleep inside the 10 minutes
/// is left blank, not bridged.
///
/// Drawn with shapes, never a `Canvas` (T55, 2026-11-20): every redraw of a Canvas took about 40 MB of graphics memory
/// for about a second — Overview, which redraws its four sparklines every 2 s, sat at 87–93 MB half of the time instead
/// of 47 MB (`footprint`: "Owned physical footprint (graphics)" 41 MB dirty, then reclaimable). Shapes are drawn in the
/// window's own pass. `LiveDrawingTests` keeps Canvas out of the app.
struct Sparkline: View {
    let runs: [[RingBuffer.Point]]
    let maxValue: Double?
    let color: Color

    var body: some View {
        ZStack {
            if let scale = SparkScale(runs: runs, maxValue: maxValue) {
                SparkShape(runs: runs, scale: scale, closed: true)
                    .fill(LinearGradient(colors: [color.opacity(0.35), color.opacity(0)], startPoint: .top, endPoint: .bottom))
                SparkShape(runs: runs, scale: scale, closed: false).stroke(color, lineWidth: 1.2)
            }
        }
        .accessibilityHidden(true)
    }
}

/// The runs as lines, or (`closed`) as the areas under them down to the strip's foot.
struct SparkShape: Shape {
    let runs: [[RingBuffer.Point]]
    let scale: SparkScale
    let closed: Bool

    func path(in rect: CGRect) -> Path {
        var path = Path()
        for run in runs where run.count >= 2 {
            let pts = run.map { p in
                let at = scale.place(p, width: rect.width, height: rect.height)
                return CGPoint(x: rect.minX + at.x, y: rect.minY + at.y)
            }
            path.move(to: pts[0])
            for p in pts.dropFirst() { path.addLine(to: p) }
            if closed {
                path.addLine(to: CGPoint(x: pts[pts.count - 1].x, y: rect.maxY))
                path.addLine(to: CGPoint(x: pts[0].x, y: rect.maxY))
                path.closeSubpath()
            }
        }
        return path
    }
}

/// Reads the owner's theme choice and hands it to every view under it.
struct Themed: ViewModifier {
    @AppStorage(PulseTheme.storageKey) private var theme = PulseTheme.graphite
    func body(content: Content) -> some View {
        content.environment(\.pulseTheme, theme).preferredColorScheme(theme.colorScheme)
    }
}

extension View {
    func themed() -> some View { modifier(Themed()) }
}

// MARK: - Page building blocks shared by the list sections (Background items, Open at login, Uninstall)

struct PageHeader<Trailing: View>: View {
    @Environment(\.pulseTheme) private var theme
    let title: String
    let subtitle: String
    @ViewBuilder var trailing: Trailing
    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 26, weight: .bold, design: .rounded)).foregroundStyle(theme.text)
                Text(subtitle).font(.system(size: 12)).foregroundStyle(theme.dim).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 16)
            trailing
        }
    }
}

extension PageHeader where Trailing == EmptyView {
    init(title: String, subtitle: String) { self.init(title: title, subtitle: subtitle) { EmptyView() } }
}

/// A count with a label and a coloured dot, in a small card.
struct StatTile: View {
    @Environment(\.pulseTheme) private var theme
    let value: String
    let label: String
    let color: Color
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Circle().fill(color).frame(width: 7, height: 7)
                Eyebrow(text: label)
            }
            Spacer(minLength: 6)
            Text(value).font(.system(size: 24, weight: .bold, design: .rounded)).monospacedDigit().foregroundStyle(theme.text)
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .pulseSurface(theme, radius: 16)
        .accessibilityElement(children: .combine)
    }
}

/// A page's tiles in one row, all as tall as the tallest: a label that wraps in a long language made its tile taller
/// than its neighbours, and the row stood uneven (Russian's My jobs at 820 pt, 2026-12-19).
struct TileRow<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        HStack(spacing: 12) { content }.fixedSize(horizontal: false, vertical: true)
    }
}

/// A row on its own rounded surface, slightly lighter under the pointer.
struct RowCard<Content: View>: View {
    @Environment(\.pulseTheme) private var theme
    @State private var hover = false
    @ViewBuilder var content: Content
    var body: some View {
        content
            .padding(.horizontal, 14).padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.white.opacity(hover ? 0.06 : 0.0), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .pulseSurface(theme, radius: 14)
            .onHover { hover = $0 }
    }
}

/// Small capsule button. `.destructive` is red, `.prominent` the cyan accent, `.plain` neutral.
struct PillButton: View {
    enum Kind { case plain, prominent, destructive }
    @Environment(\.pulseTheme) private var theme
    @Environment(\.isEnabled) private var isEnabled
    let title: String
    var kind: Kind = .plain
    let action: () -> Void
    var body: some View {
        let tint: Color = switch kind {
        case .plain: theme.text
        case .prominent: Neon.cyan
        case .destructive: Neon.red
        }
        Button(action: action) {
            Text(title).font(.system(size: 11, weight: .semibold, design: .rounded)).foregroundStyle(tint)
                .padding(.horizontal, 11).padding(.vertical, 5)
                .background(tint.opacity(kind == .plain ? 0.08 : 0.14), in: Capsule())
                .overlay(Capsule().strokeBorder(tint.opacity(0.25), lineWidth: 1))
                .contentShape(Capsule())
                .opacity(isEnabled ? 1 : 0.4)
        }
        .buttonStyle(.plain)
    }
}

/// A coloured state label: running, disabled, …
struct StateChip: View {
    let text: String
    let color: Color
    var body: some View {
        Text(text).font(.system(size: 10, weight: .semibold, design: .rounded)).foregroundStyle(color)
            .lineLimit(1)
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(color.opacity(0.14), in: Capsule())
    }
}

/// A search field styled for the dark surfaces.
struct SearchField: View {
    @Environment(\.pulseTheme) private var theme
    let prompt: String
    @Binding var text: String
    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").font(.system(size: 12)).foregroundStyle(theme.dim)
            TextField(prompt, text: $text).textFieldStyle(.plain).font(.system(size: 13))
            if !text.isEmpty {
                Button { text = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(theme.dim) }
                    .buttonStyle(.plain).accessibilityLabel(t(.commonClearSearch))
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
        .pulseSurface(theme, radius: 10)
    }
}

/// Each file's Finder icon, fetched once. `NSWorkspace.icon(forFile:)` hands back a new image on every call, which
/// SwiftUI then draws again on every refresh of a page — My jobs every 5 s (T92, seen as `NSImage drawInRect` in a
/// sample). Emptied past `limit`, so a long Uninstall list cannot hold icons for ever.
@MainActor enum FileIcons {
    private static var cache: [String: NSImage] = [:]
    static let limit = 300

    static func icon(_ path: String) -> NSImage {
        if let icon = cache[path] { return icon }
        if cache.count >= limit { cache.removeAll() }
        let icon = NSWorkspace.shared.icon(forFile: path)
        cache[path] = icon
        return icon
    }
}

/// The icon of the app a path belongs to, or a symbol when there is none.
struct ItemIcon: View {
    let path: String?
    var symbol = "gearshape.2"
    var body: some View {
        if let path, let app = Grouper.outerApp(of: path) {
            Image(nsImage: FileIcons.icon(app)).resizable().frame(width: 28, height: 28)
        } else {
            Image(systemName: symbol).font(.system(size: 15)).foregroundStyle(Neon.cyan)
                .frame(width: 28, height: 28)
                .background(Neon.cyan.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
    }
}
