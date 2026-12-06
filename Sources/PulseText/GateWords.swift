import Foundation
import PulseCore

/// Why an agent's job is still waiting at the gate (T27), in the app's language, for My jobs. A job held for the first
/// says nothing here: its place ("#2 waiting") already tells it.
public enum GateWords {
    public static func reason(_ wait: GateWait?) -> String? {
        switch wait {
        case .none: t(.gateWaitNext)
        case .pressure: t(.alertKindPressure)
        // Windows' heat is its hottest sensor, not the SoC the Mac's sentence names (T116): T105's "too hot" says it.
        #if os(Windows)
        case .heat(let c): tf(.gateWaitHot, ["celsius": Format.celsius(c)])
        #else
        case .heat(let c): tf(.gateWaitHeat, ["temperature": Format.celsius(c)])
        #endif
        case .memory(let need, let available, let startsAt):
            tf(.gateWaitMemory, ["need": Format.bytes(startsAt ?? need), "free": Format.bytes(available)])
        case .gpuBusy(let percent, _): tf(.gateWaitGPU, ["percent": Format.percent(percent)])
        case .gpuJobStarting: t(.gateWaitStarting)
        case .unread: t(.pressureUnknown)
        // The place shows on the row; the English reason is in `steinra status` (no new sentence for 97 languages).
        case .heldForFirst: nil
        case .timed(let at): tf(.gateWaitTimed, ["time": Format.moment(at)])
        case .gamerMode: t(.gamerTitle)
        }
    }
}
