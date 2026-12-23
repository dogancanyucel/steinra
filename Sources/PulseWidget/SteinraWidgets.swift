import SwiftUI
import WidgetKit
import PulseWidgetData

// T48: Steinra's desktop widgets (DECISIONS 2026-11-21). A sandboxed extension that only reads the status file Steinra
// writes into the app group (`WidgetStatus`); it measures nothing itself. Built by SwiftPM and packed into
// Contents/PlugIns by scripts/bundle.sh — the target links with `-e _NSExtensionMain` (Package.swift; LESSONS
// 2026-11-21: without it macOS lists the widget but its process dies and the gallery shows nothing).
// Its gallery names are looked up in the extension's own Localizable.strings (strings.py bundle), so they follow the
// Mac's language; the status lines follow Steinra's, as Steinra wrote them.

struct StatusEntry: TimelineEntry {
    let date: Date
    /// nil: Steinra never wrote one this widget can reach.
    let status: WidgetStatus?
    /// The numbers may no longer be the Mac's at this entry's own moment (T196).
    var isOld: Bool { status?.isOld(at: date) ?? false }
}

struct StatusProvider: TimelineProvider {
    static func read() -> WidgetStatus? {
        guard let folder = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: WidgetStatus.appGroup),
              let data = try? Data(contentsOf: folder.appendingPathComponent(WidgetStatus.fileName)) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        return try? decoder.decode(WidgetStatus.self, from: data)
    }

    func placeholder(in context: Context) -> StatusEntry { StatusEntry(date: .now, status: nil) }

    func getSnapshot(in context: Context, completion: @escaping (StatusEntry) -> Void) {
        completion(StatusEntry(date: .now, status: Self.read()))
    }

    /// Steinra asks for a redraw when something the owner acts on changes (`WidgetPacing`); this is the fallback when
    /// it is not running — macOS may wait longer, it never redraws sooner than its budget allows. The moment the numbers
    /// turn old is an entry of its own, so the widget greys then even when macOS does not ask again.
    func getTimeline(in context: Context, completion: @escaping (Timeline<StatusEntry>) -> Void) {
        let now = Date.now, status = Self.read()
        completion(Timeline(entries: (status?.drawDates(now: now) ?? [now]).map { StatusEntry(date: $0, status: status) },
                            policy: .after(now.addingTimeInterval(15 * 60))))
    }
}

extension WidgetStatus.Pressure {
    /// The menu bar's colours for the same states (green, amber, red); grey while unknown.
    var colour: Color {
        switch self {
        case .normal: .green
        case .warning: .orange
        case .critical: .red
        case .unknown: .secondary
        }
    }
}

/// Shown until Steinra writes its first status, or when this build reaches no app group.
struct NoStatusView: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Image(systemName: "gauge.with.dots.needle.67percent").font(.title3).foregroundStyle(.secondary)
            Text("widgetNoData").font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

/// When the status was written: macOS redraws on its own budget, so the time is always on the widget, with its day once the
/// numbers are old ("16:58" beside yesterday's numbers read as today's).
struct WrittenLine: View {
    let status: WidgetStatus
    let isOld: Bool
    var body: some View {
        Label(isOld ? status.writtenDayText ?? status.writtenText : status.writtenText, systemImage: "clock")
            .font(.caption2).foregroundStyle(.secondary).labelStyle(.titleAndIcon)
    }
}

extension WidgetStatus {
    /// The dot's and the pressure's colour: a state the Mac may no longer be in is grey, as one never read.
    func colour(isOld: Bool) -> Color { isOld ? .secondary : pressure.colour }
}

struct SmallView: View {
    let status: WidgetStatus
    let isOld: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Circle().fill(status.colour(isOld: isOld)).frame(width: 8, height: 8)
                Text(status.memoryTitle).font(.headline)
            }
            Spacer(minLength: 0)
            Text(status.memoryFree).font(.system(size: 28, weight: .semibold, design: .rounded)).monospacedDigit()
                .foregroundStyle(isOld ? .secondary : .primary).minimumScaleFactor(0.6).lineLimit(1)
            Text(status.pressureText).font(.caption).foregroundStyle(status.colour(isOld: isOld)).lineLimit(1)
            WrittenLine(status: status, isOld: isOld)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

struct MediumView: View {
    let status: WidgetStatus
    let isOld: Bool
    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Circle().fill(status.colour(isOld: isOld)).frame(width: 8, height: 8)
                    Text(status.memoryTitle).font(.headline)
                }
                Text(status.memoryLine).font(.caption).foregroundStyle(isOld ? .secondary : .primary).lineLimit(2)
                if let disk = status.diskLine { Text(disk).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                Text(status.slowLine).font(.caption2).foregroundStyle(.secondary).lineLimit(3)
                Spacer(minLength: 0)
                WrittenLine(status: status, isOld: isOld)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            VStack(alignment: .leading, spacing: 4) {
                Text(status.jobsTitle).font(.headline)
                ForEach(Array(status.jobLines.enumerated()), id: \.offset) { _, line in
                    Text(line).font(.caption).foregroundStyle(isOld ? .secondary : .primary).lineLimit(2)
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .accessibilityElement(children: .combine)
    }
}

struct MemoryWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WidgetStatus.smallKind, provider: StatusProvider()) { entry in
            Group {
                if let s = entry.status { SmallView(status: s, isOld: entry.isOld) } else { NoStatusView() }
            }
            .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("cardMemory")
        .description("widgetSmallDescription")
        .supportedFamilies([.systemSmall])
    }
}

struct MacAndJobsWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WidgetStatus.mediumKind, provider: StatusProvider()) { entry in
            Group {
                if let s = entry.status { MediumView(status: s, isOld: entry.isOld) } else { NoStatusView() }
            }
            .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("widgetMediumName")
        .description("widgetMediumDescription")
        .supportedFamilies([.systemMedium])
    }
}

@main
struct SteinraWidgets: WidgetBundle {
    var body: some Widget {
        MemoryWidget()
        MacAndJobsWidget()
    }
}
