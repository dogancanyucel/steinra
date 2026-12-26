import Foundation
import PulseCore
#if canImport(PulseProbes)
import PulseProbes
#endif

/// Why a step failed, and what the list pages say after an action — written from the probes' facts (T20).
extension Refusal {
    public var text: String {
        switch self {
        case .gone: t(.refusalGone)
        // Windows' pages name Windows: "macOS refused (error 5)" showed under Open at login, Uninstall apps and Clean
        // up disk on the laptop (2026-11-28).
        case .notPermitted: tf(Refusal.onWindows ? .refusalNotPermittedWindows : .refusalNotPermitted, ["app": ThisApp.name])
        case .diskFull: t(.refusalDiskFull)
        case .readOnly: t(.refusalReadOnly)
        case .systemCode(let code): tf(Refusal.onWindows ? .refusalSystemCodeWindows : .refusalSystemCode, ["code": Refusal.codeText(code)])
        case .couldNotStart(let tool): tf(.refusalCouldNotStart, ["app": ThisApp.name, "tool": tool])
        case .timedOut(let tool, let s):
            tf(.refusalTimedOut, ["tool": tool, "time": Format.duration(Double(s)), "app": ThisApp.name])
        case .outputUnread(let tool): tf(.refusalOutputUnread, ["tool": tool])
        case .exitedSilently(let tool, let code): tf(.refusalExitedSilently, ["tool": tool, "code": Refusal.codeText(Int(code))])
        case .toolSaid(let said): said
        case .cancelled: t(.refusalCancelled)
        // On Windows a piece Steinra's own checks refuse (T96, T83) read launchd's sentence until 2026-12-05.
        case .unsafeLabel: Refusal.onWindows ? tf(.refusalUnsafeWindows, ["app": ThisApp.name]) : t(.refusalUnsafeLabel)
        case .fileStillInPlace(let path): tf(.refusalFileStillInPlace, ["path": path])
        case .protectedApp(let name): tf(.refusalProtectedApp, ["name": name, "app": ThisApp.name])
        case .appRunning(let name): tf(.refusalAppRunning, ["name": name])
        case .processesUnread: t(Refusal.onWindows ? .refusalProcessesUnreadWindows : .refusalProcessesUnread)
        case .adminPartNotDone(let why): tf(.refusalAdminPart, ["reason": why.text])
        case .automationNotAllowed: tf(.refusalAutomation, ["app": ThisApp.name])
        case .systemEventsWaiting(let why): tf(.refusalSystemEventsWaiting, ["reason": why.text, "app": ThisApp.name])
        // A restart clears both: the deletes run and the program holding a file is gone; so it is named first.
        case .held(let hold) where hold.restartDeletes > 0: t(.unHeldRestartWindows)
        case .held(let hold) where hold.openUnread: t(.lfOpenUnreadWindows)
        case .held(let hold): tf(.unHeldOpenWindows, ["programs": hold.openIn.joined(separator: ", ")])
        case .stillInstalled(let name): tf(.lfVendor, ["app": name])
        case .recycleBinFull(let room): tf(.binNoRoomWindows, ["room": Format.diskBytes(room)])
        }
    }
}

extension Refusal {
    /// An error number as Windows' own pages write it and a search finds it: "0x80073CFA", a plain one as it is. The same number comes as a negative one
    /// too, by the call it is from: "error -2147024891" is on no page of Windows' (T223).
    static func codeText(_ code: Int, onWindows: Bool = onWindows) -> String {
        guard onWindows, let bits = UInt32(exactly: code) ?? Int32(exactly: code).map({ UInt32(bitPattern: $0) }), bits > 0x7FFF_FFFF else { return String(code) }
        return "0x" + String(bits, radix: 16, uppercase: true)  // not words: a number's form
    }

    /// Which system's name a refusal carries: the build's own.
    static var onWindows: Bool { HostSystem.current == .windows }
}

/// What the owner reads when a step fails — a short reason in plain words, never an exception's own text (user-level
/// rule; change scan T14). Written to follow "<what> failed: " or "Not saved: ".
public enum PlainError {
    public static func text(_ error: Error) -> String { Refusal(error).text }
}

extension QuitOffers.News {
    public var text: String {
        switch self {
        case .asking(let app): tf(.quitAsking, ["app": app])
        case .quit(let app): tf(.quitDone, ["app": app])
        case .stillOpen(let app): tf(.quitStillOpen, ["app": app])
        case .cameBack(let app): tf(.quitCameBack, ["app": app])
        case .mayRunAJob(let app): factLine([app, t(.noteMayRunAJob)])
        }
    }
}

