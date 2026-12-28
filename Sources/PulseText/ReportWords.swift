import Foundation
import PulseCore

/// The weekly report's words (M5), from the facts `WeeklyReportBuilder` keeps: each idea's line, the notes, and the
/// saved Markdown. The saved file is written in the app's language at the time it is saved.
extension AppGroup {
    public var title: String {
        switch self {
        case .browsers: t(.groupBrowsers)
        case .electron: t(.groupElectron)
        case .claude: t(.groupClaude)
        case .pythonAI: t(.groupPythonAI)
        case .blenderUnreal: t(.groupBlenderUnreal)
        case .xcode: t(.groupXcode)
        case .apps: t(.groupApps)
        case .system: t(.groupSystem)
        }
    }
}

/// A process or app name as the lists show it: the memory no readable process holds has its own words, and so have WebKit's
/// helpers ("com.apple.WebKit.WebContent" in an alert kept before 2026-12-22).
public func appName(_ name: String) -> String {
    name == RunningList.remainderName ? t(.groupKernelAndRoot) : name.hasPrefix(Grouper.webContent) ? t(.appWebContent) : name
}

extension AlertKind {
    public var title: String { title(.current) }

    public func title(_ system: HostSystem) -> String {
        switch self {
        case .pressure: t(.alertKindPressure)
        case .disk: t(system == .windows ? .alertKindDiskWindows : .alertKindDisk)
        case .jobMemory: t(.alertKindJobMemory)
        case .jobTime: t(.alertKindJobTime)
        case .leak: t(.alertKindLeak)
        case .timedJob: t(.alertKindTimedJob)
        case .stuckReporter: t(.alertKindStuck)
        case .memoryWait: t(.alertKindMemoryWait)
        case .systemCrash: t(.alertKindCrash)
        case .selftest: t(.alertKindTest)
        }
    }
}

extension WeeklyReport.Idea {
    public var what: String { what(.current) }
    public var counter: String { counter(.current) }

    /// Windows names its own disk and its own caches (T51).
    public func what(_ system: HostSystem) -> String {
        switch kind {
        case .closeGroup(let g, let held, _, _, _):
            tf(.ideaCloseWhat, ["group": g.title, "size": Format.gigabytes(held)])
        case .scanDisk:
            tf(system == .windows ? .ideaScanWhatWindows : .ideaScanWhat,
               ["percent": percentText(Int(WeeklyReportBuilder.diskFreeFractionToRecommend * 100))])
        case .cleanCaches: t(system == .windows ? .ideaCachesWhatWindows : .ideaCachesWhat)
        }
    }

    /// "ESTIMATE: up to 6.2 GB freed; pressure was red for 40 min" — tagged measured or estimated.
    public var gain: String {
        var parts: [String]
        switch kind {
        case .closeGroup(_, let held, let red, let swap, let alerts):
            parts = [tf(.ideaCloseGain, ["size": Format.gigabytes(held)])]
            // The swap alone can bring the idea: "red for 0 min" said nothing.
            if red > 0 { parts.append(tf(.ideaCloseRed, ["time": Format.minutes(red)])) }
            if let swap { parts.append(tf(.ideaCloseSwap, ["size": Format.gigabytes(swap)])) }
            if alerts > 0 { parts.append(tf(.ideaCloseAlerts, ["count": numberText(alerts)])) }
        case .scanDisk:
            parts = [t(.ideaScanGain)]
        case .cleanCaches(let gb, let growth, let period, _):
            parts = [tf(.ideaCachesGain, ["size": Format.gigabytes(gb)])]
            if let growth, let period {
                let size = Format.gigabytes(growth)
                switch period {
                case .thisWeek: parts.append(tf(.ideaCachesGrowthWeek, ["size": size]))
                case .overTheLast(let s), .recorded(let s):
                    parts.append(tf(.ideaCachesGrowthSpan, ["size": size, "time": Format.duration(s)]))
                }
            }
        }
        return labelledText(t(measured ? .ideaMeasured : .ideaEstimate), parts.joined(separator: "; "))
    }

    public var cost: String {
        switch kind {
        case .closeGroup: t(.ideaCloseCost)
        case .scanDisk: t(.ideaScanCost)
        case .cleanCaches: t(.ideaCachesCost)
        }
    }

    public var effort: String {
        switch kind {
        case .closeGroup: t(.ideaCloseEffort)
        // 52 s of twenty categories on the owner's Mac (2026-12-15), 89 s of eighteen on his laptop (2026-12-20).
        case .scanDisk: tf(.ideaScanEffort, ["time": Format.duration(60)])
        case .cleanCaches: t(.ideaCachesEffort)
        }
    }

