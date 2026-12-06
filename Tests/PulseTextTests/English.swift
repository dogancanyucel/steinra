import Foundation
@testable import PulseText

/// Tests that read words read them in English from the repository's catalogs, whatever the Mac's language — a Turkish
/// Mac would otherwise turn every expected sentence into a failure once Turkish is offered (Cairn 2026-11-07: 15 of
/// 663 failed in a Turkish process).
enum English {
    static func use() {
        Strings.directory = LanguageListTests.repo.appendingPathComponent("Resources/Strings")
        Language.choice = .en
    }
}
