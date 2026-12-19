// `--fit-check <file>` (with `--show-main`): every main-window page, scrolled top to bottom, and the preview, in every
// language Steinra speaks, at the window's 820 pt minimum; each text drawn wider than its room is written to the file. T185: at 820 px
// Russian's battery card title ran into its link and four My jobs tiles cut their labels, seen only in pictures; a
// picture per page and language is 1,500 of them, this is one run.
import Foundation
import PulseCore
import PulseText
import WinSDK

/// The texts one paint drew wider than their room; nil outside `--fit-check`, so a normal paint measures nothing more.
nonisolated(unsafe) var fitCuts: FitCuts?

struct FitCuts {
    /// How the text went past its room: its end cut with an ellipsis, drawn on past it on one line, a word too long
    /// to wrap, or a tracked caption.
    enum Kind: String { case cut, spill, word, caption }
    struct Cut: Hashable { let text: String; let width: Double; let room: Double; let kind: Kind }
    private(set) var cuts: [Cut] = []
    /// Widths and room in pixels; half a pixel is GDI's rounding, never a cut.
    mutating func check(_ text: String, width: Double, room: Double, _ kind: Kind) {
        if width > room + 0.5 { cuts.append(Cut(text: text, width: width, room: room, kind: kind)) }
    }
}

/// Writes one line per cut, "<language> <page> <over pt> <room pt> <kind> <text>" (scripts/windows/fit-report.py
/// sums them), and a last line with the counts; returns 0
/// when nothing was cut, 1 when something was, 2 without a shown main window.
func fitCheck(_ file: String) -> Int32 {
    guard let window = mainWindow, IsWindowVisible(window) else { return 2 }
    var frame = RECT()
    GetWindowRect(window, &frame)
    var client = RECT()
    GetClientRect(window, &client)
    // The client area 820 pt wide: the frame's own width added back, as WM_GETMINMAXINFO's minimum is the window's.
    let frameWidth = (frame.right - frame.left) - client.right
    SetWindowPos(window, nil, 0, 0, scaled(820, for: window) + frameWidth, frame.bottom - frame.top,
                 UINT(SWP_NOMOVE | SWP_NOZORDER | SWP_NOACTIVATE))
    let k = windowScale(window)
    GetClientRect(window, &client)
    let view = Double(client.bottom) / k - titleBand
    func paintNow() { RedrawWindow(window, nil, nil, UINT(RDW_INVALIDATE | RDW_UPDATENOW)) }
    // Each page once with its messages served, so what it reads at its first showing (battery, jobs, history) is in
    // before the counting paints: a page drawn before its read showed no battery link, and no cut beside it.
    func serve(_ seconds: Double) {
        let end = Date().addingTimeInterval(seconds)
        var message = MSG()
        while Date() < end {
            while PeekMessageW(&message, nil, 0, 0, UINT(PM_REMOVE)) { TranslateMessage(&message); DispatchMessageW(&message) }
            Sleep(20)
        }
    }
    for page in RailPage.allCases {
        showPage(page)
        serve(1.5)
    }
    var lines: [String] = []
    var seen = Set<String>()
    var languages = Set<String>()
    func note(_ language: Language, _ place: String, _ k: Double) {
        for cut in fitCuts?.cuts ?? [] {
            let line = "\(language.rawValue)\t\(place)\t\(Int(((cut.width - cut.room) / k).rounded(.up)))\t\(Int((cut.room / k).rounded()))\t\(cut.kind.rawValue)\t\(cut.text)"  // not words: a check's line
            if seen.insert(line).inserted { lines.append(line); languages.insert(language.rawValue) }
        }
    }
    // The preview too, open under the strip's label as a click opens it, with its detailed reading.
    if let preview, let strip {
        if let meter { readings = meter.read(detailed: true) }
        placePreview(preview, under: labelScreenRect(), on: strip)
        ShowWindow(preview, SW_SHOWNOACTIVATE)
        serve(0.5)
    }
    for language in Language.offered {
        Language.choice = language
        applyLayoutDirection()
        if let preview, let strip {
            placePreview(preview, under: labelScreenRect(), on: strip)
            fitCuts = FitCuts()
            RedrawWindow(preview, nil, nil, UINT(RDW_INVALIDATE | RDW_UPDATENOW))
            note(language, "preview", previewScale(preview))
        }
        for page in RailPage.allCases {
            showPage(page)
            var top = 0.0
            while true {
                scrollY = top
                fitCuts = FitCuts()
                paintNow()
                note(language, "\(page)", k)
                // A page's next screen overlaps the last by 40 pt, so a text cut at the fold is seen whole once.
                guard top + view < contentHeight else { break }
                top += view - 40
            }
        }
    }
    fitCuts = nil
    if let preview { hidePreview(preview) }
    lines.append("\(lines.count) cuts in \(languages.count) of \(Language.offered.count) languages")  // not words: a check's line
    try? (lines.joined(separator: "\n") + "\n").write(toFile: file, atomically: true, encoding: .utf8)
    return lines.count == 1 ? 0 : 1
}
