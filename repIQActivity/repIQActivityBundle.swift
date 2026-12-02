import WidgetKit
import SwiftUI

@main
struct repIQActivityBundle: WidgetBundle {
    var body: some Widget {
        repIQActivityLiveActivity()
        repIQHomeWidget()
    }
}

// MARK: - Home Screen Widget
//
// Reads a snapshot of the user's training state from the App Group's shared
// `UserDefaults` and renders a glanceable summary. Data is push-based —
// `WidgetService.sync(_:)` in the main app refreshes the timeline whenever
// dashboard or workout state changes.

private enum WidgetKeys {
    static let appGroupSuite = "group.com.repiq.shared"
    static let weeklyWorkingSetCount = "widget_weeklyWorkingSetCount"
    static let lastWorkoutDate = "widget_lastWorkoutDate"
    static let lastPRSummary = "widget_lastPRSummary"
}

private struct WidgetEntry: TimelineEntry {
    let date: Date
    let weeklyWorkingSetCount: Int
    let lastWorkoutDate: Date?
    let lastPRSummary: String?

    static let placeholder = WidgetEntry(
        date: Date(),
        weeklyWorkingSetCount: 42,
        lastWorkoutDate: Date().addingTimeInterval(-86_400),
        lastPRSummary: "Bench Press 225×8"
    )
}

private struct WidgetProvider: TimelineProvider {
    private static let defaults = UserDefaults(suiteName: WidgetKeys.appGroupSuite)

    private func currentEntry() -> WidgetEntry {
        let d = Self.defaults
        return WidgetEntry(
            date: Date(),
            weeklyWorkingSetCount: d?.integer(forKey: WidgetKeys.weeklyWorkingSetCount) ?? 0,
            lastWorkoutDate: d?.object(forKey: WidgetKeys.lastWorkoutDate) as? Date,
            lastPRSummary: d?.string(forKey: WidgetKeys.lastPRSummary)
        )
    }

    func placeholder(in context: Context) -> WidgetEntry { .placeholder }

    func getSnapshot(in context: Context, completion: @escaping (WidgetEntry) -> Void) {
        completion(context.isPreview ? .placeholder : currentEntry())
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<WidgetEntry>) -> Void) {
        // The main app calls `WidgetCenter.shared.reloadAllTimelines()` whenever
        // anything changes, so we can keep this static. The 1-hour refresh is
        // a safety net for ambient relative-date strings ("2 hours ago") that
        // would otherwise drift if the user never opens the app.
        let next = Calendar.current.date(byAdding: .hour, value: 1, to: Date()) ?? Date()
        completion(Timeline(entries: [currentEntry()], policy: .after(next)))
    }
}

struct repIQHomeWidget: Widget {
    let kind: String = "repIQHomeWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: WidgetProvider()) { entry in
            WidgetEntryView(entry: entry)
                .containerBackground(for: .widget) {
                    // RQScreenBackground: repIQ navy falling into near-black.
                    LinearGradient(
                        colors: [Color(red: 0.043, green: 0.153, blue: 0.251), Color(red: 0.027, green: 0.043, blue: 0.063)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                }
        }
        .configurationDisplayName("repIQ")
        .description("Sets this week, when you last trained, and your last PR.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

private struct WidgetEntryView: View {
    @Environment(\.widgetFamily) private var family
    let entry: WidgetEntry

    var body: some View {
        switch family {
        case .systemSmall:  SmallWidgetView(entry: entry)
        case .systemMedium: MediumWidgetView(entry: entry)
        default:            SmallWidgetView(entry: entry)
        }
    }
}

// MARK: - Layouts

// Manual mirror of RQColors (accent #00AAFF, accentLight #38C8FF, text) — the
// widget target cannot see the main app's Design/ files, so Theme.swift
// changes must be hand-copied here and in repIQActivityLiveActivity.swift.
private let widgetAccent = Color(red: 0.0, green: 0.667, blue: 1.0)
private let widgetAccentLight = Color(red: 0.22, green: 0.784, blue: 1.0)
private let widgetTextPrimary = Color(red: 0.918, green: 0.949, blue: 0.973)
private let widgetTextSecondary = Color(red: 0.498, green: 0.576, blue: 0.651)
private let widgetTextTertiary = Color(red: 0.365, green: 0.439, blue: 0.514)

/// Working sets this week — the headline number. (This was a streak until
/// streaks were removed for v1; nothing writes one any more.)
private struct WeeklySetsBlock: View {
    let count: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("This week")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(widgetTextSecondary)
            Text("\(count)")
                .font(.system(size: 44, weight: .light).monospacedDigit())
                .foregroundStyle(widgetTextPrimary)
                .shadow(color: widgetAccent.opacity(0.35), radius: 10)
                .minimumScaleFactor(0.6)
            Text(count == 1 ? "working set" : "working sets")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(widgetAccentLight)
        }
    }
}

private struct LastTrainedLine: View {
    let date: Date?

    var body: some View {
        if let date {
            VStack(alignment: .leading, spacing: 1) {
                Text("Last trained")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(widgetTextTertiary)
                Text(date, style: .relative)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(widgetTextSecondary)
            }
        } else {
            Text("Tap to start your first workout")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(widgetTextTertiary)
                .lineLimit(2)
        }
    }
}

private struct SmallWidgetView: View {
    let entry: WidgetEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            WeeklySetsBlock(count: entry.weeklyWorkingSetCount)
            Spacer(minLength: 0)
            LastTrainedLine(date: entry.lastWorkoutDate)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

private struct MediumWidgetView: View {
    let entry: WidgetEntry

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 0) {
                WeeklySetsBlock(count: entry.weeklyWorkingSetCount)
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, alignment: .topLeading)

            Rectangle()
                .fill(Color.white.opacity(0.07))
                .frame(width: 1)

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Image(systemName: "trophy.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(widgetAccentLight)
                    Text("Last PR")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(widgetTextSecondary)
                }
                Text(entry.lastPRSummary ?? "No PRs yet")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(entry.lastPRSummary == nil ? widgetTextSecondary : widgetTextPrimary)
                    .minimumScaleFactor(0.7)
                    .lineLimit(2)
                Spacer(minLength: 0)
                LastTrainedLine(date: entry.lastWorkoutDate)
            }
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

#Preview(as: .systemSmall) {
    repIQHomeWidget()
} timeline: {
    WidgetEntry.placeholder
    WidgetEntry(date: Date(), weeklyWorkingSetCount: 0, lastWorkoutDate: nil, lastPRSummary: nil)
}

#Preview(as: .systemMedium) {
    repIQHomeWidget()
} timeline: {
    WidgetEntry.placeholder
}
