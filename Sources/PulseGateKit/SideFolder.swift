#if canImport(Darwin)
import Darwin
import Foundation

/// One of the two folders in `GateFiles.side`, held open. Every program in an agent's sandbox can write there, and what Steinra or a `steinra run` outside that sandbox does there it does
/// with all the owner's rights: so everything is done to a name in the folder itself, and no link is followed. By their paths, `done` as a link to `~/.claude` had the record of a request
/// nobody stood behind written over the `settings.json` there, and a half written file that was a link was written through, over any file of his (T284).
final class SideFolder {
    /// Where it is, to tell its files from another's.
    let path: String
    private let folder: Int32

    /// - name: "requests" or "done". - making: it is made where it is not there yet; the folder `side` lies in is the caller's to make.
    /// nil where it is not there, where a link stands in its place or on the way to it, and where someone else could write `side`: that lies where every account of the Mac can make one.
    init?(_ name: String, in side: String, making: Bool = false) {
        path = side + "/" + name
        if making { mkdir(side, 0o700) }
        let outer = open(side, O_RDONLY | O_DIRECTORY | O_NOFOLLOW_ANY | O_CLOEXEC)
        guard outer >= 0 else { return nil }
        defer { close(outer) }
        var about = stat()
        guard fstat(outer, &about) == 0, about.st_uid == getuid(), about.st_mode & 0o022 == 0 else { return nil }
        if making { mkdirat(outer, name, 0o700) }
        folder = openat(outer, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard folder >= 0 else { return nil }
    }

    deinit { if folder >= 0 { close(folder) } }

    /// The names in it, of its first `atMost` entries.
    func names(atMost: Int = .max) -> [String] {
        // A descriptor of its own: with the list it is closed.
        let own = openat(folder, ".", O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard own >= 0 else { return [] }
        guard let list = fdopendir(own) else { close(own); return [] }
        defer { closedir(list) }
        var names: [String] = []
        while names.count < atMost, let entry = readdir(list) {
            names.append(withUnsafeBytes(of: &entry.pointee.d_name) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) })
        }
        return names
    }

    /// `SmallFile.read` of a name in it.
    func bytes(_ name: String, largest: Int) -> Data? {
        let file = openat(folder, name, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard file >= 0 else { return nil }
        defer { close(file) }
        return SmallFile.bytes(of: file, largest: largest)
    }

    /// When a name in it last changed, a link's own date for a link.
    func changed(_ name: String) -> Date? {
        var about = stat()
        guard fstatat(folder, name, &about, AT_SYMLINK_NOFOLLOW) == 0 else { return nil }
        return Date(timeIntervalSince1970: Double(about.st_mtimespec.tv_sec) + Double(about.st_mtimespec.tv_nsec) / 1e9)
    }

    /// Whole or not at all, by a file beside it and a rename: in a sandboxed process Foundation's atomic write goes through a folder of its own elsewhere, which the agent's sandbox
    /// refuses as well. What stands under the half written one's name, a killed client's or somebody's link, goes first.
    func put(_ data: Data, as name: String, by half: String) -> Bool {
        unlinkat(folder, half, 0)
        let file = openat(folder, half, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard file >= 0 else { return false }
        let wrote = data.withUnsafeBytes { pwrite(file, $0.baseAddress, $0.count, 0) }
        close(file)
        guard wrote == data.count, renameat(folder, half, folder, name) == 0 else {
            unlinkat(folder, half, 0)
            return false
        }
        return true
    }

    func remove(_ name: String) { unlinkat(folder, name, 0) }
}
#endif
