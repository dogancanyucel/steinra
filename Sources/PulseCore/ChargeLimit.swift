import Foundation

/// Reads the charge limit the owner sets in System Settings → Battery (macOS 26.4+, 80–100 % in 5 % steps).
///
/// Apple gives no API for it. Found 2026-11-18 on this M5 with the limit at 80 %: `PowerUIAgent` keeps it in
/// `/Library/Preferences/com.apple.powerd.charging.plist` (world-readable, root-owned) — a `policies` blob holding an
/// NSKeyedArchiver array of `ChargeCtrlPolicy` objects; the owner's limit is the one whose `reason` is
/// `manualChargeLimit`, in `soclimit`. The file is undocumented and may change in any macOS update, so every step that
/// does not look as measured gives nil ("not readable"), never a number: the card then shows only the Settings button.
/// Steinra only reads the file; the limit is changed in Settings (owner, 2026-11-17, DECISIONS — no SMC writes).
public enum ChargeLimit {
    public static let path = "/Library/Preferences/com.apple.powerd.charging.plist"
    static let manualReason = "manualChargeLimit"

    /// The limit in percent, or nil. `bootSession` is this boot's `kern.bootsessionuuid`: a file written in an earlier
    /// boot is not trusted, since what it says may no longer be in force.
    public static func parse(_ file: Data, bootSession: String?) -> Int? {
        guard let outer = try? PropertyListSerialization.propertyList(from: file, options: [], format: nil) as? [String: Any],
              let saved = outer["bootSessionUUID"] as? String, let bootSession, saved == bootSession,
              let blob = outer["policies"] as? Data,
              let unarchiver = try? NSKeyedUnarchiver(forReadingFrom: blob) else { return nil }
        // Apple's class lives in PowerUIAgent; a stand-in that decodes only the three fields read here takes its place.
        unarchiver.setClass(PolicyStandIn.self, forClassName: "ChargeCtrlPolicy")
        let root = unarchiver.decodeObject(of: [NSArray.self, PolicyStandIn.self], forKey: NSKeyedArchiveRootObjectKey)
        unarchiver.finishDecoding()
        guard let policies = root as? [PolicyStandIn] else { return nil }
        let limits = policies.filter { $0.reason == manualReason && !$0.terminated && (50...100).contains($0.limit) }
        // Two manual limits at once is not a state Settings can make; rather than pick one, say nothing.
        return limits.count == 1 ? limits[0].limit : nil
    }
}

/// `ChargeCtrlPolicy`'s three fields Steinra reads. Its other fields (an owner pid, a token) are never decoded.
final class PolicyStandIn: NSObject, NSSecureCoding {
    static let supportsSecureCoding = true
    let reason: String?
    let limit: Int
    let terminated: Bool

    init?(coder: NSCoder) {
        reason = coder.decodeObject(of: NSString.self, forKey: "reason") as String?
        // A missing key decodes as 0, which the 50…100 check above turns away.
        limit = coder.decodeInteger(forKey: "soclimit")
        terminated = coder.decodeBool(forKey: "terminated")
    }

    // Only read, never written: Steinra does not change the limit.
    func encode(with coder: NSCoder) {}
}
