// The notification when a job of the gate's has ended, by his choice in Settings (T339, the Mac's T333; owner, 2026-12-27: told of every end without a word of what had ended). Which end is told, and in
// which words, is `JobMessage`, shared with the Mac; Windows shows it as a toast without a sound: that is a choice of its own (JobBell.swift). A click opens My jobs.
import PulseCore
import PulseText
import PulseWinProbes
import WinSDK

/// `--fit-check` alone sets it.
nonisolated(unsafe) var forcedJobMessage: JobMessage?
/// His choice in Settings.
var jobMessage: JobMessage { forcedJobMessage ?? Settings.read(JobMessage.key).flatMap(JobMessage.init) ?? .standard }

/// The gate's jobs that have ended by themselves since the last look; none that he stopped (`GateBook.endedByHim`).
func tellJobEnds(_ ended: [JobRun]) {
    guard !ended.isEmpty else { return }
    for run in jobMessage.wanted(ended) {
        let words = JobMessage.words(run)
        showToast(title: words.title, body: words.body, page: .jobs, isSilent: true)
    }
}

func pickJobMessage(_ index: Int) {
    let choices = JobMessage.allCases
    guard choices.indices.contains(index) else { return }
    Settings.write(JobMessage.key, choices[index].rawValue)
    readNotificationSetting()
    if let mainWindow { InvalidateRect(mainWindow, nil, false) }
}

/// The card, and under it, while Windows shows none of Steinra's toasts, that it does not and the way to change that: chosen so, it would stay silent and look broken.
func drawJobMessageCard(_ p: Painter, x: Double, y: Double, w: Double, parts: inout [Drawn]) -> Double {
    let bottom = drawChoiceCard(p, x: x, y: y, w: w, title: t(.settingsJobMessage), names: JobMessage.allCases.map(\.title), picked: JobMessage.allCases.firstIndex(of: jobMessage),
                                note: t(.settingsJobMessageNote), parts: &parts) { .jobMessage($0) }
    guard jobMessage != .off, WinToast.showsOffCard(setting: reportNotifySetting) else { return bottom }
    return drawNotificationsOff(p, x: x, y: bottom + 14, w: w, body: nil, parts: &parts)
}
