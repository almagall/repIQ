import SwiftUI

/// The Progress tab, as a coach's report on one program over one period:
/// a verdict, up to three things to do next, three numbers, and every lift
/// with what changed. Each sentence comes from `ProgressReportService`'s
/// fixed rules; this view only lays them out.
struct ProgressTabView: View {
    @State private var viewModel = ProgressReportViewModel()
    @Environment(\.rqTabIsActive) private var isActiveTab
    @Environment(WorkoutCoordinator.self) private var coordinator
    @State private var showRepSheet = false
    @State private var selectedLiftId: String?
    @State private var showUntrained = false

    var body: some View {
        NavigationStack {
            ScrollView {
                content
                    .padding(.horizontal, RQSpacing.screenHorizontal)
                    .padding(.top, RQSpacing.sm)
                    .padding(.bottom, RQSpacing.xxxl)
            }
            .rqScreenBackground()
            .navigationTitle("Progress")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .navigationDestination(isPresented: $showRepSheet) { RepSheetView() }
            .navigationDestination(item: $selectedLiftId) { id in
                if let lift = viewModel.report?.lifts.first(where: { $0.id == id }) {
                    LiftDetailView(lift: lift, period: viewModel.period)
                }
            }
            .task { await viewModel.load() }
            .onReceive(NotificationCenter.default.publisher(for: .workoutDataChanged)) { _ in
                Task { await viewModel.load() }
            }
            .onChange(of: isActiveTab) { _, active in
                if active { Task { await viewModel.load() } }
            }
            .refreshable {
                UIImpactFeedbackGenerator(style: .soft).impactOccurred()
                await viewModel.load()
            }
        }
    }

    // MARK: - Content

    @ViewBuilder
    private var content: some View {
        if !viewModel.hasLoaded {
            ProgressView()
                .progressViewStyle(CircularProgressViewStyle(tint: RQColors.accent))
                .frame(maxWidth: .infinity, minHeight: 300)
        } else if let report = viewModel.report {
            VStack(alignment: .leading, spacing: RQSpacing.xl) {
                controls
                verdictBlock
                if !report.insights.isEmpty {
                    insightsSection(report.insights)
                }
                numbers(report)
                liftsSection(report)
                if viewModel.hasUnreadRepSheet { unreadRepSheetBanner } else { repSheetLink }
            }
        } else {
            EmptyStateView(
                icon: "chart.line.uptrend.xyaxis",
                title: "No progress yet",
                message: "Finish a workout from one of your templates and this is where you'll see how each lift is moving."
            )
            .padding(.top, RQSpacing.xxxl)
        }
    }

    // MARK: - Controls

