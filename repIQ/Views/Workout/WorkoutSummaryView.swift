import SwiftUI

struct WorkoutSummaryView: View {
    let summary: WorkoutSummaryData
    let onDismiss: () -> Void
    @State private var shareImage: UIImage?
    @State private var showShareSheet = false

    var body: some View {
        VStack(spacing: 0) {
            header
            ScrollView {
                VStack(alignment: .leading, spacing: RQSpacing.lg) {
                    hero

                    RQStatStrip(items: [
                        .init(label: "Time", value: formattedDuration),
                        .init(label: "Sets", value: "\(summary.totalSets)"),
                        .init(label: "Volume", value: "\(formattedVolume) \(WeightUnit.current.symbol)"),
                    ])

                    // Wins first: PRs and finished goals are the reward.
                    let displayPRs = summary.newPRs.filter { $0.recordType != .volume }
                    ForEach(displayPRs) { prCard($0) }
                    ForEach(summary.completedGoals) { goalCompletedCard($0) }

                    if summary.baselineHypertrophyCount + summary.baselineStrengthCount > 0 {
                        infoCard(icon: "scope", tint: RQColors.accentLight, title: "Baseline recorded", text: baselineMessage)
                    }

                    // Couldn't reach the server: the workout is saved, but PRs
                    // and next targets are computed there once it's reachable.
                    if summary.progressionPending {
                        infoCard(
                            icon: "icloud.and.arrow.up", tint: RQColors.stateHolding,
                            title: "Saved on your phone",
                            text: "Couldn't reach the server. Your workout will upload automatically, and your PRs and next-session targets update once it does."
                        )
                    }

                    // The payoff of the engine: what changes next time.
                    if !summary.progressionDecisions.isEmpty {
                        section("Next session") {
                            ForEach(Array(summary.progressionDecisions.enumerated()), id: \.element.id) { index, decision in
                                if index > 0 { divider }
                                progressionRow(decision)
                            }
                        }
                    }

                    if !summary.exerciseSummaries.isEmpty {
                        section("Exercises") {
                            ForEach(Array(summary.exerciseSummaries.enumerated()), id: \.element.id) { index, exercise in
                                if index > 0 { divider }
                                exerciseRow(exercise)
                            }
                        }

                        VStack(alignment: .leading, spacing: RQSpacing.sm) {
                            sectionTitle("Muscles worked")
                            MuscleHeatmapView(muscleVolume: muscleVolumeMap)
                                .padding(RQSpacing.md)
                                .rqGlass(radius: 20)
                        }
                    }

                    Button {
                        generateShareImage()
                    } label: {
                        Label("Share workout", systemImage: "square.and.arrow.up")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.rqOutline)
                    .padding(.top, RQSpacing.sm)
                }
                .padding(.horizontal, RQSpacing.screenHorizontal)
                .padding(.bottom, RQSpacing.xxxl)
            }
        }
        .rqScreenBackground()
        .sheet(isPresented: $showShareSheet) {
            if let image = shareImage {
                ShareSheet(items: [image])
            }
        }
    }

    // MARK: - Header and hero

    private var header: some View {
        HStack {
            Button { generateShareImage() } label: {
                RQCircleIcon(systemName: "square.and.arrow.up", size: 34)
            }
            .accessibilityLabel("Share workout")
            Spacer()
            Text("Workout complete")
                .font(RQTypography.headline)
                .foregroundColor(RQColors.textPrimary)
            Spacer()
            Button("Done") { onDismiss() }
                .font(RQTypography.footnote.weight(.medium))
                .foregroundColor(RQColors.textPrimary)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(Capsule().fill(Color.white.opacity(0.06)))
        }
        .padding(.horizontal, RQSpacing.screenHorizontal)
        .padding(.vertical, RQSpacing.sm)
    }

