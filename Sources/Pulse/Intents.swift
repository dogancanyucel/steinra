import AppIntents
import Foundation
import PulseCore
import PulseWidgetData
import PulseText

// T48: Steinra's Shortcuts actions (DECISIONS 2026-11-21: read + open + pause). Shortcuts finds them through
// Contents/Resources/Metadata.appintents, which scripts/bundle.sh makes with Apple's `appintentsmetadataprocessor`
// from what the compiler extracted — SwiftPM does not run that step itself. The titles below are catalog keys:
// Shortcuts looks them up in the app's Localizable.strings (strings.py bundle writes one per language), so they follow
// the Mac's language; the answers are Steinra's own sentences in Steinra's language.
// Nothing here quits or deletes anything (the owner's rule): pausing is undone by "Resume all jobs".

/// What the actions reach inside the running app. Set once at launch, before any action can run.
@MainActor
enum IntentHub {
    static var monitor: Monitor?
}

/// The pages an action may open — the ones a shortcut is useful for.
enum SteinraPage: String, AppEnum {
    case overview, jobs, health, disk

    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "intentPageType")
    static let caseDisplayRepresentations: [SteinraPage: DisplayRepresentation] = [
        .overview: DisplayRepresentation(title: "sectionOverview"),
        .jobs: DisplayRepresentation(title: "sectionJobs"),
        .health: DisplayRepresentation(title: "sectionHealth"),
        .disk: DisplayRepresentation(title: "sectionDisk"),
    ]

    var section: PulseSection {
        switch self {
        case .overview: .overview
        case .jobs: .jobs
        case .health: .health
        case .disk: .disk
        }
    }
}

struct GetStatusIntent: AppIntent {
    static let title: LocalizedStringResource = "intentStatusTitle"
    static let description = IntentDescription("intentStatusDescription")

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        // Launched by Shortcuts, Steinra has not read the Mac yet: wait for its first reading and the gate's first look (one takes
        // well under a second), at most 3 s — after that the status says "—" and "not known yet" rather than a guess.
        var waited = 0
        while IntentHub.monitor?.sample == nil || GateKeeper.shared.state == nil, waited < 30 {
            try await Task.sleep(for: .milliseconds(100))
            waited += 1
        }
        // The jobs as they are now, as "Pause all jobs" reads them.
        if WorkControl.shared.readOlder(than: 10) { await WorkControl.shared.readAndObserve() }
        let m = IntentHub.monitor
        let text = WidgetWords.summary(WidgetFeed.shared.status(m?.sample, slow: m?.whySlow ?? .notKnown))
        return .result(value: text, dialog: IntentDialog(stringLiteral: text))
    }
}

struct OpenPageIntent: AppIntent {
    static let title: LocalizedStringResource = "intentOpenTitle"
    static let description = IntentDescription("intentOpenDescription")
    static let openAppWhenRun = true

    @Parameter(title: "intentPageType", default: .overview)
    var page: SteinraPage

    @MainActor
    func perform() async throws -> some IntentResult {
        MainWindowOpener.show(page.section)
        return .result()
    }
}

struct PauseAllIntent: AppIntent {
    static let title: LocalizedStringResource = "intentPauseTitle"
    static let description = IntentDescription("intentPauseDescription")

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<Int> & ProvidesDialog {
        guard let count = await WorkControl.shared.pauseAll() else {
            return .result(value: 0, dialog: IntentDialog(stringLiteral: t(.refusalProcessesUnread)))
        }
        let text = count == 0 ? t(.intentNothingToPause) : tf(.intentPaused, ["count": numberText(count)])
        return .result(value: count, dialog: IntentDialog(stringLiteral: text))
    }
}

struct ResumeAllIntent: AppIntent {
    static let title: LocalizedStringResource = "intentResumeTitle"
    static let description = IntentDescription("intentResumeDescription")

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        WorkControl.shared.resumeAll()
        return .result(dialog: IntentDialog(stringLiteral: tf(.orderCleared, ["app": ThisApp.name])))
    }
}

/// Spotlight and Siri phrases; each must name the app (`.applicationName`). Their translations are in
/// AppShortcuts.strings (strings.py bundle), keyed by these English phrases.
struct SteinraShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: GetStatusIntent(), phrases: ["How is my Mac in \(.applicationName)"],  // not words: the English key of AppShortcuts.strings (phrase* in en.json)
                    shortTitle: "intentStatusTitle", systemImageName: "gauge.with.dots.needle.67percent")
        AppShortcut(intent: PauseAllIntent(), phrases: ["Pause all jobs in \(.applicationName)"],  // not words: the English key of AppShortcuts.strings (phrase* in en.json)
                    shortTitle: "intentPauseTitle", systemImageName: "pause.circle")
        AppShortcut(intent: ResumeAllIntent(), phrases: ["Resume all jobs in \(.applicationName)"],  // not words: the English key of AppShortcuts.strings (phrase* in en.json)
                    shortTitle: "intentResumeTitle", systemImageName: "play.circle")
        AppShortcut(intent: OpenPageIntent(), phrases: ["Open \(.applicationName)"],  // not words: the English key of AppShortcuts.strings (phrase* in en.json)
                    shortTitle: "intentOpenTitle", systemImageName: "macwindow")
    }
}
