import AppKit
import SwiftUI
import PulseCore
import PulseText

/// `--label-selftest <folder>`: draws the menu bar label (as usual and with a warning) and the preview's warning row with
/// the real drawing code into PNGs, prints their widths and quits. A warning shows only while memory, disk, a job or the
/// chip is in trouble, and the agent cannot click the menu bar (CLAUDE.md), so this is how the warning look is seen
/// (T24) without making the Mac suffer, and each value choice (T26) is measured without changing the owner's setting. My jobs' cards too, from
/// made-up chats, in the language `STEINRA_LANGUAGE` names (T226).
@MainActor
enum LabelSelftest {
    static func run(into folder: String) -> Int32 {
        let dir = URL(fileURLWithPath: folder, isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let base = MenuLabel(level: .warning, used: "24.9 GB", free: "7.1 GB", usedFraction: 0.78, cpu: "CPU 43%",
                             temperature: "97°C")
        var warned = base
        warned.warnings = [.pressure, .heat]
        var job = base
        job.jobLeft = "1h 05m"
        var jobWarned = warned
        jobWarned.jobLeft = "—"
        var ok = true
        for (name, label) in [("label-normal", base), ("label-warning", warned), ("label-job", job), ("label-job-warning", jobWarned)] {
            let img = MenuBarLabel.render(label)
            ok = write(img, dir.appendingPathComponent(name + ".png")) && ok
            print("\(name): \(Int(img.size.width)) × \(Int(img.size.height)) pt — \(label.spoken)")
        }
        // T26: the owner's choices — every value, every value with a job, one value (one row), two values.
        var all = base
        all.items = LabelItems(stored: "ram,cpu,gpu,temperature,disk"); all.gpu = "GPU 12%"; all.disk = "Disk 214 GB"; all.diskFree = "214 GB"
        var allJob = all
        allJob.jobLeft = "10h 05m"; allJob.warnings = [.pressure]
        var one = base
        one.items = LabelItems(stored: "cpu")
        var oneJob = one
        oneJob.jobLeft = "12m"
        var noRAM = all
        noRAM.items = LabelItems(stored: "cpu,gpu,temperature,disk")
        for (name, label) in [("label-all", all), ("label-all-job-warning", allJob), ("label-one", one),
                              ("label-one-job", oneJob), ("label-no-ram", noRAM)] {
            let img = MenuBarLabel.render(label)
            ok = write(img, dir.appendingPathComponent(name + ".png")) && ok
            print("\(name): \(Int(img.size.width)) × \(Int(img.size.height)) pt — \(label.spoken)")
        }
        // The chips as the preview and Settings draw them, from the stored choice (read only; nothing is toggled).
        let chips = LabelChoiceRow().environment(Monitor())
            .padding(12).frame(width: MenuPanel.width).background(Color(white: 0.13))
            .environment(\.pulseTheme, .glass).environment(\.colorScheme, .dark)
        ok = draw(chips, "choice-row", dir) && ok
        let row = WarningRow(reasons: [.pressure, .disk, .heat], act: { _ in })
            .padding(12).frame(width: MenuPanel.width).background(Color(white: 0.13))
            .environment(\.pulseTheme, .glass).environment(\.colorScheme, .dark)
        ok = draw(row, "warning-row", dir) && ok
        // T299: the night of 2026-12-25, a minute into the fall, and the same made by a chat's build.
        let fall = DiskFall.Filling(free: 30_400_000_000, lost: 12_600_000_000, seconds: 60)
        let filling = [DiskWriter.nobodySeen, .program(name: "java", of: "Turquoise Android", bytes: 6_200_000_000)].map { FillingWords(fall, total: 994_600_000_000, writer: $0) }
        let fillingRow = FillingRow(title: filling[0].title, open: {})
            .padding(12).frame(width: MenuPanel.width).background(Color(white: 0.13))
            .environment(\.pulseTheme, .glass).environment(\.colorScheme, .dark)
        ok = draw(fillingRow, "filling-row", dir) && ok
        // T25: a render 140 of 300 frames in after 10 min, and a heavy job with no past run.
        let now = Date()
        let render = RenderState(text: "name=s12_shore\npreset=final\nengine=unreal\nframes=300\npid=1\nstart=\(now.timeIntervalSince1970 - 600)")!
        let jobs = LongJobs.current(heavy: RunningJob(name: "trellis-hero", needGB: 18, usedGB: 12, started: now.addingTimeInterval(-300), runs: []),
                                    renders: [LongJob.render(render, framesDone: 140, now: now)], now: now)
        let jobRow = JobRow(jobs: jobs, now: now, open: {})
            .padding(12).frame(width: MenuPanel.width).background(Color(white: 0.13))
            .environment(\.pulseTheme, .glass).environment(\.colorScheme, .dark)
        ok = draw(jobRow, "job-row", dir) && ok
        print("job-row lines: " + jobs.map { "\($0.name) — \($0.status(at: now))" }.joined(separator: " | "))
        // T226: My jobs' tiles and cards on made-up chats, at the window's smallest width and at the one it opens with.
        let (cards, times) = DemoJobs.page(now: now, first: true)
        for (name, width, theme) in [("jobs-820", 820.0, PulseTheme.graphite), ("jobs-1040", 1040.0, .graphite)] {
            let page = VStack(alignment: .leading, spacing: 18) {
                JobTiles(cards: cards, free: times.allDone(cards))
                ForEach(filling, id: \.body) { FillingBand(words: $0) }
                ChatCards(cards: cards, times: times, control: .shared, asking: JobAsking())
            }
            .padding(24).frame(width: width - 64).background(Neon.background).environment(\.pulseTheme, theme).environment(\.colorScheme, .dark)
                .environment(\.layoutDirection, Language.current.writesRightToLeft ? .rightToLeft : .leftToRight)
            ok = draw(page, name, dir) && ok
        }
        // T290: the same page with an order on: the third job stands behind the second, that one behind the first, which waits at the gate.
        let control = WorkControl.shared, jobs3 = Array(cards.ranked.compactMap { control.entry($0) }.sorted { ($0.request == nil ? 1 : 0) < ($1.request == nil ? 1 : 0) }.prefix(3))
        var order = RunOrder()
        for (i, job) in jobs3.enumerated() { order.place(job, at: i, present: []) }
        _ = order.step(living: Set(jobs3.map(\.key)), work: [], now: now, reading: nil)
        let waits = Dictionary(uniqueKeysWithValues: order.waitsFor.map { ($0.key, $0.value) })
        let (ordered, _) = DemoJobs.page(now: now, first: true, waitsFor: { waits[$0] })
        for width in [820.0, 1040] {
            let page = VStack(alignment: .leading, spacing: 18) {
                OrderCard(control: control, shown: order)
                ChatCards(cards: ordered, times: times, control: control, asking: JobAsking(), shown: order)
            }
            .padding(24).frame(width: width - 64).background(Neon.background).environment(\.pulseTheme, .graphite).environment(\.colorScheme, .dark)
                .environment(\.layoutDirection, Language.current.writesRightToLeft ? .rightToLeft : .leftToRight)
            ok = draw(page, "order-\(Int(width))", dir) && ok
        }
        return ok ? 0 : 1
    }

    private static func draw(_ view: some View, _ name: String, _ dir: URL) -> Bool {
        let renderer = ImageRenderer(content: view)
        renderer.scale = 2
        guard let img = renderer.nsImage else { print("\(name): not drawn"); return false }
        print("\(name): \(Int(img.size.width)) × \(Int(img.size.height)) pt")
        return write(img, dir.appendingPathComponent(name + ".png"))
    }

    private static func write(_ img: NSImage, _ url: URL) -> Bool {
        guard let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
              let png = rep.representation(using: .png, properties: [:]) else { return false }
        return (try? png.write(to: url)) != nil
    }
}
