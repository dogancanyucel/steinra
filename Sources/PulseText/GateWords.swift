import Foundation
import PulseCore

/// Why an agent's job is still waiting at the gate (T27), in the app's language, for My jobs.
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
        case .memory(let need, let available, let startsAt, let promised):
            tf(promised == true ? .gateWaitCommitWindows : .gateWaitMemory, ["need": Format.bytes(startsAt ?? need), "free": Format.bytes(Gate.toldFree(available, under: startsAt ?? need))])
        case .gpuBusy(let percent, _): tf(.gateWaitGPU, ["percent": Format.percent(percent)])
        case .cpuBusy(let percent, _): tf(.gateWaitCPU, ["percent": Format.percent(percent)])
        case .gpuJobStarting: t(.gateWaitStarting)
        case .card(let need, let free): tf(.gateWaitCard, ["need": Format.bytes(need), "free": Format.bytes(Gate.toldFree(free, under: need))])
        case .behind(let job): tf(.orderAfter, ["job": job])
        case .unread: t(.pressureUnknown)
        // The place shows on the row; the English reason is in `steinra status` (no new sentence for 97 languages).
        case .timed(let at): tf(.gateWaitTimed, ["time": Format.moment(at)])
        case .gamerMode: t(.gamerTitle)
        // Held for a job of the owner's first project that waits for no memory: nothing is short (T209).
        case .nearLine(let first, 0): tf(.gateWaitFirst, ["job": first])
        case .nearLine(let first, let gap): tf(.gateWaitNearLine, ["job": first, "gap": Format.bytes(gap)])
        }
    }
}