#if canImport(PulseProbes)
// LoginItems reads launchd and the Login Items list (PulseProbes, macOS only); PulseText builds on Windows without it (T51).
extension LoginItems.Page.News {
    public var text: String {
        switch self {
        case .quit(let news): news.text
        case .removed(let app): tf(.loginRemoved, ["app": app])
        case .disabled(let label): tf(.loginDisabled, ["label": label])
        case .failed(let why): why.text
        }
    }
}

extension SimulatorProbe.Answer {
    /// Why the simulator he wanted closed stands open still; nil when it is closed.
    public func refusal(of c: Candidate) -> String? {
        switch self {
        case .closed: nil
        case .atWork: factLine([c.title, t(.noteSimulatorAtWork)])
        case .refused(let why): factLine([c.title, why.text])
        }
    }
}
#endif

extension Candidate {
    /// The app's name, or a background service's words: "Media analysis (restarts by itself)".
    public var title: String {
        servicePID == nil ? name : tf(.serviceRestarts, ["name": SafeServices.title(name)])
    }
    /// Why it stays open though he said yes: a job of his has begun in it since he was asked.
    public var jobBegan: String { QuitOffers.News.mayRunAJob(title).text }
    /// What his yes to several at once came to: those asked to quit, then a line for each that stays open.
    public static func quitNews(_ asked: [Candidate], stay: [Candidate]) -> String {
        let went = asked.isEmpty ? [] : [tf(.panelAskedToQuit, ["count": numberText(asked.count), "size": Format.bytes(asked.reduce(0) { $0 + $1.bytes })])]
        return (went + stay.map(\.jobBegan)).joined(separator: "\n")
    }
    /// What his yes to several at once does: an app asks him to save, a simulator does not.
    public static func quitBody(_ all: [Candidate]) -> String {
        ([t(.jobsQuitBody)] + all.filter { $0.simulator != nil }.map { labelledText($0.title, t(.simulatorCloseBody)) }).joined(separator: "\n")
    }
    /// What his yes to "Quit …?" does.
    /// - note: the row's, where it has one.
    public func quitBody(note: RunningEntry.Note? = nil) -> String {
        t(note == .buildHelper ? .noteBuildHelper : simulator != nil ? .simulatorCloseBody : servicePID != nil ? .jobsServiceRestarts : .jobsQuitBody)
    }
}

extension SafeServices {
    /// A background service's name in words, by its executable; the executable itself when it has none.
    public static func title(_ exe: String) -> String {
        switch exe {
        case "Spotlight": t(.serviceSpotlight)
        case "corespotlightd": t(.serviceSpotlightIndex)
        case "mdworker_shared": t(.serviceSpotlightIndexer)
        case "mediaanalysisd": t(.serviceMediaAnalysis)
        case "photoanalysisd": t(.servicePhotoAnalysis)
        case "siriactionsd": t(.serviceSiriActions)
        case "siriknowledged": t(.serviceSiriKnowledge)
        case "knowledge-agent": t(.serviceKnowledgeAgent)
        case "suggestd": t(.serviceSuggestions)
        default: exe
        }
    }
}

extension RunningEntry {
    /// The line's name in words: an app's own name, "Claude Code — sessions: 2", a service's words, the kernel's.
    public var title: String {
        switch name {
        case .plain(let n): appName(n)
        case .claudeCode(let count): tf(.runningClaudeCode, ["count": numberText(count)])
        case .service(let exe): tf(.serviceRestarts, ["name": SafeServices.title(exe)])
        case .kernelAndRoot: t(.groupKernelAndRoot)
        }
    }
}

extension RunningEntry.Note {
    public var text: String {
        switch self {
        case .endsClaudeSessions: t(.noteEndsClaudeSessions)
        case .keptRunning: t(.noteKeptRunning)
        case .partOfMacOS: t(.notePartOfMacOS)
        case .mayRunAJob: t(.noteMayRunAJob)
        case .claudeSessions: t(.noteClaudeSessions)
        case .macOSRestartsIt: t(.noteMacOSRestartsIt)
        case .toolOrJob: t(.noteToolOrJob)
        case .buildHelper: t(.noteBuildHelper)
        case .rootOnly: t(.noteRootOnly)
        case .simulator(.atWork): t(.noteSimulatorAtWork)
        case .simulator(.open(let app, _)): tf(.noteSimulatorOpen, ["app": app])
        case .simulator(.empty): t(.noteSimulatorEmpty)
        }
    }
}

/// The Windows notes (T51): the Mac's words where the fact is the same, Windows' own where it differs.
extension WinFreeUp.Note {
    public var text: String {
        switch self {
        case .suggested: t(.noteSuggested)
        case .keptRunning: t(.noteKeptRunning)
        case .endsClaudeSessions: t(.noteEndsClaudeSessions)
        case .partOfWindows: t(.notePartOfWindows)
        case .noWindow: t(.noteNoWindow)
        case .mayRunAJob: t(.noteMayRunAJobWindows)
        }
    }
}
