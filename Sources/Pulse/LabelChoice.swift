import SwiftUI
import PulseCore
import PulseText

/// T26: the switches for what the menu bar label shows — the same row in the menu bar preview and in Settings (owner,
/// 2026-11-14: "let the choice be made in the panel too"). A chip changes the label at once through `Monitor`, the one
/// writer of the stored choice. The last value shown cannot be turned off: an empty label is an item nobody can click.
struct LabelChoiceRow: View {
    @Environment(Monitor.self) private var monitor
    @Environment(\.pulseTheme) private var theme

    var body: some View {
        let items = monitor.labelItems
        HStack(spacing: 4) {
            ForEach(LabelItem.allCases) { item in
                let on = items.contains(item)
                let locked = on && !items.canTurnOff(item)
                Button { monitor.toggleLabelItem(item) } label: {
                    Text(item.title).font(.system(size: 10, weight: .semibold, design: .rounded))
                        .foregroundStyle(on ? Neon.cyan : theme.dim)
                        .frame(maxWidth: .infinity).padding(.vertical, 4)
                        .background(on ? Neon.cyan.opacity(0.16) : Color.primary.opacity(0.06), in: Capsule())
                        .overlay(Capsule().strokeBorder(on ? Neon.cyan.opacity(0.35) : .clear, lineWidth: 1))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .disabled(locked)
                .help(locked ? t(.labelKeepOne) : tf(on ? .labelHide : .labelShow, ["value": item.spoken]))
                .accessibilityLabel(tf(.labelShows, ["value": item.spoken]))
                .accessibilityValue(t(on ? .commonOn : .commonOff))
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }
}
