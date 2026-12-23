import Testing
@testable import PulseCore

/// T202: the digest that ties an elevated copy's request to what the owner confirmed. The standard's own vectors
/// (FIPS 180-4 examples; one block, two blocks, a million letters) and the hand-off's own rules.
@Suite struct Sha256Tests {
    @Test func theStandardsVectors() {
        #expect(Sha256.hex([]) == "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
        #expect(Sha256.hex(Array("abc".utf8)) == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        #expect(Sha256.hex(Array("abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq".utf8))
                == "248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1")
        #expect(Sha256.hex([UInt8](repeating: UInt8(ascii: "a"), count: 1_000_000))
                == "cdc76e5c9914fb9281a1c7e284d73e67f1809a48a497200e046d39ccc7112cd0")
        // 55, 56 and 64 bytes: the padding's edges.
        #expect(Sha256.hex([UInt8](repeating: 0x61, count: 55)) == "9f4390f8d30c2dd92ec9f095b65e2b9ae9b0a925a5258e241c9f1e910f734318")
        #expect(Sha256.hex([UInt8](repeating: 0x61, count: 56)) == "b35439a4ac6f0948b6d6f9e3c6af0f5f590ce20f1bde7090ef7970686ec6738a")
        #expect(Sha256.hex([UInt8](repeating: 0x61, count: 64)) == "ffe054fe7ae0cb6dc65c3af9b61d5209f439851db43d0ba5997337df154668eb")
    }

    /// A request whose bytes changed after the page took its digest - one line added while Windows' prompt was open -
    /// is refused whole; the unchanged one reads back.
    @Test func aRequestRewrittenSinceItsDigestIsRefused() {
        let confirmed = Array("service:SteamService\n".utf8)
        let sha = Sha256.hex(confirmed)
        #expect(ElevatedFiles.verified(confirmed, sha: sha) == "service:SteamService\n")
        #expect(ElevatedFiles.verified(Array("service:SteamService\nservice:WinDefend\n".utf8), sha: sha) == nil)
        #expect(ElevatedFiles.verified(Array("service:WinDefend\n".utf8), sha: sha) == nil)
        #expect(ElevatedFiles.verified(confirmed, sha: sha.uppercased()) == nil, "only the shape the page writes")
        #expect(ElevatedFiles.verified(confirmed, sha: "") == nil)
    }

    /// The command line carries the digest and the report's id; without either, or with another shape, the copy does
    /// nothing.
    @Test func theCommandLineMustTieBothFiles() {
        let folder = "C:\\Users\\me\\AppData\\Local\\Steinra\\"
        let sha = Sha256.hex(Array("x".utf8)), id = "0a1b2c3d-00000000000012ab"
        let request = ("--remove-leftovers", "req.txt"), report = ("--leftovers-report", "rep.txt")
        let base = ["--remove-leftovers", folder + "req.txt", "--leftovers-report", folder + "rep.txt"]
        let good = ElevatedFiles.read(base + ElevatedFiles.tie(sha: sha, reportID: id), request: request, report: report)
        #expect(good == ElevatedFiles.Handoff(request: folder + "req.txt", report: folder + "rep.txt", sha: sha, reportID: id))
        #expect(ElevatedFiles.read(base, request: request, report: report) == nil)
        #expect(ElevatedFiles.read(base + [ElevatedFiles.shaFlag, sha], request: request, report: report) == nil)
        #expect(ElevatedFiles.read(base + ElevatedFiles.tie(sha: "abc", reportID: id), request: request, report: report) == nil)
        #expect(ElevatedFiles.read(base + ElevatedFiles.tie(sha: sha, reportID: "12-34"), request: request, report: report) == nil)
        #expect(ElevatedFiles.isFileID(id) && !ElevatedFiles.isFileID("0A1B2C3D-00000000000012AB"))
    }
}
