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

    /// T196: Documents moved to an external disk, with a link left in the home folder, was taken whole when picked on the disk.
    @Test func aPersonalFolderMovedToAnotherDiskIsStillPersonal() {
        let moved = ["/Volumes/Ext/me/Documents"]
        func why(_ p: String) -> OwnFolderRefusal? {
            OwnFolders.refusal(p, home: home, real: p, saved: [], moved: moved, holdsProject: { _ in false })
        }
        #expect(why("/Volumes/Ext/me/Documents") == .personal && why("/Volumes/Ext/me") == .personal)
        #expect(why("/Volumes/Ext/me/Documents/Old renders") == nil && why("/Volumes/Ext/cache") == nil)
        #expect(!OwnFolders.isRemovable("/Volumes/Ext/me/Documents/a", saved: moved, home: home, moved: moved, resolve: { $0 },
                                        holdsProject: { _ in false }))
    }

    /// T206: a home folder on an external disk: everything in it passed for "a folder of that disk", its Library and keys too.
    @Test func aHomeFolderOnAnotherDiskKeepsItsRules() {
        let ext = "/Volumes/Ext/me"
        func why(_ p: String, home: String, realHome: String? = nil, real: String? = nil) -> OwnFolderRefusal? {
            OwnFolders.refusal(p, home: home, realHome: realHome, real: real ?? p, saved: [], holdsProject: { _ in false })
        }
        #expect(why(ext + "/Library", home: ext) == .library && why(ext + "/.ssh", home: ext) == .privateSettings && why(ext + "/Documents", home: ext) == .personal)
        #expect(why(ext, home: ext) == .tooWide && why(ext + "/Downloads", home: ext) == nil && why("/Volumes/Ext/cache", home: ext) == nil)
        // /Users/me is a link to it.
        #expect(why(ext, home: home, realHome: ext) == .tooWide && why(ext + "/Library", home: home, realHome: ext) == .library)
        #expect(why("/Users/me/Downloads", home: home, realHome: ext, real: ext + "/Downloads") == nil)
        #expect(!OwnFolders.isRemovable(ext + "/Library/x", saved: [ext + "/Library"], home: ext, resolve: { $0 }, holdsProject: { _ in false }))
    }

    /// A folder inside one that is listed, or around it, would be counted twice.
    @Test func aFolderInsideAListedOneIsNotAddedToo() {
        #expect(why("/Users/me/Downloads/old", saved: ["/Users/me/Downloads"]) == .alreadyOffered)
        #expect(why("/Users/me/Movies/exports", saved: ["/Users/me/Movies/exports/2025"]) == .alreadyOffered)
        #expect(why("/Users/me/Downloads2", saved: ["/Users/me/Downloads"]) == nil)
    }

    /// T242: a link stood on the list beside the folder it leads to, and both were counted.
    @Test func aLinkAndWhereItLeadsAreOneFolder() {
        let real = "/Volumes/Ext/cache", link = "/Users/me/Cache"
        let resolve: (String) -> String = { $0.hasPrefix(link) ? real + $0.dropFirst(link.count) : $0 }
        func why(_ p: String, saved: String) -> OwnFolderRefusal? {
            OwnFolders.refusal(p, home: home, real: resolve(p), saved: [saved], resolve: resolve, holdsProject: { _ in false })
        }
        #expect(why(real, saved: link) == .alreadyOffered && why(link, saved: real) == .alreadyOffered)
        #expect(why(real + "/sub", saved: link) == .alreadyOffered && why(link + "/sub", saved: real) == .alreadyOffered)
        #expect(why(link, saved: link) == .alreadyAdded && why("/Volumes/Ext/cache2", saved: link) == nil)
    }

    /// T242: what another section of the page counts and removes by its own rules is no folder of his: at it, in it and around it, as named and where it leads.
    @Test func whatAnotherSectionRemovesIsNoFolderOfHis() {
        let offered = ["/Volumes/Ext/models"]
        func why(_ p: String, real: String? = nil) -> OwnFolderRefusal? {
            OwnFolders.refusal(p, home: home, real: real ?? p, saved: [], offered: offered, holdsProject: { _ in false })
        }
        for p in [offered[0], offered[0] + "/blobs"] { #expect(why(p) == .alreadyOffered && why("/Users/me/link", real: p) == .alreadyOffered, "\(p)") }
        #expect(why("/Volumes/Ext/models2") == nil)
        // Moved into a folder of his since it was added: that child stays, and the rest goes. One model in it refused a whole Downloads, at every press.
        let big = "/Volumes/Ext/big"
        func mayGo(_ child: String, _ offered: String) -> Bool {
            OwnFolders.isRemovable(big + "/" + child, saved: [big], home: home, offered: [offered], resolve: { $0.replacing("/Volumes/Ext", with: "/Volumes/Real") }, holdsProject: { _ in false })
        }
        #expect(mayGo("x", big + "/ollama") && !mayGo("ollama", big + "/ollama") && !mayGo("lm", big + "/lm/maker/model"))
        #expect(!mayGo("ollama", "/Volumes/Real/big/ollama") && mayGo("x", "/Volumes/Real/big/ollama") && !mayGo("blobs", big), "where the folder leads, and one that lies in a store itself")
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
