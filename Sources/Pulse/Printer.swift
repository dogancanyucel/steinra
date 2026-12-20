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
                let m = SSDProbe.measure(fullDiskAccess: access == true)
                return SSDWords.printout(volume: v, sections: SSDRules.sections(volume: v, measure: m, home: NSHomeDirectory()),
                                         measure: m, access: access)
            }.value
            guard let text else { return 1 }
            print(text)
            return 0
        }
        // `--trash-pip-selftest`: one real removal through the same scan and `DiskProbe.remove` the "Move to Trash" button calls,
        // on the pip cache only (Trash, reversible, re-downloaded when needed). The agent cannot click inside Pulse; the owner
        // asked it to try the cleanup (2026-11-14, "sen dene"). pip alone, so a stray argument can never reach a category that
        // costs downloads or deletes for good. Every pip row, ticked or not: since T73 a pip cache used in the last 14 days comes
        // unticked, and this test is of the removal path, not of the default ticks.
        let out = await Task.detached {
            let items = DiskProbe.scan(.pip).items
            return (items.count, DiskProbe.remove(items))
        }.value
        print("pip items: \(out.0), removed: \(out.1.done.count), failed: \(out.1.failed), to the Trash: \(Format.diskBytes(out.1.movedToTrash))")
        return out.1.failed.isEmpty ? 0 : 1
    }
}
