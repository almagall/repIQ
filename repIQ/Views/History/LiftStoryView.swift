import SwiftUI
import Supabase

/// A lift's whole history, told with the engine's side: every session, what
/// it changed for next time and why, training max moves and time away.
/// Spans every program and day the lift has been on.
struct LiftStoryView: View {
    let exerciseId: UUID
    let exerciseName: String

    @State private var data: LiftStoryData?
    @State private var dayFilter: UUID?
    @State private var failed = false
    @State private var detailViewModel = ProgressDashboardViewModel()

    private let service = LiftStoryService()
    private var unit: String { WeightUnit.current.symbol }

    var body: some View {
        Group {
            if let data {
                content(LiftStory.build(data, dayFilter: dayFilter))
            } else if failed {
                EmptyStateView(
                    icon: "wifi.exclamationmark",
                    title: "Couldn't load this lift",
                    message: "Check your connection and pull to try again."
                )
            } else {
                ProgressView()
                    .progressViewStyle(CircularProgressViewStyle(tint: RQColors.accent))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .rqScreenBackground()
        .navigationTitle(exerciseName)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarColorScheme(.dark, for: .navigationBar)
        .task { await load() }
        .refreshable { await load() }
        .onReceive(NotificationCenter.default.publisher(for: .workoutDataChanged)) { _ in
            Task { await load() }
        }
    }

    private func load() async {
        guard let userId = supabase.auth.currentUser?.id else { return }
        do {
            data = try await service.fetch(userId: userId, exerciseId: exerciseId)
            failed = false
        } catch {
            // Keep what's on screen; only an empty screen shows the error.
            failed = data == nil
        }
    }

    // MARK: - Layout

    @ViewBuilder
    private func content(_ story: LiftStory) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: RQSpacing.xl) {
                if story.isEmpty && dayFilter == nil {
                    EmptyStateView(
                        icon: "book.closed",
                        title: "No sessions yet",
                        message: "Log \(exerciseName) once and its story starts here."
                    )
                } else {
                    header(story)
                    if story.days.count > 1 { dayPicker(story) }
                    if !story.nextTargets.isEmpty { nextCard(story) }
                    stats(story)
                    ForEach(story.months) { month in
                        monthSection(month)
                    }
                }
            }
            .padding(.horizontal, RQSpacing.screenHorizontal)
            .padding(.top, RQSpacing.sm)
            .padding(.bottom, RQSpacing.xxxl)
        }
    }

    // MARK: - Header

    private func header(_ story: LiftStory) -> some View {
        VStack(alignment: .leading, spacing: RQSpacing.xs) {
            if let first = story.firstDate {
                Text("Since \(first.formatted(.dateTime.month(.abbreviated).year())) · \(story.sessionCount) session\(story.sessionCount == 1 ? "" : "s")")
                    .font(RQTypography.subheadline)
                    .foregroundColor(RQColors.textSecondary)
            }
            if let change = story.change {
                HStack(alignment: .firstTextBaseline, spacing: RQSpacing.sm) {
                    Text(change.isReps
                         ? "\(Int(change.from)) → \(Int(change.to)) reps"
                         : "\(LiftReport.format(change.from.rounded())) → \(LiftReport.format(change.to.rounded()))")
                        .font(RQTypography.figureL)
                        .foregroundColor(RQColors.textPrimary)
                    if abs(change.percent) >= 0.5 {
                        Text("\(change.percent > 0 ? "+" : "")\(Int(change.percent.rounded()))%")
                            .font(RQTypography.headline)
                            .foregroundColor(change.percent > 0 ? RQColors.stateAdvancing : RQColors.stateBacking)
                    }
                }
                Text(change.isReps ? "Best set, first session to latest" : "Estimated max (\(unit)), first session to latest")
                    .font(RQTypography.caption)
                    .foregroundColor(RQColors.textTertiary)
            }
        }
        .padding(.horizontal, RQSpacing.xs)
    }

    private struct DayOption: Hashable {
        let id: UUID?
        let name: String
    }

    @ViewBuilder
    private func dayPicker(_ story: LiftStory) -> some View {
        let options = [DayOption(id: nil, name: "All days")] + story.days.map { DayOption(id: $0.id, name: $0.name) }
        let selected = options.first { $0.id == dayFilter } ?? options[0]
        let select = { (option: DayOption) in
            withAnimation(.easeInOut(duration: 0.2)) { dayFilter = option.id }
        }
        if options.count <= 3 {
            RQSegmented(options: options, selection: selected, title: \.name, onSelect: select)
        } else {
            // Segments get too narrow for day names past three.
            Menu {
                ForEach(options, id: \.self) { option in
                    Button(option.name) { select(option) }
                }
            } label: {
                HStack(spacing: 6) {
                    Text(selected.name)
                        .font(RQTypography.callout)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 11, weight: .semibold))
                }
                .foregroundColor(RQColors.accentInk)
                .padding(.horizontal, RQSpacing.md)
                .padding(.vertical, RQSpacing.sm)
                .rqGlass(radius: 14)
            }
        }
    }

    private func nextCard(_ story: LiftStory) -> some View {
        VStack(alignment: .leading, spacing: RQSpacing.sm) {
            Text("Next time")
                .font(RQTypography.footnote)
                .foregroundColor(RQColors.textSecondary)
            ForEach(story.nextTargets) { next in
                HStack(alignment: .firstTextBaseline) {
                    Text(next.text)
                        .font(story.nextTargets.count == 1 ? RQTypography.figureL : RQTypography.figureM)
                        .foregroundColor(RQColors.textPrimary)
                    Spacer(minLength: RQSpacing.sm)
                    if dayFilter == nil && (story.nextTargets.count > 1 || story.days.count > 1) {
                        Text(next.dayName)
                            .font(RQTypography.caption)
                            .foregroundColor(RQColors.accentInk)
                    }
                }
            }
        }
        .padding(RQSpacing.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .rqGlass(radius: 20, highlighted: true)
    }

    private func stats(_ story: LiftStory) -> some View {
        var items: [RQStatStrip.Item] = []
        if let heaviest = story.heaviest, heaviest.weight > 0 {
            items.append(.init(label: "Heaviest", value: "\(LiftReport.format(heaviest.weight)) × \(heaviest.reps)"))
        }
        let (hit, graded) = story.targetsHit
        items.append(.init(
            label: "Targets hit",
            value: graded > 0 ? "\(hit) of \(graded)" : "—",
            tint: graded > 0 ? RQColors.textPrimary : RQColors.textTertiary
        ))
        items.append(.init(label: "Sessions", value: "\(story.sessionCount)"))
        return RQStatStrip(items: items)
    }

    // MARK: - Story

    private func monthSection(_ month: LiftStory.Month) -> some View {
        VStack(alignment: .leading, spacing: RQSpacing.sm) {
            Text(month.start.formatted(.dateTime.month(.wide).year()))
                .font(RQTypography.footnote)
                .foregroundColor(RQColors.textSecondary)
                .padding(.leading, RQSpacing.xs)
            VStack(alignment: .leading, spacing: 0) {
                ForEach(month.events) { event in
                    eventRow(event)
                }
            }
            .background(alignment: .leading) {
                // The rail the dots sit on.
                Rectangle()
                    .fill(RQColors.glassDivider)
                    .frame(width: 1)
                    .padding(.leading, 5)
                    .padding(.vertical, RQSpacing.lg)
            }
            .padding(.horizontal, RQSpacing.md)
            .padding(.vertical, RQSpacing.xs)
            .rqGlass(radius: 20)
        }
    }

    @ViewBuilder
    private func eventRow(_ event: LiftStory.Event) -> some View {
        switch event {
        case .session(let session):
            NavigationLink {
                SessionDetailView(viewModel: detailViewModel, sessionId: session.id)
            } label: {
                sessionRow(session)
            }
            .buttonStyle(.plain)
        case .trainingMax(let change):
            timelineRow(dot: color(change.tone), filled: true) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(change.date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()))
                        .font(RQTypography.caption)
                        .foregroundColor(RQColors.textTertiary)
                    Text(change.headline)
                        .font(RQTypography.callout)
                        .foregroundColor(RQColors.textPrimary)
                    if let detail = change.detail {
                        Text(detail)
                            .font(RQTypography.footnote)
                            .foregroundColor(RQColors.textSecondary)
                    }
                }
            }
        case .restart(_, let date, let headline):
            timelineRow(dot: RQColors.accentLight, filled: true) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()))
                        .font(RQTypography.caption)
                        .foregroundColor(RQColors.textTertiary)
                    Text(headline)
                        .font(RQTypography.callout)
                        .foregroundColor(RQColors.accentInk)
                }
            }
        case .gap(_, _, let days):
            timelineRow(dot: RQColors.textTertiary, filled: false) {
                Text(days >= 28 ? "\(days / 7) weeks away" : "\(days) days away")
                    .font(RQTypography.footnote)
                    .foregroundColor(RQColors.textTertiary)
            }
        }
    }

    private func sessionRow(_ session: LiftStory.Session) -> some View {
        timelineRow(dot: session.record != nil ? RQColors.accentLight : RQColors.textSecondary, filled: true) {
            VStack(alignment: .leading, spacing: RQSpacing.xs) {
                HStack(spacing: RQSpacing.xs) {
                    Text(dateLine(session))
                        .font(RQTypography.caption)
                        .foregroundColor(RQColors.textTertiary)
                        .lineLimit(1)
                    Spacer(minLength: RQSpacing.xs)
                    if let record = session.record {
                        RQTag(text: record.label, tint: RQColors.accentLight)
                    }
                    if session.graded > 0 {
                        RQTag(
                            text: "\(session.hit)/\(session.graded) hit",
                            tint: session.hit == session.graded ? RQColors.stateAdvancing : RQColors.stateHolding
                        )
                    }
                }
                Text(setsText(session.sets))
                    .font(RQTypography.body)
                    .foregroundColor(RQColors.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                if let decision = session.decision {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Image(systemName: "arrow.turn.down.right")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(color(decision.tone))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(decision.headline)
                                .font(RQTypography.callout)
                                .foregroundColor(color(decision.tone))
                            if let reason = decision.reason {
                                Text(reason)
                                    .font(RQTypography.footnote)
                                    .foregroundColor(RQColors.textSecondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                }
            }
        }
        .contentShape(Rectangle())
    }

    private func timelineRow<Content: View>(dot: Color, filled: Bool, @ViewBuilder content: () -> Content) -> some View {
        HStack(alignment: .top, spacing: RQSpacing.md) {
            Circle()
                .fill(filled ? dot : RQColors.background)
                .overlay(Circle().strokeBorder(dot, lineWidth: filled ? 0 : 1))
                .frame(width: 11, height: 11)
                .padding(.top, 3)
            content()
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, RQSpacing.sm)
    }

    private func dateLine(_ session: LiftStory.Session) -> String {
        var line = session.date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
        if let day = session.dayName { line += " · \(day)" }
        return line
    }

    /// "185 × 8, 8, 7" when every set shares a weight; otherwise each set.
    private func setsText(_ sets: [WorkoutSet]) -> String {
        guard let first = sets.first else { return "" }
        if sets.allSatisfy({ abs($0.weight - first.weight) < 0.01 }) {
            let reps = sets.map { "\($0.reps)" }.joined(separator: ", ")
            return first.weight > 0 ? "\(LiftReport.format(first.weight)) × \(reps)" : "\(reps) reps"
        }
        return sets.map { "\(LiftReport.format($0.weight))×\($0.reps)" }.joined(separator: ", ")
    }

    private func color(_ tone: LiftStory.Tone) -> Color {
        switch tone {
        case .advancing: return RQColors.stateAdvancing
        case .building: return RQColors.accentInk
        case .holding: return RQColors.stateHolding
        case .backing: return RQColors.stateBacking
        case .neutral: return RQColors.textSecondary
        }
    }
}
