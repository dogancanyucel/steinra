import Foundation
import Testing
@testable import PulseProbes

/// The render ETA's frame count (`JobsProbe.countFrames`) against a real folder tree: frames one and two levels down,
/// deeper files beside them, and a frame older than the run's stamp.
@Suite struct FrameCountTests {
    @Test func everyNewFrameTwoLevelsDownIsCountedWhateverLiesDeeper() throws {
        let fm = FileManager.default
        let out = fm.temporaryDirectory.appendingPathComponent("pulse-frames-\(UUID().uuidString)").path
        func file(_ rel: String) throws {
            try fm.createDirectory(atPath: (out + "/" + rel as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
            fm.createFile(atPath: out + "/" + rel, contents: Data([1]))
        }
        let stamp = out + "/.stamp"
        try file("old.png")
        try fm.setAttributes([.modificationDate: Date().addingTimeInterval(-3_600)], ofItemAtPath: out + "/old.png")
        try file(".stamp")
        try fm.setAttributes([.modificationDate: Date().addingTimeInterval(-60)], ofItemAtPath: stamp)
        // Passes and their deeper files (a cache, a mask folder) sit beside the frames, as a render's output does.
        var expected = 0
        for shot in ["a", "m", "z"] {
            for deep in ["cache/x.png", "cache/y.png", "masks/m.exr"] { try file(shot + "/" + deep) }
            for f in 1...20 { try file(String(format: "%@/frame_%04d.png", shot, f)); expected += 1 }
        }
        for f in 1...5 { try file(String(format: "top_%04d.exr", f)); expected += 1 }
        #expect(JobsProbe.countFrames(out, newerThan: stamp) == expected)
    }
}
