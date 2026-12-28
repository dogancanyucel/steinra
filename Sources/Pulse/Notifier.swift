import Foundation
import Observation
import PulseCore
import PulseText
import UserNotifications

/// Local notifications for the M5 alerts and the weekly report. Nothing leaves the Mac: UserNotifications delivers on
/// this machine only. One permission prompt, the first time Pulse runs with alerts (PLAN.md M5).
@MainActor @Observable
final class Notifier: NSObject, UNUserNotificationCenterDelegate {
    enum Permission { case unknown, allowed, denied, notAsked }
    private(set) var permission: Permission = .unknown

    /// UNUserNotificationCenter needs a bundle; `swift run` has none and would crash on `.current()`.
    private var center: UNUserNotificationCenter? { Bundle.main.bundleIdentifier == nil ? nil : .current() }

    /// System Settings › Notifications, where a "Don't Allow" is undone: macOS asks only once.
    static let settingsURL = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension")

    /// True once this run has shown macOS's prompt (or asked after the answer was given, which shows nothing): until
    /// then "not asked" is not "waiting for your answer".
    private(set) var asked = false

    /// `ask` is false on the first run, whose alerts step asks with a word of why (T61, `FirstRun`).
    func start(ask: Bool) {
        guard let center else { return }
        center.delegate = self
        Task {
            if ask { await self.ask() } else { await refresh() }
        }
    }

    /// Asks only while undetermined; afterwards it returns the owner's answer without a prompt.
    func ask() async {
        guard let center else { return }
        asked = true
        _ = try? await center.requestAuthorization(options: [.alert, .sound])
        await refresh()
    }

    func refresh() async {
        guard let center else { return }
        let s = await center.notificationSettings()
        permission = switch s.authorizationStatus {
        case .authorized, .provisional, .ephemeral: .allowed
        case .denied: .denied
        case .notDetermined: .notAsked
        @unknown default: .unknown
        }
    }

    /// `section`: where a click on the notification takes the owner.
    func deliver(_ alert: Alert, section: PulseSection) {
        guard let center else { return }
        let content = UNMutableNotificationContent()
        content.title = alert.titleText
        content.body = alert.bodyText
        content.sound = .default
        content.userInfo = ["section": section.rawValue]
        content.threadIdentifier = alert.kind.rawValue
        center.add(UNNotificationRequest(identifier: alert.id, content: content, trigger: nil))
    }

    func deliverReport(week: String) {
        guard let center else { return }
        let content = UNMutableNotificationContent()
        content.title = tf(.notifyReportTitle, ["week": week])
        content.body = tf(.notifyReportBody, ["app": ThisApp.name])
        content.userInfo = ["section": PulseSection.report.rawValue]
        center.add(UNNotificationRequest(identifier: "report-" + week, content: content, trigger: nil))
    }

    /// T333: a job of the gate's has ended, and he wants to be told. Silent: the sound at a job's end is a choice of its own (`JobBell`).
    func deliverJobEnd(_ run: JobRun) {
        guard let center else { return }
        let words = JobMessage.words(run), content = UNMutableNotificationContent()
        content.title = words.title
        content.body = words.body
        content.userInfo = ["section": PulseSection.jobs.rawValue]
        content.threadIdentifier = JobMessage.key
        center.add(UNNotificationRequest(identifier: "job-\(run.ended.timeIntervalSince1970)-\(run.name)", content: content, trigger: nil))
    }

    /// T204: Steinra was updated, or an update waits. Silent: nothing is asked of him at once.
    func deliverUpdate(title: String, body: String) {
        guard let center else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.userInfo = ["section": PulseSection.settings.rawValue]
        center.add(UNNotificationRequest(identifier: "update", content: content, trigger: nil))
    }

    // Banners show even while Pulse's window is in front — an alert is the point, not a nuisance to hide.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async
        -> UNNotificationPresentationOptions { [.banner, .list, .sound] }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let raw = response.notification.request.content.userInfo["section"] as? String
        await MainActor.run {
            if let raw, let s = PulseSection(rawValue: raw) { MainWindowOpener.show(s) }
        }
    }
}