    /// How the session went, in one line, then the count behind it.
    private var hero: some View {
        VStack(spacing: RQSpacing.xs) {
            Text(heroSubtitle)
                .font(RQTypography.footnote)
                .foregroundColor(RQColors.textSecondary)
            if let grade = summary.performanceGrade, grade.totalGradedSets > 0 {
                Text(grade.level.displayName)
                    .font(RQFont.outfit(30, .light, relativeTo: .largeTitle))
                    .foregroundColor(RQColors.textPrimary)
                Text("\(grade.setsExceeded + grade.setsOnTarget) of \(grade.totalGradedSets) set\(grade.totalGradedSets == 1 ? "" : "s") hit or beat")
                    .font(RQTypography.footnote)
                    .foregroundColor(grade.level.color)
                RQBar(fraction: Double(grade.setsExceeded + grade.setsOnTarget) / Double(grade.totalGradedSets))
                    .frame(width: 140)
                    .padding(.top, RQSpacing.xs)
            } else {
                Text("Workout saved")
                    .font(RQFont.outfit(30, .light, relativeTo: .largeTitle))
                    .foregroundColor(RQColors.textPrimary)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, RQSpacing.lg)
    }

    private var heroSubtitle: String {
        let name = summary.workoutName.isEmpty ? "Workout" : summary.workoutName
        return "\(name) · \(summary.workoutDate.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()))"
    }

    // MARK: - Cards and rows

    private func prCard(_ pr: PRSummary) -> some View {
        HStack(spacing: RQSpacing.md) {
            RQIconBadge(systemName: "trophy", tint: RQColors.accentLight, size: 34)
            VStack(alignment: .leading, spacing: 2) {
                Text("New PR · \(pr.exerciseName)")
                    .font(RQTypography.footnote)
                    .foregroundColor(RQColors.textSecondary)
                Text(formatPRValue(pr.value, type: pr.recordType))
                    .font(RQFont.outfit(20, .light))
                    .foregroundColor(RQColors.textPrimary)
            }
            Spacer()
            Text(pr.recordType.displayName)
                .font(RQTypography.caption)
                .foregroundColor(RQColors.accentInk)
        }
        .padding(RQSpacing.md)
        .rqGlass(radius: 20, highlighted: true)
    }

    private func goalCompletedCard(_ goal: Goal) -> some View {
        HStack(spacing: RQSpacing.md) {
            RQIconBadge(systemName: "flag.checkered", tint: RQColors.stateAdvancing, size: 34)
            VStack(alignment: .leading, spacing: 2) {
                Text("Goal reached")
                    .font(RQTypography.footnote)
                    .foregroundColor(RQColors.textSecondary)
                Text("\(goal.exerciseName ?? goal.goalType.displayName) · \(goal.displayTarget)")
                    .font(RQTypography.headline)
                    .foregroundColor(RQColors.textPrimary)
            }
            Spacer()
        }
        .padding(RQSpacing.md)
        .rqGlass(radius: 20, highlighted: true)
    }

    private func infoCard(icon: String, tint: Color, title: String, text: String) -> some View {
        HStack(alignment: .top, spacing: RQSpacing.md) {
            RQIconBadge(systemName: icon, tint: tint)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(RQTypography.headline)
                    .foregroundColor(RQColors.textPrimary)
                Text(text)
                    .font(RQTypography.footnote)
                    .foregroundColor(RQColors.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(RQSpacing.md)
        .rqGlass(radius: 20)
    }

    private func progressionRow(_ progression: ProgressionSummary) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(progression.exerciseName)
                    .font(RQTypography.callout)
                    .foregroundColor(RQColors.textPrimary)
                    .lineLimit(1)
                Spacer()
                // A bodyweight lift has no weight to prescribe, only reps.
                Text(progression.targetWeight > 0
                     ? "\(formatWeight(progression.targetWeight)) × \(progression.targetReps)"
                     : "\(progression.targetReps) reps")
                    .font(RQTypography.callout)
                    .monospacedDigit()
                    .foregroundColor(RQColors.textPrimary)
                RQTag(text: decisionTag(progression.decision), tint: decisionColor(progression.decision))
            }
            Text(progression.reasoning)
                .font(RQTypography.caption)
                .foregroundColor(RQColors.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, RQSpacing.sm)
    }

    private func exerciseRow(_ exercise: WorkoutSummaryData.ExerciseSummary) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(exercise.name)
                    .font(RQTypography.callout)
                    .foregroundColor(RQColors.textPrimary)
                Text(exercise.topWeight > 0
                     ? "\(exercise.setsCompleted) set\(exercise.setsCompleted == 1 ? "" : "s") · top \(formatWeight(exercise.topWeight)) × \(exercise.topReps)"
                     : "\(exercise.setsCompleted) set\(exercise.setsCompleted == 1 ? "" : "s")")
                    .font(RQTypography.caption)
                    .foregroundColor(RQColors.textSecondary)
            }
            Spacer()
            // Bodyweight sets move no logged load: "0 lb" said nothing.
            if exercise.totalVolume > 0 {
                Text("\(formatVolume(exercise.totalVolume)) \(WeightUnit.current.symbol)")
                    .font(RQTypography.footnote)
                    .monospacedDigit()
                    .foregroundColor(RQColors.textSecondary)
            }
        }
        .padding(.vertical, RQSpacing.sm)
    }

    private func decisionTag(_ decision: ProgressionDecision) -> String {
        switch decision {
        case .increaseWeight: return "+ weight"
        case .increaseReps: return "+ rep"
        case .maintain: return "hold"
        case .deload, .deloadVolume: return "ease off"
        case .wave: return "next wave"
        }
    }

    private func decisionColor(_ decision: ProgressionDecision) -> Color {
        switch decision {
        case .increaseWeight: return RQColors.stateAdvancing
        case .increaseReps: return RQColors.accentLight
        case .maintain: return RQColors.stateHolding
        case .deload, .deloadVolume: return RQColors.stateBacking
        case .wave: return RQColors.accentLight
        }
    }

    // MARK: - Layout helpers

    private func sectionTitle(_ text: String) -> some View {
        Text(text)
            .font(RQTypography.footnote)
            .foregroundColor(RQColors.textSecondary)
            .padding(.leading, RQSpacing.xs)
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: RQSpacing.sm) {
            sectionTitle(title)
            VStack(spacing: 0) { content() }
                .padding(.horizontal, RQSpacing.md)
                .padding(.vertical, RQSpacing.xs)
                .rqGlass(radius: 20)
        }
    }

    private var divider: some View {
        Rectangle().fill(RQColors.glassDivider).frame(height: 1)
    }

    private var baselineMessage: String {
        let h = summary.baselineHypertrophyCount
        let s = summary.baselineStrengthCount
        var parts: [String] = []
        if h > 0 { parts.append("\(h) hypertrophy exercise\(h == 1 ? "" : "s")") }
        if s > 0 { parts.append("\(s) strength exercise\(s == 1 ? "" : "s")") }
        let exerciseList = parts.joined(separator: " and ")
        return "Baseline recorded for \(exerciseList). Personalized targets will appear next session based on today's performance."
    }

    private func formatPRValue(_ value: Double, type: RecordType) -> String {
        switch type {
        case .weight, .estimated1rm:
            return "\(formatWeight(value)) \(WeightUnit.current.symbol)"
        case .reps:
            return "\(Int(value)) reps"
        case .volume:
            return formatVolume(value)
        }
    }

    // MARK: - Muscle Volume Map

    /// Aggregates sets completed per muscle group across all exercise summaries.
    private var muscleVolumeMap: [String: Int] {
        var map: [String: Int] = [:]
        for exercise in summary.exerciseSummaries {
            let group = exercise.muscleGroup.lowercased()
            map[group, default: 0] += exercise.setsCompleted
        }
        return map
    }

    // MARK: - Formatting

    private var formattedDuration: String {
        let hours = summary.duration / 3600
        let minutes = (summary.duration % 3600) / 60
        if hours > 0 {
            return "\(hours)h \(minutes)m"
        }
        return "\(minutes)m"
    }

    private var formattedVolume: String {
        formatVolume(summary.totalVolume)
    }

    private func formatVolume(_ volume: Double) -> String {
        if volume >= 1000 {
            return String(format: "%.1fk", volume / 1000)
        }
        return String(format: "%.0f", volume)
    }

    private func formatWeight(_ weight: Double) -> String {
        weight.truncatingRemainder(dividingBy: 1) == 0
            ? String(format: "%.0f", weight)
            : String(format: "%.1f", weight)
    }

    // MARK: - Share Image

    private func generateShareImage() {
        let card = WorkoutShareCard(summary: summary)
        let renderer = ImageRenderer(content: card)
        renderer.scale = 2.0
        if let image = renderer.uiImage {
            shareImage = image
            showShareSheet = true
        }
    }
}

// MARK: - Share Sheet

struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