    /// Windows weighs closing an app against its page file, not swap (T51).
    public func counter(_ system: HostSystem) -> String {
        switch kind {
        case .closeGroup(let g, _, _, _, _):
            tf(system == .windows ? .ideaCloseCounterWindows : .ideaCloseCounter, ["group": g.title])
        case .scanDisk: t(.ideaScanCounter)
        case .cleanCaches(_, _, _, let free):
            free.flatMap { wholeNumber($0 * 100) }.map { tf(.ideaCachesCounterFree, ["percent": percentText($0)]) }
                ?? t(.ideaCachesCounterUnread)
        }
    }
}

extension WeeklyReport.Note {
    public var text: String {
        switch self {
        case .unreadableLines(let n): tf(.reportNoteUnreadable, ["count": numberText(n)])
        case .fewHoursRecorded(let h):
            tf(.reportNoteFewHours, ["time": Format.duration(h * 3600), "day": Format.duration(86_400)])
        case .noScan(let unreadable): t(unreadable ? .reportNoScanUnreadable : .reportNoScan)
        }
    }
}

extension WeeklyReport {
    /// A scan record's category by its key: the Clean up disk page of the system that saved it names it (the two
    /// systems' categories are different enums; npm and pip share their words). An unknown key stays as written.
    public static func categoryTitle(_ key: String, _ system: HostSystem) -> String {
        system == .windows ? WinDiskCategory(rawValue: key)?.title ?? key : DiskCategory(rawValue: key)?.title ?? key
    }

    /// What the disk section says without a readable scan — for the saved file and the page alike.
    public var noScanText: String { Note.noScan(unreadable: disk.unreadableScans > 0).text }

    /// What the ideas section says when it has none. "Nothing crossed a line" only when every rule ran: with 7.5 h
    /// recorded the memory rules had not, and the page said it anyway (owner, 2026-11-14).
    public var noIdeaText: String {
        guard memoryJudged else { return tf(.reportNoIdeaYet, ["day": Format.duration(86_400)]) }
        switch recordedPeriod {
        case .thisWeek: return t(.reportNoIdeaWeek)
        case .recorded(let s), .overTheLast(let s): return tf(.reportNoIdeaSpan, ["time": Format.duration(s)])
        }
    }

    /// "None this week" / "None in the 7 hr, 30 min recorded" — the alerts watched only while the app ran.
    public var noAlertText: String {
        switch recordedPeriod {
        case .thisWeek: t(.reportAlertsNoneWeek)
        case .recorded(let s), .overTheLast(let s): tf(.reportAlertsNoneSpan, ["time": Format.duration(s)])
        }
    }

    /// "Used space change this week: +1.0 GB"; nil without a growth.
    public var usedChangeText: String? {
        guard let gr = disk.usedGrowthGB, let period = diskGrowthPeriod else { return nil }
        let change = (gr >= 0 ? "+" : "−") + Format.gigabytes(abs(gr))
        switch period {
        case .thisWeek: return tf(.reportUsedChangeWeek, ["change": change])
        case .overTheLast(let s), .recorded(let s): return tf(.reportUsedChangeSpan, ["time": Format.duration(s), "change": change])
        }
    }

    /// "Health 100 % → 99 %, cycles 13 → 15 this week"; nil without two battery readings (or without a battery).
    public var batteryText: String? {
        guard let b = battery, let period = batteryPeriod else { return nil }
        var args = ["from": Format.percent(b.firstHealth), "to": Format.percent(b.lastHealth),
                    "cyclesFrom": b.firstCycles.map { numberText($0) } ?? "—",
                    "cyclesTo": b.lastCycles.map { numberText($0) } ?? "—"]
        // A battery that counts no cycles (the laptop's reports 0, which Windows' rule reads as unknown) gets the line
        // without them: "cycles — → —" every week said nothing (T51, 2026-11-28).
        let counts = b.firstCycles != nil || b.lastCycles != nil
        switch period {
        case .thisWeek: return tf(counts ? .reportBatteryWeek : .reportBatteryNoCyclesWeek, args)
        case .overTheLast(let s), .recorded(let s):
            args["time"] = Format.duration(s)
            return tf(counts ? .reportBatterySpan : .reportBatteryNoCyclesSpan, args)
        }
    }

    /// T94: the heat card's title: the Mac's SoC dies; Windows' hottest sensor is the PC's Temperature (T116), as its
    /// strip and History name it.
    public static func heatTitle(_ system: HostSystem = .current) -> String {
        t(system == .windows ? .cardTemperature : .cardSoC)
    }

    /// T94: "Hottest 102 °C; at 99 °C or hotter for 14 min (of 6 d read)"; nil until a die (Windows: a sensor) was read.
    public var heatText: String? {
        heat.map { h in
            tf(.reportHeat, ["celsius": Format.celsius(h.maxC), "hot": Format.celsius(Heat.hotAt),
                             "minutes": Format.minutes(h.hotMinutes), "read": Format.minutes(h.minutes)])
        }
    }

