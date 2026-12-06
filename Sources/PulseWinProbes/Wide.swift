import WinSDK

/// A NUL-terminated UTF-16 copy that lives for the whole process: Win32 keeps some of these pointers (class names,
/// list column titles), so they are never freed. For a one-off call use `withWide`.
public func wideForever(_ text: String) -> UnsafeMutablePointer<WCHAR> {
    let units = Array(text.utf16) + [0]
    let pointer = UnsafeMutablePointer<WCHAR>.allocate(capacity: units.count)
    pointer.initialize(from: units, count: units.count)
    return pointer
}

/// A NUL-terminated UTF-16 copy for the length of one call.
public func withWide<T>(_ text: String, _ body: (UnsafePointer<WCHAR>) -> T) -> T {
    let units = Array(text.utf16) + [0]
    return units.withUnsafeBufferPointer { body($0.baseAddress!) }
}

/// A Windows environment variable, read through the wide call: a user folder with non-ASCII letters breaks the narrow
/// (ANSI code page) one. nil when it is not set. A value longer than the first buffer is read again at the size Windows
/// asks for: a fixed 1,024 read a 1,558-character PATH as "not set" (2026-11-28).
public func environmentValue(_ name: String) -> String? {
    var buffer = [WCHAR](repeating: 0, count: 1024)
    for _ in 0..<3 {  // the value may grow between the two calls; three tries, then give up
        let length = Int(withWide(name) { GetEnvironmentVariableW($0, &buffer, DWORD(buffer.count)) })
        if length == 0 { return nil }
        if length < buffer.count { return String(decoding: buffer.prefix(length), as: UTF16.self) }
        buffer = [WCHAR](repeating: 0, count: length)  // too small: `length` is the size it needs, its end mark included
    }
    return nil
}

/// `withWide` for an optional string: nil reaches the call as a null pointer (a Win32 "use the default").
public func withOptionalWide<T>(_ text: String?, _ body: (UnsafePointer<WCHAR>?) -> T) -> T {
    guard let text else { return body(nil) }
    return withWide(text) { body($0) }
}
