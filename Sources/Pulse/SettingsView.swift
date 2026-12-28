import SwiftUI
import PulseCore
import PulseProbes
import PulseText

/// Settings as a page of the main window (T60, owner 2026-11-21: "the gear should not be a separate window, it should
/// be inside the app"): the gear at the bottom of the sidebar, the menu bar preview's gear and ⌘, all open it here,
/// never a window of its own. Each group sits in a card, as on the other pages.
struct SettingsView: View {
    @AppStorage(PulseTheme.storageKey) private var theme = PulseTheme.graphite
    /// T30: the conductor; off, it undoes what it did on its next look (within 5 s).
    @AppStorage(WorkControl.conductorKey) private var conductorOn = true
    @AppStorage(JobSound.key) private var jobSound = JobSound.standard
    @AppStorage(JobMessage.key) private var jobMessage = JobMessage.standard
    @Environment(Monitor.self) private var monitor
    @Environment(\.pulseTheme) private var look

    var body: some View {
        PageScroll {
            VStack(alignment: .leading, spacing: 18) {
                Text(PulseSection.settings.title).font(.system(size: 26, weight: .bold, design: .rounded))
                    .foregroundStyle(look.text)
                NeonCard {
                    VStack(alignment: .leading, spacing: 8) {
                        Picker(t(.settingsAppearance), selection: $theme) {
                            ForEach(PulseTheme.allCases) { Text($0.title).tag($0) }
                        }
                        .pickerStyle(.radioGroup)
                        note(tf(.settingsThemeNote, ["app": ThisApp.name]))
                    }
                }
                NeonCard { OpenAtLoginRow() }
                UpdatesCard()
                NeonCard { LanguagePicker() }
                NeonCard {
                    // T26: the same chips as the menu bar preview, with the label as it is drawn right now.
                    LabeledContent(t(.settingsMenuBar)) {
                        VStack(alignment: .leading, spacing: 8) {
                            LabelChoiceRow().frame(width: 260)
                            Image(nsImage: MenuBarLabel.render(monitor.menuLabel))
                                .accessibilityLabel(tf(.settingsMenuBarNow, ["label": monitor.menuLabel.spoken]))
                            note(t(.settingsMenuBarNote))
                        }
                    }
                }
                NeonCard {
                    VStack(alignment: .leading, spacing: 8) {
                        Toggle(t(.settingsConductorHeat), isOn: $conductorOn)
                        note(sentencesText([tf(.settingsConductorNote, ["app": ThisApp.name]),
                                            tf(.settingsConductorHeatNote, ["hot": Format.celsius(Heat.hotAt),
                                                                            "cool": Format.celsius(Heat.coolBelow)])]))
                    }
                }
                NeonCard {
                    VStack(alignment: .leading, spacing: 8) {
                        Picker(t(.settingsJobSound), selection: $jobSound) {
                            ForEach(JobSound.allCases, id: \.self) { Text($0.title).tag($0) }
                        }
                        .fixedSize()
                        note(t(.settingsJobSoundNote))
                        Picker(t(.settingsJobMessage), selection: $jobMessage) {
                            ForEach(JobMessage.allCases, id: \.self) { Text($0.title).tag($0) }
                        }
                        .fixedSize()
                        .padding(.top, 6)
                        note(t(.settingsJobMessageNote))
                        // Chosen while macOS shows none of Steinra's: it would stay silent and look broken.
                        if jobMessage != .off, monitor.notifier.permission == .denied {
                            HStack(spacing: 10) {
                                Label(tf(.notifyOffTitle, ["app": ThisApp.name]), systemImage: "bell.slash").foregroundStyle(Neon.amber)
                                PillButton(title: t(.commonOpenSettings)) {
                                    if let url = Notifier.settingsURL { NSWorkspace.shared.open(url) }
                                }
                            }
                        }
                    }
                }
                // macOS asks him only once, and only then is there an answer to show.
                .onChange(of: jobMessage) { if jobMessage != .off { Task { await monitor.notifier.ask() } } }
                .task { await monitor.notifier.refresh() }
                // The sound itself, so that he knows it when it comes.
                .onChange(of: jobSound) {
                    if jobSound != .off { JobBell.ring() }
                    WorkControl.shared.listen()
                }
            }
            // A form reads best narrow: the cards stop at 640 pt on a wide window instead of stretching their notes.
            .frame(maxWidth: 640, alignment: .leading)
            .padding(24)
            // Left-aligned like every other page; without this the 640 pt column sat centred in a wide window.
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        // The menu bar label's picture above follows every sample, as the preview's does (2 s pace, DECISIONS T56).
        .showsReadings()
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.system(size: 11)).foregroundStyle(look.dim).fixedSize(horizontal: false, vertical: true)
    }
}

/// Steinra opening when the owner logs in (owner, 2026-11-28). The switch shows what macOS holds, read when the page
/// opens and after every flip — never a stored copy, so a change made in System Settings is not contradicted here.
private struct OpenAtLoginRow: View {
    @Environment(\.pulseTheme) private var look
    @State private var state = OpenAtLogin.State.off
    @State private var refused = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle(tf(.settingsOpenAtLogin, ["app": ThisApp.name]), isOn: Binding(
                get: { state == .on },
                set: { on in
                    let result = OpenAtLogin.set(on)
                    state = result.state
                    refused = !result.accepted
                }))
            Text(noteText).font(.system(size: 11)).foregroundStyle(look.dim).fixedSize(horizontal: false, vertical: true)
            if state == .waitingForApproval || refused {
                Button(t(.loginOpenLoginItems)) { LoginItems.openSystemSettings() }
            }
        }
        .onAppear { state = OpenAtLogin.current }
        // Back from System Settings, where the owner may have allowed or removed it.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            let now = OpenAtLogin.current
            // Settled there: what macOS refused here no longer says how things are.
            if now != state { refused = false }
            state = now
        }
    }

    private var noteText: String {
        if refused { return t(.settingsOpenAtLoginRefused) }
        if state == .waitingForApproval { return tf(.settingsOpenAtLoginWaiting, ["app": ThisApp.name]) }
        return tf(.settingsOpenAtLoginNote, ["app": ThisApp.name])
    }
}
