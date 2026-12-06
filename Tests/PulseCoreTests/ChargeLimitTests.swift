// macOS's charge limit from powerd's file; the archive needs the Objective-C runtime, which Windows lacks (T51).
#if canImport(ObjectiveC)
import Foundation
import Testing
@testable import PulseCore

/// T32: the charge limit set in System Settings → Battery, read from powerd's file (`ChargeLimit`).
@Suite struct ChargeLimitTests {
    /// `/Library/Preferences/com.apple.powerd.charging.plist` from this Mac on 2026-11-18, limit at 80 %, boot session
    /// 1EE3E6B6-…; PowerUIAgent wrote it. Kept whole so a parse of the real format, not of our own archive, is tested.
    static let real = Data(base64Encoded: "YnBsaXN0MDDSAQIDBF8QD2Jvb3RTZXNzaW9uVVVJRFhwb2xpY2llc18QJDFFRTNFNkI2LUIyRkEtNEFBMC04MTE4LTc2QjMzOTBCQTBGMk8RAi5icGxpc3QwMNQBAgMEBQYHClgkdmVyc2lvblkkYXJjaGl2ZXJUJHRvcFgkb2JqZWN0cxIAAYagXxAPTlNLZXllZEFyY2hpdmVy0QgJVHJvb3SAAagLDBIkJSkvM1UkbnVsbNINDg8RWk5TLm9iamVjdHNWJGNsYXNzoRCAAoAH2RMUFQ4WFxgZGhscHR4fICAfI1ZyZWFzb25Vb3duZXJYc29jbGltaXRVZHJhaW5adGVybWluYXRlZF5ub0NoYXJnZVRvRnVsbF1pc0VuZE9mQ2hhcmdlVXRva2VugAMR9loQUIAGCQgICYAEXxARbWFudWFsQ2hhcmdlTGltaXTSJg4nKFxOUy51dWlkYnl0ZXNPEBDd146UiqBCdZIFH4uSaQFxgAXSKissLVokY2xhc3NuYW1lWCRjbGFzc2VzVk5TVVVJRKIsLlhOU09iamVjdNIqKzAxXxAQQ2hhcmdlQ3RybFBvbGljeaIyLl8QEENoYXJnZUN0cmxQb2xpY3nSKis0NV5OU011dGFibGVBcnJheaM0Ni5XTlNBcnJheQAIABEAGgAkACkAMgA3AEkATABRAFMAXABiAGcAcgB5AHsAfQB/AJIAmQCfAKgArgC5AMgA1gDcAN4A4QDjAOUA5gDnAOgA6QDrAP8BBAERASQBJgErATYBPwFGAUkBUgFXAWoBbQGAAYUBlAGYAAAAAAAAAgEAAAAAAAAANwAAAAAAAAAAAAAAAAAAAaAACAANAB8AKABPAAAAAAAAAgEAAAAAAAAABQAAAAAAAAAAAAAAAAAAAoE=")!
    static let boot = "1EE3E6B6-B2FA-4AA0-8118-76B3390BA0F2"

    @Test func readsTheLimitSettingsWrote() {
        #expect(ChargeLimit.parse(Self.real, bootSession: Self.boot) == 80)
    }

    /// A file from an earlier boot may no longer be in force; an unknown boot cannot be compared.
    @Test func aFileFromAnotherBootIsNotTrusted() {
        #expect(ChargeLimit.parse(Self.real, bootSession: "00000000-0000-0000-0000-000000000000") == nil)
        #expect(ChargeLimit.parse(Self.real, bootSession: nil) == nil)
    }

    @Test func onlyAManualLimitInForceCounts() {
        #expect(ChargeLimit.parse(file([("manualChargeLimit", 85, false)]), bootSession: Self.boot) == 85)
        #expect(ChargeLimit.parse(file([("optimizedCharging", 80, false)]), bootSession: Self.boot) == nil)
        #expect(ChargeLimit.parse(file([("manualChargeLimit", 80, true)]), bootSession: Self.boot) == nil)
        #expect(ChargeLimit.parse(file([("manualChargeLimit", 0, false)]), bootSession: Self.boot) == nil)
        #expect(ChargeLimit.parse(file([]), bootSession: Self.boot) == nil)   // no limit set is "not known", not "off"
        // Two at once is not a state Settings makes: say nothing rather than pick one.
        #expect(ChargeLimit.parse(file([("manualChargeLimit", 80, false), ("manualChargeLimit", 90, false)]),
                                  bootSession: Self.boot) == nil)
        #expect(ChargeLimit.parse(file([("optimizedCharging", 80, false), ("manualChargeLimit", 90, false)]),
                                  bootSession: Self.boot) == 90)
    }

    @Test func aFileInAnotherShapeGivesNothing() {
        #expect(ChargeLimit.parse(Data("not a plist".utf8), bootSession: Self.boot) == nil)
        let noPolicies = try! PropertyListSerialization.data(fromPropertyList: ["bootSessionUUID": Self.boot], format: .binary, options: 0)
        #expect(ChargeLimit.parse(noPolicies, bootSession: Self.boot) == nil)
        let badBlob = try! PropertyListSerialization.data(fromPropertyList: ["bootSessionUUID": Self.boot, "policies": Data([1, 2, 3])],
                                                          format: .binary, options: 0)
        #expect(ChargeLimit.parse(badBlob, bootSession: Self.boot) == nil)
    }

    /// The file's shape with our own policies, archived under Apple's class name.
    private func file(_ policies: [(String, Int, Bool)]) -> Data {
        let archiver = NSKeyedArchiver(requiringSecureCoding: true)
        archiver.setClassName("ChargeCtrlPolicy", for: TestPolicy.self)
        archiver.encode(NSMutableArray(array: policies.map { TestPolicy(reason: $0.0, limit: $0.1, terminated: $0.2) }),
                        forKey: NSKeyedArchiveRootObjectKey)
        archiver.finishEncoding()
        return try! PropertyListSerialization.data(fromPropertyList: ["bootSessionUUID": Self.boot, "policies": archiver.encodedData],
                                                   format: .binary, options: 0)
    }
}

@objc(SteinraTestChargePolicy) final class TestPolicy: NSObject, NSSecureCoding {
    static let supportsSecureCoding = true
    let reason: String, limit: Int, terminated: Bool
    init(reason: String, limit: Int, terminated: Bool) { self.reason = reason; self.limit = limit; self.terminated = terminated }
    required init?(coder: NSCoder) { nil }
    func encode(with coder: NSCoder) {
        coder.encode(reason as NSString, forKey: "reason")
        coder.encode(limit, forKey: "soclimit")
        coder.encode(terminated, forKey: "terminated")
        coder.encode(true, forKey: "drain")
    }
}
#endif
