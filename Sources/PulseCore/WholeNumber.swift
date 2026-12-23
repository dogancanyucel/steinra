/// A whole number from a reading that may be NaN, infinite or past `Int`'s range; nil instead of the trap `Int(_:)`
/// makes of those (T202). Readings come from files other programs can write (the gate's state.json, the scan log) and
/// from drivers; one bad value used to end `steinra status`, the MCP server, a waiting job's client or the report page.
public func wholeNumber(_ x: Double) -> Int? {
    x.isFinite && x.magnitude < 1e15 ? Int(x.rounded()) : nil
}