    /// The saved file and the "Copy" text: §D lines with the owner's ticks as [x]. Dates stay ISO (2026-11-14 06:43) in
    /// every language: the file is a record, sorted and compared by its date.
    /// - system: Windows records no swap and has no yellow pressure, so its memory lines leave them out; its disk
    ///   categories, alerts and ideas take its own names (T51).
    public func markdown(ticked: Set<String> = [], calendar: Calendar = .current, system: HostSystem = .current) -> String {
        let df = DateFormatter()
        df.calendar = MinuteLog.dayCalendar(calendar)
        df.timeZone = calendar.timeZone
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "yyyy-MM-dd HH:mm"
        var out = "# " + tf(.reportHeading, ["app": ThisApp.name, "week": WeeklyReport.weekID(to)]) + "\n\n"
        let share = Int((Double(minutes) / Double(WeeklyReport.windowDays * 1440) * 100).rounded())
        out += tf(.reportRecorded, ["from": df.string(from: from), "to": df.string(from: to),
                                    "span": Format.minutes(minutes), "percent": percentText(share)]) + "\n\n"

        out += "## " + t(.reportMemory) + "\n"
        func gb(_ v: Double?) -> String { v.map { Format.gigabytes($0) } ?? t(.reportNotRecorded) }
        if system == .windows {
            out += "- " + tf(.reportUsedP95Windows, ["used": gb(memory.p95UsedGB)]) + "\n"
            out += "- " + tf(.reportPressureWindows, ["red": Format.minutes(memory.redMinutes),
                                                      "read": Format.minutes(memory.pressureMinutes)]) + "\n"
        } else {
            out += "- " + tf(.reportUsedP95, ["used": gb(memory.p95UsedGB), "swap": gb(memory.maxSwapGB)]) + "\n"
            out += "- " + tf(.reportPressure, ["red": Format.minutes(memory.redMinutes), "yellow": Format.minutes(memory.yellowMinutes),
                                               "read": Format.minutes(memory.pressureMinutes)]) + "\n"
        }
        if groups.isEmpty { out += "- " + t(.reportGroupsNone) + "\n" }
        for g in groups.prefix(5) {
            out += "- " + tf(.reportGroupLine, ["group": g.group.title, "p95": Format.gigabytes(g.p95GB),
                                                "max": Format.gigabytes(g.maxGB)]) + "\n"
        }

        out += "\n## " + t(.reportDisk) + "\n"
        if let f = disk.freeGB, let total = disk.totalGB {
            out += "- " + tf(.reportFree, ["free": Format.gigabytes(f, digits: 0), "total": Format.gigabytes(total, digits: 0)]) + "\n"
        } else {
            out += "- " + t(.reportFreeUnknown) + "\n"
        }
        if let change = usedChangeText { out += "- " + change + "\n" }
        if let s = disk.lastScan {
            out += "- " + tf(.reportLastScan, ["date": df.string(from: Date(timeIntervalSince1970: s.t))]) + "\n"
            for (k, v) in s.bytes.sorted(by: { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }).prefix(6) {
                var line = "  - " + labelledText(WeeklyReport.categoryTitle(k, system), Format.diskBytes(v))
                if let d = disk.scanGrowth[k], d != 0 {
                    let change = (d > 0 ? "+" : "−") + Format.diskBytes(d.magnitude)
                    line += " " + tf(.reportSinceScanBefore, ["change": change])
                }
                out += line + "\n"
            }
        } else {
            out += "- " + noScanText + "\n"
        }

        if let line = batteryText { out += "\n## " + t(.cardBattery) + "\n- " + line + "\n" }
        if let line = heatText { out += "\n## " + Self.heatTitle(system) + "\n- " + line + "\n" }

        out += "\n## " + t(.reportAlerts) + "\n"
        out += alerts.values.reduce(0, +) == 0 ? "- " + noAlertText + "\n"
            : alerts.sorted { $0.key.rawValue < $1.key.rawValue }
                .map { "- " + labelledText($0.key.title(system), numberText($0.value)) + "\n" }.joined()

        out += "\n## " + tf(.reportIdeas, ["app": ThisApp.name]) + "\n"
        if ideas.isEmpty { out += noIdeaText + "\n" }
        for (n, i) in ideas.enumerated() {
            out += "\(n + 1). [\(ticked.contains(i.id) ? "x" : " ")] \(i.what(system)) — " + labelledText(t(.ideaGain), i.gain)
            out += " — " + labelledText(t(.ideaCost), i.cost) + " — " + labelledText(t(.ideaEffort), i.effort)
            out += " — " + labelledText(t(.ideaRecommend), t(i.recommend ? .ideaYes : .ideaNo)) + "\n"
            out += "   " + labelledText(t(.ideaCounter), i.counter(system)) + "\n"
        }
        for n in notes { out += "\n_" + n.text + "_\n" }
        return out
    }
}
