import SwiftUI
import PulseCore
import PulseText
import PulseProbes

/// Overview in the Pulse window: ring-gauge cards with the last 10 minutes under each, then memory by kind.
/// (The menu bar shows the smaller `MenuPanel`.)
struct DashboardView: View {
    @Environment(Monitor.self) private var monitor
    @Environment(\.pulseTheme) private var theme
    @State private var expanded: Set<AppGroup> = []

    var body: some View {
        let s = monitor.sample
        let m = s?.memory
        VStack(alignment: .leading, spacing: 20) {
            header(m)
            WhySlowCard()
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 220), spacing: 12)], spacing: 12) {
                ramCard(m)
                metricCard(t(.cardCPU), value: Format.percent(s?.cpu),
                           detail: tf(.cardCores, ["count": numberText(ProcessInfo.processInfo.activeProcessorCount)]),
                           fraction: s?.cpu.map { $0 / 100 }, color: Neon.color(Levels.load(s?.cpu)),
                           metric: .cpu, scaleMax: 100)
                metricCard(t(.cardGPU), value: Format.percent(s?.gpu), detail: Format.gpuMemory(s?.gpuMemory),
                           fraction: s?.gpu.map { $0 / 100 }, color: Neon.color(Levels.load(s?.gpu)),
                           metric: .gpu, scaleMax: 100)
                let soc = s?.temperatures.socMax
                metricCard(t(.cardSoC), value: Format.celsius(soc),
                           detail: tf(.cardSoCDetail, ["average": Format.celsius(s?.temperatures.socAverage),
                                                       "ssd": Format.celsius(s?.temperatures.ssd)]),
                           fraction: soc.map { ($0 - 30) / 75 }, color: Neon.color(Levels.soc(soc)),
                           metric: .soc, scaleMax: 105)
                batteryCard(s?.battery, none: s?.hasNoBattery == true)
                diskCard(s?.disk, isClearing: s?.isClearing == true)
            }
            groupsCard
        }
        .padding(24)
        // History's 5 s pace, not the menu bar preview's 2 s (T56, 2026-11-20): at 2 s the open window cost 2.0–3.1 % CPU
        // (budget 1 %), most of it SwiftUI redrawing every card; the sparklines gain a point only every 5 s anyway, and
        // Activity Monitor's own default is 5 s. The preview, when open, still sets the 2 s pace for both.
        .showsReadings(groups: true, live: false)
    }

    // MARK: header

    private func header(_ m: MemorySnapshot?) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(t(.dashTitle)).font(.system(size: 26, weight: .bold, design: .rounded))
                    .foregroundStyle(theme.text)
                Text(thermalLine).font(.system(size: 12)).foregroundStyle(theme.dim)
            }
            Spacer()
            PillButton(title: t(.dashOptimize), kind: .prominent) { MainWindowOpener.show(.optimize) }
            StatusPill(text: tf(.dashPressure, ["value": m.map { $0.freePercent.map { percentText(100 - $0) } ?? $0.pressure.label } ?? "—"]),
                       color: (m?.pressure ?? .unknown).neon)
        }
    }

    private var thermalLine: String {
        let t = monitor.sample?.thermal
        return tf(.dashThermal, ["state": t?.label ?? "—"])
    }

    // MARK: cards

    private func ramCard(_ m: MemorySnapshot?) -> some View {
        let fraction = m.map { Double($0.used) / Double(max($0.total, 1)) }
        let free = m.map { $0.total > $0.used ? $0.total - $0.used : 0 }
        return metricCard(t(.cardMemory), value: m.map { Format.bytes($0.used) } ?? "—",
                          detail: tf(.cardMemoryDetail, ["free": free.map { Format.bytes($0) } ?? "—",
                                                         "swap": m?.swapUsed.map { Format.bytes($0) } ?? "—"]),
                          fraction: fraction,
                          color: Neon.color(Levels.memory(freePercent: m?.freePercent)),
                          metric: .memory, scaleMax: m.map { Double($0.total) / 1_073_741_824 })
    }

    /// T32: state and temperature, health (Settings' Maximum Capacity) and cycles of the designed count, the charge
    /// limit when it can be read, and a button to System Settings → Battery, where the limit is changed (DECISIONS
    /// 2026-11-17: Steinra never sets it).
    private func batteryCard(_ b: BatterySnapshot?, none: Bool) -> some View {
        let pct = b?.percent.map { Double($0) / 100 }
        let state = b.map { t($0.isCharging ? .batteryCharging : $0.pluggedIn ? .batteryPluggedIn : .batteryOnBattery) }
            ?? (none ? t(.batteryNone) : nil)
        let temperature = b?.temperatureC.map { Format.celsius($0) }
        let health = b?.healthPercent.map { tf(.batteryHealth, ["percent": Format.percent($0)]) }
        let cycles = b?.cycleCount.map { count in
            b?.designCycles.map { tf(.batteryCyclesOf, ["count": numberText(count), "design": numberText($0)]) }
                ?? tf(.batteryCycles, ["count": numberText(count)])
        }
        let limit = b?.chargeLimitPercent.map { tf(.batteryChargeLimit, ["percent": percentText($0)]) }
        let lines = [factLine([state, temperature]), factLine([health, cycles]), limit ?? ""]
            .filter { !$0.isEmpty }
        let color = Neon.color(Levels.battery(percent: b?.percent))
        let settings: (title: String, run: () -> Void)? = b == nil ? nil : (title: t(.commonOpenSettings), run: { SettingsPane.battery.open() })
        return metricCard(t(.cardBattery), value: b?.percent.map { percentText($0) } ?? "—", detail: lines.joined(separator: "\n"),
                          fraction: pct, color: color, metric: nil, scaleMax: nil, action: settings)
    }

    private func diskCard(_ d: SystemProbe.Disk?, isClearing: Bool) -> some View {
        let usedFraction = d.map { 1 - Double($0.free) / Double(max($0.total, 1)) }
        let freePct = d.map { Double($0.free) / Double(max($0.total, 1)) * 100 }
        return metricCard(t(.cardDisk), value: d.map { Format.diskBytes($0.free) } ?? "—",
                          detail: tf(.cardDiskDetail, ["percent": Format.percent(freePct), "total": d.map { Format.diskBytes($0.total) } ?? "—"])
                            + (isClearing ? "\n" + t(.cardDiskClearing) : ""),
                          fraction: usedFraction, color: Neon.color(d.flatMap { Levels.disk(free: $0.free, total: $0.total) }),
                          metric: nil, scaleMax: nil)
    }

    private func metricCard(_ title: String, value: String, detail: String, fraction: Double?, color: Color,
                            metric: Metric?, scaleMax: Double?,
                            action: (title: String, run: () -> Void)? = nil) -> some View {
        NeonCard(padding: 14) {
            VStack(alignment: .leading, spacing: 10) {
                // A card's button sits on its title line, so the cards in a row keep one height.
                // When both do not fit (eight languages at 820 pt), it goes under the title.
                if let action {
                    let link = Button(action.title, action: action.run).buttonStyle(.link).font(.system(size: 11))
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 6) { Eyebrow(text: title); Spacer(minLength: 0); link.lineLimit(1) }
                        VStack(alignment: .leading, spacing: 4) { Eyebrow(text: title); link }
                    }
                } else {
                    Eyebrow(text: title)
                }
                HStack(spacing: 14) {
                    RingGauge(fraction: fraction, color: color, lineWidth: 6).frame(width: 58, height: 58)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(value).font(.system(size: 22, weight: .bold, design: .rounded)).monospacedDigit()
                            .foregroundStyle(theme.text).lineLimit(1).minimumScaleFactor(0.7)
                        Text(detail).font(.system(size: 11)).foregroundStyle(theme.dim)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                // Every card ends in a 22 pt strip — a sparkline, or a fill bar where there is no history — pushed to
                // the card's foot, and every card takes its row's height, so a card with a longer detail (the battery's
                // three lines, T32) does not leave its neighbours short.
                Spacer(minLength: 0)
                Group {
                    if let metric {
                        Sparkline(runs: monitor.history[metric]?.runs(since: Date().timeIntervalSince1970 - 600, maxPoints: 60) ?? [],
                                  maxValue: scaleMax, color: color)
                    } else {
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule().fill(theme.track)
                                Capsule().fill(color).frame(width: geo.size.width * min(max(fraction ?? 0, 0), 1))
                            }
                            .frame(height: 4)
                            .frame(maxHeight: .infinity)
                        }
                    }
                }
                .frame(height: 22)
            }
            .frame(maxHeight: .infinity, alignment: .top)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(labelledText(title, value) + ", " + detail)
        // The card reads as one element, which hides its button; VoiceOver offers it as the card's action instead.
        .accessibilityActions {
            if let action { Button(action.title, action: action.run) }
        }
    }

    // MARK: memory by kind

    private var groupsCard: some View {
        let groups = monitor.groups
        let total = max(groups.reduce(UInt64(0)) { $0 + $1.bytes }, 1)
        return NeonCard(padding: 14) {
            VStack(alignment: .leading, spacing: 10) {
                Eyebrow(text: t(.dashByKind))
                if groups.isEmpty {
                    Text(t(.dashReading)).font(.system(size: 12)).foregroundStyle(theme.dim)
                } else {
                    ForEach(groups) { g in groupRow(g, share: Double(g.bytes) / Double(total)) }
                    if let note = MemoryWords.byKind(sum: total, used: monitor.sample?.memory?.used) {
                        Text(note).font(.system(size: 11)).foregroundStyle(theme.dim).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }

    private func groupRow(_ g: GroupSummary, share: Double) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Button {
                if expanded.contains(g.group) { expanded.remove(g.group) } else { expanded.insert(g.group) }
            } label: {
                VStack(spacing: 4) {
                    HStack(spacing: 8) {
                        Image(systemName: g.group.symbol).font(.system(size: 12)).foregroundStyle(Neon.cyan).frame(width: 16)
                        Text(g.group.title).font(.system(size: 13, weight: .medium)).foregroundStyle(theme.text)
                        Image(systemName: expanded.contains(g.group) ? "chevron.down" : "chevron.right")
                            .font(.system(size: 9, weight: .semibold)).foregroundStyle(theme.dim)
                        Spacer()
                        Text(Format.bytes(g.bytes)).font(.system(size: 12, weight: .semibold)).monospacedDigit().foregroundStyle(theme.text)
                    }
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(theme.track)
                            Capsule().fill(LinearGradient(colors: [Neon.cyan.opacity(0.5), Neon.cyan], startPoint: .leading, endPoint: .trailing))
                                .frame(width: max(4, geo.size.width * share))
                        }
                    }
                    .frame(height: 4)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if expanded.contains(g.group) {
                ForEach(g.items) { item in
                    HStack {
                        Text(appName(item.name)).lineLimit(1).truncationMode(.middle)
                        if item.processCount > 1 { Text("×" + numberText(item.processCount)).foregroundStyle(theme.dim) }
                        Spacer()
                        Text(Format.bytes(item.bytes)).monospacedDigit()
                    }
                    .font(.system(size: 11)).foregroundStyle(theme.dim).padding(.leading, 24)
                }
            }
        }
    }
}
