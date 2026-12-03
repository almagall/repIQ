import SwiftUI
import Charts

/// One lift: what it's asked for next and why, how it has moved, the last
/// few sessions as numbers, its records and how often the target was hit.
/// Everything comes from the `LiftReport` the Progress tab already built.
struct LiftDetailView: View {
    let lift: LiftReport
    let period: ProgressReport.Period

    enum Metric: String, CaseIterable, Hashable {
        case weight = "Weight", reps = "Reps", estimatedMax = "Est. max"
    }
    @State private var metric: Metric

    init(lift: LiftReport, period: ProgressReport.Period) {
        self.lift = lift
        self.period = period
        // The same measure as the tab's strength number, so the line agrees
        // with the percentage on the row that opened it. Weight and reps are
        // one tap away for anyone who'd rather read the bar.
        _metric = State(initialValue: .estimatedMax)
    }

    private var unit: String { WeightUnit.current.symbol }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: RQSpacing.xl) {
                header
                nextCard
                chartSection
                if !lift.sessions.isEmpty { recentSection }
                recordsSection
                NavigationLink {
                    LiftStoryView(exerciseId: lift.exerciseId, exerciseName: lift.exerciseName)
                } label: {
                    Text("See this lift's full story")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.rqOutline)
            }
            .padding(.horizontal, RQSpacing.screenHorizontal)
            .padding(.top, RQSpacing.sm)
            .padding(.bottom, RQSpacing.xxxl)
        }
        .rqScreenBackground()
        .navigationTitle(lift.exerciseName)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarColorScheme(.dark, for: .navigationBar)
    }

    // MARK: - Header

    private var header: some View {
        VStack(alignment: .leading, spacing: RQSpacing.xxs) {
            Text(subtitle)
                .font(RQTypography.subheadline)
                .foregroundColor(RQColors.textSecondary)
        }
        .padding(.horizontal, RQSpacing.xs)
    }

    private var subtitle: String {
        // A day named after its lift ("Overhead Press") would just repeat the title.
        var parts = lift.exerciseName.localizedCaseInsensitiveContains(lift.day.name) ? [] : [lift.day.name]
        parts.append(lift.isWave ? "5/3/1" : lift.mode == .strength ? "Strength" : "Hypertrophy")
        if let last = lift.lastTrained {
            parts.append("last trained \(last.formatted(.dateTime.month(.abbreviated).day()))")
        }
        return parts.joined(separator: " · ")
    }

    // MARK: - Next session

    @ViewBuilder
    private var nextCard: some View {
        VStack(alignment: .leading, spacing: RQSpacing.xs) {
            Text("Next session")
                .font(RQTypography.footnote)
                .foregroundColor(RQColors.textSecondary)
            if lift.isWave {
                let week = lift.waveIndex ?? 0
                let wave = WaveProgression.wave(at: week)
                Text(lift.nextTarget.map { wave.isDeload ? "\(wave.name) · \($0)" : "\(wave.name) · \($0)+" } ?? "\(wave.name) week")
                    .font(RQTypography.figureL)
                    .foregroundColor(RQColors.textPrimary)
                if let tm = lift.trainingMaxes.last {
                    Text("Week \(week + 1) of \(WaveProgression.waves.count) · training max \(LiftReport.format(tm.value)) \(unit)")
                        .font(RQTypography.subheadline)
                        .foregroundColor(RQColors.textSecondary)
                } else {
                    Text("You'll set a training max the first time you log it.")
                        .font(RQTypography.subheadline)
                        .foregroundColor(RQColors.textSecondary)
                }
            } else if let target = lift.nextTarget {
                Text(target)
                    .font(RQTypography.figureL)
                    .foregroundColor(RQColors.textPrimary)
                if let reason = lift.nextReasoning, !reason.isEmpty {
                    Text(reason)
                        .font(RQTypography.subheadline)
                        .foregroundColor(RQColors.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                Text("Log it once and the next target appears here.")
                    .font(RQTypography.body)
                    .foregroundColor(RQColors.textSecondary)
            }
        }
        .padding(RQSpacing.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .rqGlass(radius: 20, highlighted: true)
    }

    // MARK: - Chart

    private struct Point: Identifiable {
        let date: Date
        let value: Double
        var id: Date { date }
    }

    /// The period's sessions; the whole history when the period is too thin to draw.
    private var chartSessions: [LiftReport.Session] {
        lift.periodSessions.count >= 2 ? lift.periodSessions : lift.sessions
    }

    private var points: [Point] {
        if lift.isWave {
            var result = lift.trainingMaxes.map { Point(date: $0.createdAt, value: $0.value) }
            // Carry the current value to today so the last step has width.
            if let last = result.last, last.date < Date() { result.append(Point(date: Date(), value: last.value)) }
            return result
        }
        return chartSessions.compactMap { session in
            let value: Double
            switch metric {
            case .weight: value = session.bestWeight
            case .reps: value = Double(session.repsAtBest)
            case .estimatedMax: value = session.bestE1RM
            }
            return value > 0 ? Point(date: session.date, value: value) : nil
        }
    }

    @ViewBuilder
    private var chartSection: some View {
        VStack(alignment: .leading, spacing: RQSpacing.sm) {
            HStack {
                Text(lift.isWave ? "Training max" : chartTitle)
                    .font(RQTypography.footnote)
                    .foregroundColor(RQColors.textSecondary)
                Spacer()
            }
            .padding(.leading, RQSpacing.xs)

            VStack(alignment: .leading, spacing: RQSpacing.md) {
                if !lift.isWave {
                    RQSegmented(options: Metric.allCases, selection: metric, title: \.rawValue) { metric = $0 }
                }
                if drawable {
                    chart
                        .frame(height: 180)
                } else {
                    Text(lift.isWave
                         ? "The training max moves at the end of each cycle. The line starts once it has."
                         : "Sessions on two different days draw a line.")
                        .font(RQTypography.subheadline)
                        .foregroundColor(RQColors.textTertiary)
                        .frame(maxWidth: .infinity, minHeight: 80)
                }
            }
            .padding(RQSpacing.cardPadding)
            .rqGlass(radius: 20)
        }
    }

    /// Two points on the same day draw a line with nothing on its date axis.
    private var drawable: Bool {
        guard let first = points.first, let last = points.last, points.count >= 2 else { return false }
        if lift.isWave {
            return Set(lift.trainingMaxes.map(\.value)).count > 1
                && last.date.timeIntervalSince(first.date) >= 86_400
        }
        return !Calendar.current.isDate(first.date, inSameDayAs: last.date)
    }

    private var chartTitle: String {
        switch metric {
        case .weight: return "Best working weight (\(unit))"
        case .reps: return "Reps at that weight"
        case .estimatedMax: return "Estimated max (\(unit))"
        }
    }

    private var chart: some View {
        let values = points.map(\.value)
        let lo = values.min() ?? 0, hi = values.max() ?? 1
        let pad = max((hi - lo) * 0.15, metric == .reps && !lift.isWave ? 1 : 2.5)
        return Chart(points) { point in
            LineMark(x: .value("Date", point.date), y: .value("Value", point.value))
                .interpolationMethod(lift.isWave ? .stepEnd : .linear)
                .foregroundStyle(RQColors.accent)
                .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
            if !lift.isWave || point.date < Date().addingTimeInterval(-60) {
                PointMark(x: .value("Date", point.date), y: .value("Value", point.value))
                    .foregroundStyle(RQColors.accentLight)
                    .symbolSize(24)
            }
        }
        .chartYScale(domain: (lo - pad)...(hi + pad))
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                AxisValueLabel(format: .dateTime.month(.abbreviated).day())
                    .font(RQTypography.caption)
                    .foregroundStyle(RQColors.textTertiary)
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { _ in
                AxisGridLine().foregroundStyle(RQColors.glassDivider)
                AxisValueLabel()
                    .font(RQTypography.caption)
                    .foregroundStyle(RQColors.textTertiary)
            }
        }
        .rqGlow(RQColors.accent, radius: 8, opacity: 0.3)
    }

    // MARK: - Recent sessions

    private var recentSection: some View {
        VStack(alignment: .leading, spacing: RQSpacing.sm) {
            Text("Recent sessions")
                .font(RQTypography.footnote)
                .foregroundColor(RQColors.textSecondary)
                .padding(.leading, RQSpacing.xs)
            VStack(spacing: 0) {
                ForEach(Array(lift.sessions.suffix(6).reversed().enumerated()), id: \.element.id) { index, session in
                    if index > 0 { Rectangle().fill(RQColors.glassDivider).frame(height: 1) }
                    HStack(alignment: .firstTextBaseline) {
                        Text(session.date.formatted(.dateTime.month(.abbreviated).day()))
                            .font(RQTypography.subheadline)
                            .foregroundColor(RQColors.textSecondary)
                            .frame(width: 56, alignment: .leading)
                        Text(setsText(session))
                            .font(RQTypography.body)
                            .foregroundColor(RQColors.textPrimary)
                            .lineLimit(2)
                        Spacer(minLength: RQSpacing.sm)
                        if session.graded > 0 {
                            RQTag(
                                text: "\(session.hit)/\(session.graded) hit",
                                tint: session.hit == session.graded ? RQColors.stateAdvancing : RQColors.stateHolding
                            )
                        }
                    }
                    .padding(.vertical, RQSpacing.sm)
                }
            }
            .padding(.horizontal, RQSpacing.lg)
            .padding(.vertical, RQSpacing.xs)
            .rqGlass(radius: 20)
        }
    }

    /// "185 × 8, 8, 7" when every set shares a weight; otherwise each set.
    private func setsText(_ session: LiftReport.Session) -> String {
        let sets = session.sets
        guard let first = sets.first else { return "" }
        if sets.allSatisfy({ abs($0.weight - first.weight) < 0.01 }) {
            let reps = sets.map { "\($0.reps)" }.joined(separator: ", ")
            return first.weight > 0 ? "\(LiftReport.format(first.weight)) × \(reps)" : "\(reps) reps"
        }
        return sets.map { "\(LiftReport.format($0.weight))×\($0.reps)" }.joined(separator: ", ")
    }

    // MARK: - Records and adherence

    private var recordsSection: some View {
        let all = lift.sessions
        let heaviest = all.max { $0.bestWeight < $1.bestWeight }
        let bestE1RM = all.map(\.bestE1RM).max() ?? 0
        let graded = lift.periodSessions.reduce(0) { $0 + $1.graded }
        let hit = lift.periodSessions.reduce(0) { $0 + $1.hit }
        var items: [RQStatStrip.Item] = []
        if let heaviest, heaviest.bestWeight > 0 {
            items.append(.init(label: "Heaviest", value: "\(LiftReport.format(heaviest.bestWeight)) × \(heaviest.repsAtBest)"))
        }
        if bestE1RM > 0, lift.mode == .strength || lift.isWave {
            items.append(.init(label: "Est. max", value: "\(LiftReport.format(bestE1RM.rounded()))"))
        }
        items.append(.init(
            label: "Targets hit",
            value: graded > 0 ? "\(hit) of \(graded)" : "—",
            tint: graded > 0 ? RQColors.textPrimary : RQColors.textTertiary
        ))
        return VStack(alignment: .leading, spacing: RQSpacing.sm) {
            Text("Best sets and targets hit")
                .font(RQTypography.footnote)
                .foregroundColor(RQColors.textSecondary)
                .padding(.leading, RQSpacing.xs)
            RQStatStrip(items: items)
        }
    }
}
