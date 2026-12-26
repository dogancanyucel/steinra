// Windows' memory compression while it is off (T287): the card at the top of Free up memory with its Turn on and Keep it off, and the notice that comes once, when memory first runs
// short beside it. Health check's row leads here. Everything runs on the window's thread but the step itself, which Windows' permission prompt holds.
import Foundation
import PulseCore
import PulseText
import PulseWinProbes
import WinSDK

/// As the page last read it; nil until then, and when it could not be read.
nonisolated(unsafe) var compression: WinCompression?
private let compressionKey = "memory-compression"  // not words: a file's name
nonisolated(unsafe) var compressionWord = Settings.read(compressionKey).flatMap(WinCompression.Word.init)
/// What the last Turn on came to; nil before it, and once the page is opened anew.
nonisolated(unsafe) var compressionOutcome: MemoryCompression.Outcome?
/// He came from Health check's row, for this visit of the page.
nonisolated(unsafe) var compressionAsked = false
private var isCompressionOffered: Bool { WinCompression.isOffered(compression, word: compressionWord, asked: compressionAsked) }
/// Windows' prompt is open, or Windows begins.
nonisolated(unsafe) var compressionWorking = false

let compressionWorkMessage = UINT(WM_APP) + 22

/// `--force-compression-off` reads it as off (a check of the card on a PC that has it on, never a setting).
private let forcedOff = arguments.contains("--force-compression-off")
func readCompression() -> WinCompression? { forcedOff ? .off : MemoryCompression.read() }

private final class CompressionInbox: @unchecked Sendable {
    private let lock = NSLock()
    private var outcome: MemoryCompression.Outcome?
    func put(_ new: MemoryCompression.Outcome) { lock.lock(); outcome = new; lock.unlock() }
    func take() -> MemoryCompression.Outcome? { lock.lock(); defer { outcome = nil; lock.unlock() }; return outcome }
}
private let compressionInbox = CompressionInbox()

/// The page opens: it may have been turned on or off elsewhere meanwhile.
func lookAtCompression() {
    guard !compressionWorking else { return }
    (compression, compressionOutcome, compressionAsked) = (readCompression(), nil, false)
}

func keepCompressionWord(_ word: WinCompression.Word) {
    compressionWord = word
    Settings.write(compressionKey, word.rawValue)
}

/// At red memory, the moment it matters; said once in all.
func tellOfCompression() {
    guard !measuringCopy, compressionWord == nil, WinCompression.isToBeTold(readCompression(), word: compressionWord) else { return }
    keepCompressionWord(.told)
    showToast(title: t(.compressionOff), body: t(.compressionWhy), page: .freeUp)
}

func turnOnCompression() {
    guard !compressionWorking, isCompressionOffered, let mainWindow else { return }
    guard confirm(title: t(.compressionTitle), body: [t(.compressionWhy), t(.compressionService) + " " + t(.commonWindowsMayAsk)].joined(separator: "\n\n"),
                  action: t(.compressionTurnOn)) else { return }
    (compressionWorking, compressionOutcome) = (true, nil)
    InvalidateRect(mainWindow, nil, false)
    let window = UInt(bitPattern: mainWindow)
    Thread {
        compressionInbox.put(MemoryCompression.turnOn(owner: window))
        PostMessageW(HWND(bitPattern: window), compressionWorkMessage, 0, 0)
    }.start()
}

func takeCompressionNews() {
    guard let outcome = compressionInbox.take() else { return }
    (compressionWorking, compressionOutcome, compression) = (false, outcome, readCompression())
    if let word = WinCompression.word(compressionWord, turnedOn: outcome == .on || outcome == .afterRestart), word != compressionWord { keepCompressionWord(word) }
    if let mainWindow { InvalidateRect(mainWindow, nil, false) }
}

func keepCompressionOff() {
    guard !compressionWorking, isCompressionOffered else { return }
    keepCompressionWord(.kept)
    (compressionOutcome, compressionAsked) = (nil, false)
    if let mainWindow { InvalidateRect(mainWindow, nil, false) }
}

/// The card, and the room it takes with the gap below it: 0 while there is nothing to say.
func drawCompression(_ p: Painter, pad: Double, inner: Double, y: Double, parts: inout [Drawn]) -> Double {
    let offered = isCompressionOffered
    guard offered || compressionOutcome == .on else { return 0 }
    var lines: [(String, UInt32)] = []
    var buttons = offered && !compressionWorking
    switch compressionOutcome {
    case .refused(let refusal): lines = [(tf(.bgNotDone, ["label": t(.compressionTurnOn), "reason": refusal.text]), Ink.amber), (t(.compressionWhy), Graphite.dim)]
    case .afterRestart: (lines, buttons) = ([(t(.compressionAfterRestart), Graphite.dim)], false)
    case .on: break
    case nil: lines = [(t(.compressionWhy), Graphite.dim)]
    }
    let title = t(offered ? .compressionOff : .compressionOn), textW = inner - 28
    let heights = lines.map { wrappedHeight(p.context, $0.0, p.f(12, FW_NORMAL), width: textW * p.k) / p.k }
    let titleH = wrappedHeight(p.context, title, p.f(13, FW_SEMIBOLD), width: textW * p.k) / p.k
    let textH = 12 + titleH + heights.reduce(0) { $0 + 4 + $1 }, h = textH + (buttons ? 12 + 28 : 0) + 14
    p.card(p.box(pad, y, inner, h))
    drawWrapped(p.context, title, p.f(13, FW_SEMIBOLD), p.box(pad + 14, y + 12, textW, titleH + 2), Ink.white, centred: false)
    var lineY = y + 12 + titleH + 4
    for ((text, ink), height) in zip(lines, heights) {
        drawWrapped(p.context, text, p.f(12, FW_NORMAL), p.box(pad + 14, lineY, textW, height + 2), ink, centred: false)
        lineY += height + 4
    }
    let said = ([title] + lines.map(\.0)).joined(separator: " ")
    parts.append(Drawn(box: p.box(pad, y, inner, textH), target: .message) { said })
    if buttons {
        let on = p.pill(t(.compressionTurnOn), x: pad + 14, y: y + textH + 12, kind: .prominent)
        parts.append(Drawn(box: on, target: .compressionOn) { t(.compressionTurnOn) + ", " + t(.compressionTitle) })
        let keep = p.pill(t(.compressionKeepOff), x: (on.x + on.w) / p.k - p.originX + 10, y: y + textH + 12, kind: .plain)
        parts.append(Drawn(box: keep, target: .compressionKeep) { t(.compressionKeepOff) + ", " + t(.compressionTitle) })
    }
    return h + 18
}
