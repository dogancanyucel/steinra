import Foundation
import Testing
import WinSDK
@testable import PulseCore
@testable import PulseWinProbes

/// T223: a keyboard's lamps are read once, by whoever may wait for them; asking whether they are known never waits. On a keyboard that is not
/// there: hid.dll's two calls stand in.
@Suite(.serialized) struct AuraLampsTests {
    /// What the stand-in answers, and how long it takes over it.
    nonisolated(unsafe) static var answers = true
    nonisolated(unsafe) static var slow: DWORD = 0
    nonisolated(unsafe) static var asked = 0

    static let hid = HidAPI(hidGuid: { _ in }, attributes: { _, _ in 0 }, preparsed: { _, _ in 0 }, freePreparsed: { _ in 0 }, caps: { _, _ in 0 },
                            buttonCaps: { _, _, _, _ in 0 }, valueCaps: { _, _, _, _ in 0 },
                            getFeature: { _, _, _ in AuraLampsTests.asked += 1; Sleep(AuraLampsTests.slow); return AuraLampsTests.answers ? 1 : 0 }, setFeature: { _, _, _ in 1 })

    func device() -> AuraLampArrayDevice { AuraLampArrayDevice(path: "test-" + UUID().uuidString, featureLength: 65, base: 0x40, lampCount: 3) }

    @Test func aReadNobodyAnsweredIsNotKept() throws {
        let device = device(), handle = try #require(INVALID_HANDLE_VALUE)
        (Self.answers, Self.slow) = (false, 0)
        #expect(device.lamps(Self.hid, handle).count == 3 && !device.isRead, "every Gradient of the run was one colour")
        // A write on the window's thread takes the stand-in and asks nothing; a worker's read asks again.
        (Self.answers, Self.asked) = (true, 0)
        #expect(device.lamps(Self.hid, handle).count == 3 && Self.asked == 0 && !device.isRead)
        #expect(device.lamps(Self.hid, handle, again: true).count == 3 && Self.asked == 3 && device.isRead)
    }

    @Test func askingNeverWaitsForAReadUnderWay() throws {
        let device = device(), handle = UInt(bitPattern: try #require(INVALID_HANDLE_VALUE)), done = DispatchSemaphore(value: 0)
        (Self.answers, Self.slow) = (true, 300)
        Thread { _ = device.lamps(Self.hid, HANDLE(bitPattern: handle)!); done.signal() }.start()
        Sleep(100)
        let began = GetTickCount64()
        #expect(!device.isRead && GetTickCount64() - began < 200)
        #expect(done.wait(timeout: .now() + 20) == .success && device.isRead)
    }
}
