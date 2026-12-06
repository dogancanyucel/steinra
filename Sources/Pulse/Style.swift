import SwiftUI
import PulseCore
import PulseText

/// Display names of the system states (their colours are `PressureLevel.neon` in Design.swift; the pressure's own name
/// is `PressureLevel.label` in PulseText, which the widget's words read too).
extension ProcessInfo.ThermalState {
    var label: String {
        switch self {
        case .nominal: t(.thermalNominal)
        case .fair: t(.thermalFair)
        case .serious: t(.thermalSerious)
        case .critical: t(.thermalCritical)
        @unknown default: t(.pressureUnknown)
        }
    }
}

extension AppGroup {
    var symbol: String {
        switch self {
        case .browsers: "globe"
        case .electron: "atom"
        case .claude: "sparkles"
        case .pythonAI: "cpu"
        case .blenderUnreal: "cube"
        case .xcode: "hammer"
        case .apps: "app"
        case .system: "gearshape"
        }
    }

    /// History's stacked group chart (T41): one system colour per group, so eight stacks stay apart in both themes.
    /// Colour is never the only sign — the rows under the chart name each group beside its swatch and symbol.
    /// System is grey: it is macOS's own share, the part the owner cannot close.
    var chartColor: Color {
        switch self {
        case .browsers: .blue
        case .electron: .purple
        case .claude: .orange
        case .pythonAI: .yellow
        case .blenderUnreal: .pink
        case .xcode: .teal
        case .apps: .green
        case .system: .gray
        }
    }
}
