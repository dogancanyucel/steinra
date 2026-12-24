#if canImport(Darwin)
import Darwin
import Foundation

/// A small file that any program of the owner's may write, one inside an agent's sandbox too: a job's request, a render's record, a project's notes. No more of it is ever held than such a
/// file has. A record of 1 GB took 2 GB of memory and 27 s of a core at every look (measured), and every agent's job waits behind the gate's look; where the size was asked first, by
/// the file's name, a link passed by its own few bytes (T284).
public enum SmallFile {
    /// nil for a larger one, for what is no plain file, and for one that cannot be read. - path: a link is followed.
    public static func read(_ path: String, largest: Int) -> Data? {
        // A pipe would hold its reader until somebody writes.
        let file = open(path, O_RDONLY | O_NONBLOCK | O_CLOEXEC)
        guard file >= 0 else { return nil }
        defer { close(file) }
        return bytes(of: file, largest: largest)
    }

    /// `read` as text.
    public static func text(_ path: String, largest: Int) -> String? { read(path, largest: largest).flatMap { String(data: $0, encoding: .utf8) } }

    /// Asked and read of the one open file.
    static func bytes(of file: Int32, largest: Int) -> Data? {
        var about = stat()
        guard fstat(file, &about) == 0, about.st_mode & S_IFMT == S_IFREG, about.st_size <= largest else { return nil }
        var data = Data(count: Int(about.st_size))
        let got = data.withUnsafeMutableBytes { pread(file, $0.baseAddress, $0.count, 0) }
        return got < 0 ? nil : data.prefix(got)
    }
}
#endif
