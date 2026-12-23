import Foundation
import PulseCore
import PulseProbes
import PulseText

/// The runs that print an answer and quit (`LaunchRole.printer`), for a terminal or the agent.
@MainActor enum Printer {
    /// The exit status.
    static func run(_ arguments: [String]) async -> Int32 {
        // The week's report as text - read-only.
        if arguments.contains("--print-report") {
            let m = Monitor(), r = await m.makeReport()  // never started: no sampler, no gate
            print(r.markdown(ticked: await m.store.ticked(WeeklyReport.weekID(r.to))))
            return 0
        }
        // The whole-SSD view (T138) measured and printed as text - read-only, so the agent can read every row's number before
        // it looks at the page. An unread volume prints nothing and returns 1: the exit status is the agent's answer.
        if arguments.contains("--print-ssd") {
            let text = await Task.detached { () -> String? in
                guard let v = SSDProbe.volume() else { return nil }
                let access = SSDProbe.fullDiskAccess()
                let m = SSDProbe.measure(fullDiskAccess: access == true, granted: SSDProbe.grantedFolders())
                return SSDWords.printout(volume: v, sections: SSDRules.sections(volume: v, measure: m, home: NSHomeDirectory()),
                                         measure: m, access: access)
            }.value
            guard let text else { return 1 }
            print(text)
            return 0
        }
        return 64
    }
}
