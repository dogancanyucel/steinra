import AppKit
import SwiftUI
import PulseCore
import PulseText

/// Steinra's own updates in Settings (T204): his switch, what the last look found and when that was. Not there in a copy that
/// never updates itself (`SelfUpdater.place`).
struct UpdatesCard: View {
    @AppStorage(SelfUpdater.key) private var on = true
    @Environment(\.pulseTheme) private var look
    private var updater: SelfUpdater { .shared }

    var body: some View {
        if let place = updater.place {
            NeonCard {
                VStack(alignment: .leading, spacing: 8) {
                    if place == .developmentBuild {
                        note(t(.updateOwnBuild))
                    } else {
                        Toggle(tf(.updateItself, ["app": ThisApp.name]), isOn: $on)
                            .onChange(of: on) { updater.switched(on: on) }
                        note(tf(.updateItselfNote, ["app": ThisApp.name]))
                        if let line = UpdateWords.line(doing: updater.doing, record: updater.record, notInstalled: updater.notInstalled, diskFull: updater.diskFull) {
                            Text(line).font(.system(size: 12)).foregroundStyle(look.text).fixedSize(horizontal: false, vertical: true)
                        }
                        HStack(spacing: 10) {
                            if updater.doing != nil { ProgressView().controlSize(.small) } else { button }
                            if let checked = UpdateWords.checked(updater.record) { note(checked) }
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder private var button: some View {
        switch UpdateWords.button(record: updater.record) {
        case .install: Button(t(.updateInstallNow)) { updater.installNow() }.disabled(!updater.mayInstall)
        case .page: Button(t(.updatePage)) { if let url = URL(string: ThisApp.releases) { NSWorkspace.shared.open(url) } }
        case .check: Button(t(.updCheck)) { updater.check() }
        }
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.system(size: 11)).foregroundStyle(look.dim).fixedSize(horizontal: false, vertical: true)
    }
}
