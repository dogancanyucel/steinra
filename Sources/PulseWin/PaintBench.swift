// `--paint-bench <n>` (with `--show-main --page <name>`): the main window's whole paint, n times in a row, timed on the
// paint thread. A page's open-window cost is its paints a second times this. A look change judged by measure.ps1's
// 60 s process samples swung by +-0.5 % of a core with the laptop's load, both ways (T88, 2026-11-29); a paint's own
// time does not.
import Foundation
import WinSDK

/// Writes "<page> <n> paints: cpu <ms> ms, wall <ms> ms each" to `--bench-log <file>` (a window app has no console)
/// and returns 0; 2 without a shown main window.
func paintBench(_ count: Int) -> Int32 {
    guard let window = mainWindow, IsWindowVisible(window), count > 0 else { return 2 }
    func paintNow() { RedrawWindow(window, nil, nil, UINT(RDW_INVALIDATE | RDW_UPDATENOW)) }
    // The first paint makes the fonts, words and icon masks every later paint finds kept.
    paintNow()
    func cpuSeconds() -> Double {
        var created = FILETIME(), ended = FILETIME(), kernel = FILETIME(), user = FILETIME()
        GetThreadTimes(GetCurrentThread(), &created, &ended, &kernel, &user)
        func seconds(_ t: FILETIME) -> Double { Double(UInt64(t.dwHighDateTime) << 32 | UInt64(t.dwLowDateTime)) / 1e7 }
        return seconds(kernel) + seconds(user)
    }
    var frequency = LARGE_INTEGER(), start = LARGE_INTEGER(), end = LARGE_INTEGER()
    QueryPerformanceFrequency(&frequency)
    let cpuStart = cpuSeconds()
    QueryPerformanceCounter(&start)
    for _ in 0..<count { paintNow() }
    QueryPerformanceCounter(&end)
    let cpu = (cpuSeconds() - cpuStart) * 1000 / Double(count)
    let wall = Double(end.QuadPart - start.QuadPart) / Double(frequency.QuadPart) * 1000 / Double(count)
    let line = "\(currentPage) \(count) paints: cpu \(String(format: "%.2f", cpu)) ms, wall \(String(format: "%.2f", wall)) ms each"  // not words: a check's line
    if let file = argument("--bench-log") { try? (line + "\n").write(toFile: file, atomically: true, encoding: .utf8) }
    return 0
}
