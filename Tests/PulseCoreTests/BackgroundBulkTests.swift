import Foundation
import Testing
@testable import PulseCore

/// T76: remove many background items at once — what can be ticked, what Tick all reaches, and one password prompt.
@Suite struct BackgroundBulkTests {
    func item(_ label: String, _ domain: LaunchDomain, folder: String = "/Library/LaunchAgents") -> LaunchItem {
        LaunchItem(plist: ["Label": label], path: "\(folder)/\(label).plist", domain: domain)
    }

    @Test func onlyRowsThatOfferRemoveCanBeTicked() {
        #expect(BackgroundBulk.isTickable(item("com.google.keystone.agent", .userAgent), disabled: false))
        #expect(BackgroundBulk.isTickable(item("com.docker.vmnetd", .globalDaemon), disabled: nil))
        #expect(!BackgroundBulk.isTickable(item("com.apple.photoanalysisd", .appleAgent), disabled: false), "Apple's: no Remove")
        #expect(!BackgroundBulk.isTickable(item("com.apple.WindowServer", .appleDaemon), disabled: false), "protected")
        #expect(!BackgroundBulk.isTickable(item("com.evil\"; rm -rf /", .userAgent), disabled: false), "an unsafe label")
    }

    @Test func tickAllReachesOnlyTheTickableRowsShownAndARefreshDropsWhatLeft() {
        let google = item("com.google.keystone.agent", .userAgent), docker = item("com.docker.vmnetd", .globalDaemon)
        let apple = item("com.apple.photoanalysisd", .appleAgent)
        let shown: [(item: LaunchItem, disabled: Bool?)] = [(google, false), (apple, false)]
        #expect(BackgroundBulk.tickAll(shown: shown) == [google.id], "the hidden docker row and Apple's stay unticked")
        let ticked: Set<String> = [google.id, docker.id, "/gone.plist"]
        #expect(BackgroundBulk.ticks(ticked, after: [(google, false), (docker, nil), (apple, false)]) == [google.id, docker.id])
    }

    @Test func itemsUnderLibraryShareOnePasswordPromptAndAnUnsafeLabelNeverRuns() {
        let a = item("com.docker.vmnetd", .globalDaemon, folder: "/Library/LaunchDaemons")
        let b = item("com.microsoft.update.agent", .globalAgent)
        var bad = item("com.ok.label", .globalAgent)
        bad.label = "x; rm -rf ~"
        let (command, refused) = BackgroundBulk.adminCommand([a, bad, b], uid: 501,
                                                             destinations: ["/Users/x/.Trash/a 1", "/Users/x/.Trash/bad 1", "/Users/x/.Trash/b 1"])
        #expect(refused == [bad])
        #expect(command == "'/bin/launchctl' 'bootout' 'system/com.docker.vmnetd' ; /bin/mv -n -h '/Library/LaunchDaemons/com.docker.vmnetd.plist' '/Users/x/.Trash/a 1'"
                + " ; '/bin/launchctl' 'bootout' 'gui/501/com.microsoft.update.agent' ; /bin/mv -n -h '/Library/LaunchAgents/com.microsoft.update.agent.plist' '/Users/x/.Trash/b 1'",
                "each item's own Trash name; one failed bootout does not stop the rest")
        #expect(BackgroundBulk.adminCommand([bad], uid: 501, destinations: ["/t"]).command == nil)
    }
}
