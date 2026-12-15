import Foundation
import Testing
@testable import PulseCore

/// T137: which folders the owner may add to Clean up disk, and which paths of them may go.
@Suite struct OwnFoldersTests {
    let home = "/Users/me"

    private func why(_ path: String, real: String? = nil, saved: [String] = [], project: Set<String> = []) -> OwnFolderRefusal? {
        OwnFolders.refusal(path, home: home, real: real ?? path, saved: saved, holdsProject: { project.contains($0) })
    }

    @Test func plainFoldersOfTheOwnerAndOfAnExternalDiskMayBeAdded() {
        for p in ["/Users/me/Downloads", "/Users/me/Documents/Old renders", "/Users/me/Movies/exports",
                  "/Users/me/.cache/pre-commit", "/Volumes/Ext/cache", "/Users/me/Desktop/screenshots"] {
            #expect(why(p) == nil, "\(p)")
        }
    }

    @Test func eachRefusalHasItsCase() {
        let cases: [(String, OwnFolderRefusal)] = [
            ("relative/path", .notAFolder), ("/Users/me/a//b", .notAFolder), ("/Users/me/x/../Library", .notAFolder),
            ("/Users/me/Downloads/", .notAFolder),
            ("/Applications", .systemPlace), ("/System/Library", .systemPlace), ("/Library/Caches", .systemPlace),
            ("/usr/local", .systemPlace), ("/Users/Shared/Epic Games", .systemPlace), ("/Users/me/Applications", .systemPlace),
            ("/", .tooWide), ("/Users/me", .tooWide), ("/Users", .tooWide), ("/Volumes/Ext", .tooWide),
            ("/Users/me/Library", .library), ("/Users/me/Library/Application Support/Foo", .library),
            ("/Users/me/.ssh", .privateSettings), ("/Users/me/.Trash", .privateSettings), ("/Users/me/.claude/projects", .privateSettings),
            ("/Users/me/Desktop/Projects", .project), ("/Users/me/Desktop/Projects/Steinra/build", .project),
            ("/Users/me/Documents", .personal), ("/Users/me/Desktop", .personal), ("/Users/me/Pictures", .personal),
            ("/Users/me/Pictures/Photos Library.photoslibrary/originals", .personal),
            ("/Users/me/.cache", .alreadyOffered), ("/Users/me/.gradle/caches", .alreadyOffered),
            ("/Users/me/.gradle/caches/8.9", .alreadyOffered), ("/Users/me/.npm", .alreadyOffered),
        ]
        for (path, expected) in cases { #expect(why(path) == expected, "\(path)") }
        #expect(why("/Users/me/Downloads", saved: ["/Users/me/Downloads"]) == .alreadyAdded)
        #expect(why("/Users/me/Code", project: ["/Users/me/Code"]) == .project)
        // Every refusal is reachable, so each of its sentences can be shown.
        let reached = Set(cases.map(\.1).map { "\($0)" } + ["alreadyAdded"])
        #expect(reached == Set(OwnFolderRefusal.allCases.map { "\($0)" }))
    }

    @Test func theRealPathPassesTheSameRules() {
        // A link in Downloads pointing into the system, and the boot disk reached through /Volumes.
        #expect(why("/Users/me/Downloads/sys", real: "/System/Library") == .systemPlace)
        #expect(why("/Volumes/Macintosh HD/Users", real: "/Users") == .tooWide)
        #expect(why("/Volumes/Macintosh HD/Users/me/Downloads", real: "/Users/me/Downloads") == nil)
        #expect(why("/Users/me/Downloads/proj", real: "/Users/me/Desktop/Projects/Steinra") == .project)
        // A project found on the disk only through the resolved path.
        #expect(why("/Users/me/Downloads/link", real: "/Users/me/Code", project: ["/Users/me/Code"]) == .project)
    }

    @Test func onlyAChildOfAFolderStillListedAndStillAllowedMayGo() {
        let saved = ["/Users/me/Downloads"]
        func ok(_ p: String, saved: [String] = saved, project: Bool = false) -> Bool {
            OwnFolders.isRemovable(p, saved: saved, home: home, resolve: { $0 }, holdsProject: { _ in project })
        }
        #expect(ok("/Users/me/Downloads/big.zip"))
        #expect(!ok("/Users/me/Downloads/sub/big.zip"))           // a grandchild: only whole children go
        #expect(!ok("/Users/me/Downloads"))                       // the folder itself stays
        #expect(!ok("/Users/me/Downloads/big.zip", saved: []))    // taken off the list since the scan
        #expect(!ok("/Users/me/Downloads/big.zip", project: true)) // became a project since it was added
        #expect(!ok("/Users/me/Downloads/../Library"))
        #expect(!ok("/Users/me/Library/x", saved: ["/Users/me/Library"])) // a list written by hand is checked again
    }

    @Test func addingKeepsTheOrderAndSaysWhyNot() throws {
        let none: (String) -> Bool = { _ in false }
        #expect(try OwnFolders.adding("/Users/me/b", to: ["/Users/me/a"], home: home, real: "/Users/me/b", holdsProject: none).get()
                == ["/Users/me/a", "/Users/me/b"])
        let refused = OwnFolders.adding("/Users/me/Library", to: [], home: home, real: "/Users/me/Library", holdsProject: none)
        #expect(refused == .failure(OwnFolders.RefusedFolder(path: "/Users/me/Library", why: .library)))
    }

    @Test func aScanNeverTicksTheOwnersFolders() {
        let now = Date()
        #expect(!DiskUseRules.ticked(.ownFolders, DiskUse(.used(now.addingTimeInterval(-400 * 86_400)), now: now)))
    }
}
