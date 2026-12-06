import PulseCore
#if canImport(os)
import os
#elseif os(Windows)
import WinSDK
#endif

/// Where the store's failures go (a lost minute, a file moved aside). On the Mac the unified log, under Steinra's
/// subsystem, as before the store left PulseProbes. Windows has no such log an app can write without an event source
/// registered by an administrator, so the line goes to the debugger output (OutputDebugString, read with DebugView):
/// still said, never swallowed. Every message's parts are file names, counts and system error text, so the whole line
/// is public, as each part was.
struct StoreLog: Sendable {
    let category: String

    func error(_ message: String) {
        #if canImport(os)
        Logger(subsystem: ThisApp.bundleID, category: category).error("\(message, privacy: .public)")
        #elseif os(Windows)
        let line = ThisApp.name + " " + category + ": " + message + "\n"
        line.withCString(encodedAs: UTF16.self) { OutputDebugStringW($0) }
        #endif
    }
}