    private var controls: some View {
        VStack(alignment: .leading, spacing: RQSpacing.md) {
            if viewModel.showsScopePicker, let current = viewModel.selectedScope {
                Menu {
                    ForEach(viewModel.scopes) { scope in
                        Button {
                            Task { await viewModel.select(scope: scope) }
                        } label: {
                            if scope.id == current.id { Label(scope.name, systemImage: "checkmark") } else { Text(scope.name) }
                        }
                    }
                } label: {
                    HStack(spacing: RQSpacing.xs) {
                        Text(current.name)
                            .font(RQTypography.subheadline)
                            .foregroundColor(RQColors.textPrimary)
                            .lineLimit(1)
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundColor(RQColors.textTertiary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            } else if let current = viewModel.selectedScope {
                Text(current.name)
                    .font(RQTypography.subheadline)
                    .foregroundColor(RQColors.textSecondary)
            }
            RQSegmented(
                options: ProgressReport.Period.allCases,
                selection: viewModel.period,
                title: \.title
            ) { period in
                Task { await viewModel.select(period: period) }
            }
            .opacity(viewModel.isLoading ? 0.6 : 1)
        }
    }

    // MARK: - Verdict

    private var verdictBlock: some View {
        let verdict = viewModel.verdict
        return VStack(alignment: .leading, spacing: RQSpacing.xs) {
            Text(verdict.headline)
                .font(RQTypography.title1)
                .foregroundColor(RQColors.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            if let detail = verdict.detail {
                Text(detail)
                    .font(RQTypography.body)
                    .foregroundColor(RQColors.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, RQSpacing.xs)
    }

    // MARK: - Do this next

    private func insightsSection(_ insights: [Insight]) -> some View {
        VStack(alignment: .leading, spacing: RQSpacing.sm) {
            sectionLabel("Do this next")
            ForEach(insights) { insight in
                ReportInsightCard(insight: insight) { perform($0) }
            }
        }
    }

    private func perform(_ action: Insight.Action) {
        switch action {
        case .openLift(let lift):
            selectedLiftId = lift.id
        case .startDay(let day):
            // A workout already running wins: open it rather than start a second.
            if coordinator.isActive {
                coordinator.expand()
            } else if let template = viewModel.report?.template {
                coordinator.startWorkout(template: template, day: day, date: Date())
            }
        }
    }

    // MARK: - Numbers

    private func numbers(_ report: ProgressReport) -> some View {
        var items: [RQStatStrip.Item] = [
            .init(label: "Sessions", value: "\(report.sessionsDone) of \(report.sessionsPlanned)"),
            .init(label: "PRs", value: "\(report.prs.count)",
                  tint: report.prs.isEmpty ? RQColors.textPrimary : RQColors.accentInk),
        ]
        if let change = report.strengthChange {
            let p = Int((change * 100).rounded())
            items.append(.init(
                label: "Strength",
                value: p == 0 ? "Flat" : "\(p > 0 ? "+" : "")\(p)%",
                tint: p > 0 ? RQColors.stateAdvancing : p < 0 ? RQColors.stateBacking : RQColors.textPrimary
            ))
        } else {
            items.append(.init(label: "Strength", value: "—", tint: RQColors.textTertiary))
        }
        return RQStatStrip(items: items)
    }

    // MARK: - Lifts

    private func liftsSection(_ report: ProgressReport) -> some View {
        let trained = report.trainedLifts
        let untrained = report.untrainedLifts
        return VStack(alignment: .leading, spacing: RQSpacing.sm) {
            sectionLabel("Lifts")
            VStack(spacing: 0) {
                ForEach(Array(groupedByDay(trained).enumerated()), id: \.offset) { index, group in
                    if index > 0 { Rectangle().fill(RQColors.glassDivider).frame(height: 1) }
                    // A one-lift day is usually named after its lift; the
                    // heading would just repeat it.
                    if group.lifts.count > 1 {
                        Text(group.day)
                            .font(RQTypography.caption)
                            .foregroundColor(RQColors.textTertiary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.top, RQSpacing.md)
                    }
                    ForEach(group.lifts) { lift in
                        Button { selectedLiftId = lift.id } label: { LiftReportRow(lift: lift) }
                            .buttonStyle(.plain)
                    }
                }
                if !untrained.isEmpty {
                    if !trained.isEmpty { Rectangle().fill(RQColors.glassDivider).frame(height: 1) }
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) { showUntrained.toggle() }
                    } label: {
                        HStack {
                            Text(trained.isEmpty
                                 ? "\(untrained.count) lift\(untrained.count == 1 ? "" : "s"), none trained \(report.period.phrase)"
                                 : "\(untrained.count) more lift\(untrained.count == 1 ? "" : "s") not trained \(report.period.phrase)")
                                .font(RQTypography.subheadline)
                                .foregroundColor(RQColors.textSecondary)
                            Spacer()
                            Image(systemName: showUntrained ? "chevron.up" : "chevron.down")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundColor(RQColors.textTertiary)
                        }
                        .padding(.vertical, RQSpacing.md)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    if showUntrained {
                        ForEach(untrained) { lift in
                            Button { selectedLiftId = lift.id } label: { LiftReportRow(lift: lift) }
                                .buttonStyle(.plain)
                        }
                    }
                }
            }
            .padding(.horizontal, RQSpacing.lg)
            .padding(.bottom, RQSpacing.sm)
            .rqGlass(radius: 20)
        }
    }

    private func groupedByDay(_ lifts: [LiftReport]) -> [(day: String, lifts: [LiftReport])] {
        var order: [UUID] = []
        var groups: [UUID: [LiftReport]] = [:]
        for lift in lifts {
            if groups[lift.day.id] == nil { order.append(lift.day.id) }
            groups[lift.day.id, default: []].append(lift)
        }
        return order.compactMap { id in
            guard let lifts = groups[id], let first = lifts.first else { return nil }
            return (first.day.name, lifts)
        }
    }

    private func sectionLabel(_ text: String) -> some View {
        Text(text)
            .font(RQTypography.footnote)
            .foregroundColor(RQColors.textSecondary)
            .padding(.leading, RQSpacing.xs)
    }

    // MARK: - Rep Sheet

    private var unreadRepSheetBanner: some View {
        Button { showRepSheet = true } label: {
            HStack(spacing: RQSpacing.md) {
                VStack(alignment: .leading, spacing: RQSpacing.xxs) {
                    Text("\(priorMonthName) Rep Sheet")
                        .font(RQTypography.sheetTitle)
                        .foregroundColor(RQColors.textPrimary)
                    Text("Your monthly recap is ready")
                        .font(RQTypography.sheetCaption)
                        .foregroundColor(RQColors.textTertiary)
                }
                Spacer(minLength: 0)
                RQTag(text: "New")
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundColor(RQColors.textTertiary)
            }
            .padding(RQSpacing.cardPadding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .rqGlass(radius: 20)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var repSheetLink: some View {
        Button { showRepSheet = true } label: {
            HStack(spacing: RQSpacing.md) {
                Text("\(priorMonthName) Rep Sheet")
                    .font(RQTypography.sheetBody)
                    .foregroundColor(RQColors.textSecondary)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundColor(RQColors.textTertiary)
            }
            .padding(.vertical, RQSpacing.sm)
            .padding(.horizontal, RQSpacing.xs)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var priorMonthName: String {
        let priorMonth = Calendar.current.date(byAdding: .month, value: -1, to: Date()) ?? Date()
        return priorMonth.formatted(.dateTime.month(.wide))
    }
}

// MARK: - Insight card

struct ReportInsightCard: View {
    let insight: Insight
    let onAction: (Insight.Action) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: RQSpacing.xs) {
            RQTag(text: insight.tag, tint: tint)
            Text(insight.title)
                .font(RQTypography.headline)
                .foregroundColor(RQColors.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            Text(insight.detail)
                .font(RQTypography.subheadline)
                .foregroundColor(RQColors.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            if let action = insight.action, let title = insight.actionTitle {
                Button(title) { onAction(action) }
                    .buttonStyle(.rqOutline)
                    .padding(.top, RQSpacing.xs)
            }
        }
        .padding(RQSpacing.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .rqGlass(radius: 20)
        // A card without a button still opens its lift when it has one.
        .contentShape(Rectangle())
        .onTapGesture {
            if insight.actionTitle == nil, let action = insight.action { onAction(action) }
        }
    }

    private var tint: Color {
        switch insight.tone {
        case .warning: return RQColors.stateHolding
        case .info: return RQColors.accentLight
        case .good: return RQColors.stateAdvancing
        }
    }
}

// MARK: - Lift row

struct LiftReportRow: View {
    let lift: LiftReport

    var body: some View {
        HStack(spacing: RQSpacing.md) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(lift.exerciseName)
                        .font(RQTypography.body)
                        .foregroundColor(RQColors.textPrimary)
                        .lineLimit(1)
                    RQTag(text: statusText, tint: statusColor)
                }
                if let detail {
                    Text(detail)
                        .font(RQTypography.caption)
                        .foregroundColor(RQColors.textTertiary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: RQSpacing.sm)
            Image(systemName: "chevron.right")
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(RQColors.textTertiary)
        }
        .padding(.vertical, RQSpacing.sm)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private var statusText: String {
        switch lift.status {
        case .movingUp: return "Moving up"
        case .holding: return "Holding"
        case .stalled: return "Stalled"
        case .easedBack: return "Eased back"
        case .wave(let index): return "Week \(index + 1) of \(WaveProgression.waves.count)"
        case .new: return "New"
        case .notLately: return lift.sessions.isEmpty ? "Not started" : "Not lately"
        }
    }

    private var statusColor: Color {
        switch lift.status {
        case .movingUp: return RQColors.stateAdvancing
        case .holding: return RQColors.stateHolding
        case .stalled, .easedBack: return RQColors.stateBacking
        case .wave: return RQColors.accentLight
        case .new, .notLately: return RQColors.textSecondary
        }
    }

    /// What changed, in the lift's own terms, then when it last went up.
    private var detail: String? {
        let unit = WeightUnit.current.symbol
        var text: String?
        switch lift.change {
        case let .weight(from, fromReps, to, toReps):
            text = "\(LiftReport.format(from)) × \(fromReps) → \(LiftReport.format(to)) × \(toReps)"
            if let change = lift.periodStrengthChange { text! += " · \(InsightRules.percent(change))" }
        case let .reps(from, to, at):
            text = at > 0 ? "\(from) → \(to) reps at \(LiftReport.format(at))" : "\(from) → \(to) reps"
        case let .trainingMax(from, to):
            text = "Training max \(LiftReport.format(from)) → \(LiftReport.format(to)) \(unit)"
        case let .flat(at):
            text = lift.isWave ? "Training max \(LiftReport.format(at)) \(unit)" : nil
        case .notEnough:
            text = nil
        }
        if text == nil, let next = lift.nextTarget { text = "Next \(next)" }
        if !lift.isWave, let raised = lift.lastRaised, lift.status == .movingUp || lift.status == .holding || lift.status == .stalled {
            let days = Calendar.current.dateComponents([.day], from: raised, to: Date()).day ?? 0
            let ago = days == 0 ? "today" : days == 1 ? "yesterday" : "\(days) days ago"
            text = [text, "raised \(ago)"].compactMap { $0 }.joined(separator: " · ")
        }
        return text
    }

}
