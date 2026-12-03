import SwiftUI

/// The per-exercise set logger. A pinned hero ring answers "what am I doing
/// right now" (the live set's prescription, or the rest countdown between
/// sets) while the adjust blocks, log button, and the exercise ledger scroll
/// beneath it. Replaces the form-style ExerciseLogView/SetRowView stack: the
/// prescription is prefilled into the pending set, so logging an as-planned
/// set is a single tap on the Log button.
struct SetLoggerView: View {
    @Bindable var viewModel: ActiveWorkoutViewModel
    let exerciseIndex: Int

    /// Which value the number pad is typing.
    private enum Entry: Int, Identifiable {
        case weight, reps
        var id: Int { rawValue }
    }

    private struct EditTarget: Identifiable {
        let index: Int
        var id: Int { index }
    }

    @State private var entry: Entry?
    @State private var editing: EditTarget?
    @State private var warmupSuggestionDismissed = false
    /// The "prefilled from your target" hint is for learning the screen; it
    /// stops after a few logs.
    @AppStorage("setLoggerHintShownCount") private var hintShownCount = 0

    private var exercise: ExerciseLogEntry? {
        viewModel.exercises[safe: exerciseIndex]
    }

    /// First incomplete set in display order. Warmups sort before working
    /// sets, so they become the live set naturally.
    private var liveSetIndex: Int? {
        exercise?.sets.firstIndex(where: { !$0.isCompleted })
    }

    private var liveSet: SetEntry? {
        guard let index = liveSetIndex else { return nil }
        return exercise?.sets[safe: index]
    }

    private var usesLoad: Bool {
        guard let exercise else { return true }
        return !(exercise.isBodyweightOnly && !exercise.useAddedWeight)
    }

    // Stored weights are in the user's unit, so this is only the label.
    private var weightUnit: String { WeightUnit.current.symbol }

    // One and two loadable jumps for this equipment at the user's gym, so
    // every tap lands on a weight they can actually put together.
    private var fineIncrement: Double { WeightUnit.current.stepperSteps(for: exercise?.equipment ?? "").fine }

    private var coarseIncrement: Double { WeightUnit.current.stepperSteps(for: exercise?.equipment ?? "").coarse }

    private var isBarbell: Bool {
        exercise?.equipment == "barbell" || exercise?.equipment == "smith_machine"
    }

    var body: some View {
        guard let exercise else { return AnyView(EmptyView()) }

        return AnyView(
            VStack(spacing: 0) {
                heroRing(exercise)
                    .padding(.top, RQSpacing.xs)
                    .padding(.bottom, RQSpacing.md)

                ScrollView {
                    VStack(spacing: RQSpacing.md) {
                        if let group = exercise.supersetGroup {
                            supersetStrip(exercise, group: group)
                        }

                        // Right after logging: rate the set, adjust rest, read
                        // the coach — the moment the lifter is reading anyway.
                        if let rating = viewModel.pendingRating, rating.exerciseIndex == exerciseIndex {
                            ratingCard(rating)
                        }
                        if viewModel.restTimerActive {
                            restControls
                            coachCard(exercise)
                        }

                        if let notes = exercise.notes, !notes.isEmpty {
                            exerciseNote(notes)
                        }

                        // A 5/3/1 lift with no training max can't be prescribed
                        // yet: the TM card stands in for the controls until
                        // it's answered.
                        if exercise.needsTrainingMax {
                            TrainingMaxCard(viewModel: viewModel, exerciseIndex: exerciseIndex)
                        }

                        if let set = liveSet, !exercise.needsTrainingMax {
                            adjustCard(exercise, set: set)
                            startingPoints(exercise, set: set)
                            if set.setType == .working {
                                targetLastCard(exercise, set: set)
                            }
                        }

                        if shouldShowWarmupSuggestion(exercise) {
                            warmupSuggestionCard(exercise)
                        }

                        ledger(exercise)
                    }
                    .padding(.horizontal, RQSpacing.screenHorizontal)
                    .padding(.top, RQSpacing.xs)
                    .padding(.bottom, RQSpacing.xl)
                }
                .scrollDismissesKeyboard(.interactively)

                // The one action that matters, always in the same place.
                bottomDock(exercise)
            }
            .sheet(item: $entry) { kind in
                numberPad(kind, exercise: exercise)
            }
            .sheet(item: $editing) { target in
                editSheet(exercise, index: target.index)
            }
            .task(id: exercise.exerciseId) {
                if !exercise.hasPrescription {
                    await viewModel.loadLastUsedWeight(exerciseId: exercise.exerciseId)
                }
            }
        )
    }

    // MARK: - Number pad and edit sheets

    @ViewBuilder
    private func numberPad(_ kind: Entry, exercise: ExerciseLogEntry) -> some View {
        if let set = liveSet, let index = liveSetIndex {
            let previous = previousWorkingSet(for: set, in: exercise)
            let lastLogged = exercise.sets.last(where: { $0.isCompleted && $0.setType == set.setType })
            switch kind {
            case .weight:
                let picks = [
                    lastLogged.map { NumberPadSheet.QuickPick(value: $0.weight, label: "last set") },
                    previous.map { NumberPadSheet.QuickPick(value: $0.weight, label: "last time") },
                    isBarbell ? NumberPadSheet.QuickPick(value: WeightUnit.current.barWeight, label: "empty bar") : nil,
                ].compactMap { $0 }.filter { $0.value > 0 }
                NumberPadSheet(
                    kind: .weight, title: "Weight · \(setLabel(set, in: exercise))", initial: set.weight,
                    showsPlates: isBarbell, quickPicks: Array(picks.prefix(3))
                ) { value in
                    viewModel.updateWeight(exerciseIndex: exerciseIndex, setIndex: index, weight: max(0, value))
                }
            case .reps:
                let picks = [
                    set.targetReps > 0 && set.setType == .working ? NumberPadSheet.QuickPick(value: Double(set.targetReps), label: "target") : nil,
                    previous.map { NumberPadSheet.QuickPick(value: Double($0.reps), label: "last time") },
                    lastLogged.map { NumberPadSheet.QuickPick(value: Double($0.reps), label: "last set") },
                ].compactMap { $0 }
                NumberPadSheet(
                    kind: .reps, title: "Reps · \(setLabel(set, in: exercise))", initial: Double(set.reps),
                    showsPlates: false, quickPicks: Array(picks.prefix(3))
                ) { value in
                    viewModel.updateReps(exerciseIndex: exerciseIndex, setIndex: index, reps: max(0, Int(value)))
                }
            }
        }
    }

    @ViewBuilder
    private func editSheet(_ exercise: ExerciseLogEntry, index: Int) -> some View {
        if let set = exercise.sets[safe: index] {
            LoggedSetEditSheet(
                title: "Edit \(setLabel(set, in: exercise).lowercased())",
                usesLoad: usesLoad,
                fineStep: fineIncrement,
                initialWeight: set.weight,
                initialReps: set.reps,
                initialRPE: set.rpe,
                onSave: { weight, reps, rpe in
                    viewModel.editLoggedSet(exerciseIndex: exerciseIndex, setIndex: index, weight: weight, reps: reps, rpe: rpe)
                },
                onRemove: {
                    Task { await viewModel.removeSet(exerciseIndex: exerciseIndex, setIndex: index) }
                }
            )
        }
    }

    /// "Set 2", "Warm-up 1", "Drop set".
    private func setLabel(_ set: SetEntry, in exercise: ExerciseLogEntry) -> String {
        switch set.setType {
        case .working: return "Set \(workingPosition(of: set, in: exercise) + 1)"
        case .warmup: return "Warm-up \(warmupPosition(of: set, in: exercise) + 1)"
        case .drop: return "Drop set"
        case .failure: return "Failure set"
        case .cooldown: return "Cool-down"
        }
    }

    // MARK: - Hero Ring

    @ViewBuilder
    private func heroRing(_ exercise: ExerciseLogEntry) -> some View {
        let workingSets = exercise.sets.filter { $0.setType == .working }
        let segmentCount = max(workingSets.count, 1)
        let filledCount = workingSets.filter(\.isCompleted).count

        ZStack {
            segmentedRing(count: segmentCount, filled: filledCount, live: viewModel.restTimerActive ? nil : liveWorkingPosition(exercise))
                .frame(width: 200, height: 200)

            // Between sets the same ring counts the rest down — no separate
            // timer screen, so nothing jumps around mid-workout.
            if viewModel.restTimerActive {
                Circle()
                    .trim(from: 0, to: viewModel.restTimerProgress)
                    .stroke(RQColors.accentLight, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .frame(width: 168, height: 168)
                    .rqGlow(radius: 8, opacity: 0.6)
                    .animation(.linear(duration: 1), value: viewModel.restTimerProgress)
            }

            ringCenter(exercise, workingSets: workingSets, filledCount: filledCount)
        }
    }

    /// The set-progress track: one arc segment per working set, filled in
    /// accent as sets complete. Warmups never earn a segment — the ring tells
    /// the progression story, and only working sets are part of it.
    @ViewBuilder
    private func segmentedRing(count: Int, filled: Int, live: Int?) -> some View {
        let gap = 0.035
        let span = (1.0 / Double(count)) - gap

        ZStack {
            ForEach(0..<count, id: \.self) { index in
                let start = Double(index) / Double(count) + gap / 2
                let isDone = index < filled
                Circle()
                    .trim(from: start, to: start + span)
                    .stroke(
                        isDone ? AnyShapeStyle(LinearGradient(colors: [RQColors.accentDeep, RQColors.accentLight], startPoint: .topLeading, endPoint: .bottomTrailing))
                            : index == live ? AnyShapeStyle(RQColors.textPrimary.opacity(0.9))
                            : AnyShapeStyle(RQColors.track),
                        style: StrokeStyle(lineWidth: 9, lineCap: .round)
                    )
                    .rotationEffect(.degrees(-90))
                    .shadow(color: isDone ? RQColors.accent.opacity(0.55) : .clear, radius: 8)
            }
        }
    }

    /// Which ring segment is the set being logged now, if it's a working set.
    private func liveWorkingPosition(_ exercise: ExerciseLogEntry) -> Int? {
        guard let set = liveSet, set.setType == .working else { return nil }
        return workingPosition(of: set, in: exercise)
    }

    @ViewBuilder
    private func ringCenter(_ exercise: ExerciseLogEntry, workingSets: [SetEntry], filledCount: Int) -> some View {
        if viewModel.restTimerActive {
            VStack(spacing: 5) {
                Text("Resting")
                    .rqLabel()
                    .foregroundColor(RQColors.accentInk)
                Text(viewModel.restTimerDisplay)
                    .font(RQFont.outfit(46, .light, relativeTo: .largeTitle))
                    .monospacedDigit()
                    .foregroundColor(RQColors.textPrimary)
                Text(restUntilText(exercise, workingSets: workingSets))
                    .font(RQTypography.caption)
                    .foregroundColor(RQColors.textTertiary)
            }
        } else if let set = liveSet {
            VStack(spacing: 6) {
                if set.setType == .warmup {
                    Text("Warm-up \(warmupPosition(of: set, in: exercise) + 1)")
                        .rqLabel()
                        .foregroundColor(RQColors.warmup)
                } else if set.setType == .working {
                    let isAMRAP = exercise.waveContext.flatMap { waveStep(exercise, set: set, context: $0) }?.isAMRAP == true
                    Text("Set \(workingPosition(of: set, in: exercise) + 1) of \(workingSets.count)"
                         + (isAMRAP ? " · max reps" : ""))
                        .rqLabel()
                        .foregroundColor(isAMRAP ? RQColors.accentInk : RQColors.textSecondary)
                } else {
                    Text(set.setType.rawValue.capitalized)
                        .rqLabel()
                        .foregroundColor(setTypeColor(set.setType))
                }

                if usesLoad {
                    Button { entry = .weight } label: {
                        HStack(alignment: .firstTextBaseline, spacing: 3) {
                            Text(set.weight > 0 ? formatWeight(set.weight) : "—")
                                .font(RQFont.outfit(50, .light, relativeTo: .largeTitle))
                                .foregroundColor(RQColors.textPrimary)
                            Text(weightUnit)
                                .font(RQTypography.subheadline)
                                .foregroundColor(RQColors.textSecondary)
                        }
                    }
                    .buttonStyle(.plain)

                    Button { entry = .reps } label: {
                        Text("× \(set.reps) rep\(set.reps == 1 ? "" : "s")")
                            .font(RQTypography.headline)
                            .foregroundColor(RQColors.textPrimary)
                    }
                    .buttonStyle(.plain)
                } else {
                    Button { entry = .reps } label: {
                        VStack(spacing: 2) {
                            Text("\(set.reps)")
                                .font(RQFont.outfit(50, .light, relativeTo: .largeTitle))
                                .foregroundColor(RQColors.textPrimary)
                            Text("reps")
                                .font(RQTypography.footnote)
                                .foregroundColor(RQColors.textTertiary)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
        } else {
            VStack(spacing: 5) {
                Image(systemName: "checkmark")
                    .font(.system(size: 22, weight: .bold))
                    .foregroundColor(RQColors.accent)
                Text("\(filledCount) of \(workingSets.count)")
                    .font(RQTypography.title3)
                    .foregroundColor(RQColors.textPrimary)
                Text("Complete")
                    .rqLabel()
                    .foregroundColor(RQColors.textTertiary)
            }
        }
    }

    private func restUntilText(_ exercise: ExerciseLogEntry, workingSets: [SetEntry]) -> String {
        if exercise.supersetGroup != nil {
            let indices = viewModel.currentGroupIndices
            if indices.count > 1 {
                return "until round \(viewModel.supersetCurrentRound(for: indices))"
            }
        }
        if let set = liveSet, set.setType == .working {
            return "until set \(workingPosition(of: set, in: exercise) + 1)"
        }
        return "rest"
    }

    // MARK: - Superset Strip

    @ViewBuilder
    private func supersetStrip(_ exercise: ExerciseLogEntry, group: Int) -> some View {
        let members = viewModel.supersetExercises(for: exerciseIndex)
        if members.count > 1,
           let myPosition = members.firstIndex(where: { $0.index == exerciseIndex }) {
            let partner = members[(myPosition + 1) % members.count]

            Button {
                viewModel.currentExerciseIndex = partner.index
            } label: {
                HStack(spacing: RQSpacing.sm) {
                    Image(systemName: "arrow.right")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundColor(RQColors.supersetGold)
                    Text("then")
                        .font(RQTypography.caption)
                        .foregroundColor(RQColors.textSecondary)
                    Text(partner.entry.exerciseName)
                        .font(RQTypography.caption)
                        .fontWeight(.semibold)
                        .foregroundColor(RQColors.textPrimary)
                        .lineLimit(1)
                    Spacer()
                    Text("No rest")
                        .rqLabel()
                        .foregroundColor(RQColors.supersetGold)
                }
                .padding(.horizontal, RQSpacing.md)
                .padding(.vertical, RQSpacing.md)
                .rqGlass(radius: 16)
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: - Exercise Note

    private func exerciseNote(_ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: RQSpacing.sm) {
            Text("Note")
                .rqLabel()
                .foregroundColor(RQColors.textTertiary)
            Text(text)
                .font(RQTypography.caption)
                .foregroundColor(RQColors.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, RQSpacing.xs)
    }

    // MARK: - Target / Last Card

    @ViewBuilder
    private func targetLastCard(_ exercise: ExerciseLogEntry, set: SetEntry) -> some View {
        let previous = previousWorkingSet(for: set, in: exercise)

        // The common case reads at a glance as three columns. 5/3/1 lifts and
        // first sessions keep the rows below: they carry the wave, the TM and
        // the baseline instructions, which don't fit a column.
        if exercise.hasPrescription, exercise.waveContext == nil {
            RQStatStrip(items: [
                .init(label: "Target", value: targetLine(exercise, weight: set.targetWeight, reps: set.targetReps, rpe: set.targetRPE)),
                .init(label: "Last", value: previous.map(previousLine) ?? "—"),
                .init(label: "Rest", value: restLabel(exercise.restSeconds)),
            ])
        } else {
            targetLastRows(exercise, set: set, previous: previous)
        }
    }

    private func restLabel(_ seconds: Int) -> String {
        String(format: "%d:%02d", seconds / 60, seconds % 60)
    }

    @ViewBuilder
    private func targetLastRows(_ exercise: ExerciseLogEntry, set: SetEntry, previous: WorkoutSet?) -> some View {
        VStack(spacing: 0) {
            if exercise.hasPrescription {
                HStack(spacing: RQSpacing.sm) {
                    Circle().fill(RQColors.accent).frame(width: 6, height: 6)
                    Text("Target")
                        .font(RQTypography.caption)
                        .foregroundColor(RQColors.textSecondary)
                    Spacer()
                    if let context = exercise.waveContext, let step = waveStep(exercise, set: set, context: context) {
                        VStack(alignment: .trailing, spacing: 1) {
                            Text(targetLine(exercise, weight: set.targetWeight, reps: set.targetReps, rpe: nil)
                                 + (step.isAMRAP ? "+" : ""))
                                .font(RQTypography.numbersSmall)
                                .foregroundColor(RQColors.textPrimary)
                            Text("\(Int((step.percent * (context.sessionLoadFactor ?? 1) * 100).rounded()))% of TM \(formatWeight(context.trainingMax))"
                                 + (step.isAMRAP ? " · AMRAP" : ""))
                                .font(RQTypography.footnote)
                                .foregroundColor(RQColors.textTertiary)
                        }
                    } else {
                        Text(targetLine(exercise, weight: set.targetWeight, reps: set.targetReps, rpe: set.targetRPE))
                            .font(RQTypography.numbersSmall)
                            .foregroundColor(RQColors.textPrimary)
                    }
                    deviationTag(set: set, targetWeight: set.targetWeight, targetReps: set.targetReps)
                }
                .padding(.horizontal, RQSpacing.md)
                .padding(.vertical, RQSpacing.md)

                if let context = exercise.waveContext {
                    Rectangle().fill(RQColors.glassDivider).frame(height: 1)
                    waveRow(context)
                    if context.wave.isDeload {
                        Text("Deload week — light on purpose. Log it as written; the training max is decided when this session ends.")
                            .font(RQTypography.footnote)
                            .foregroundColor(RQColors.textTertiary)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.horizontal, RQSpacing.md)
                            .padding(.bottom, RQSpacing.md)
                    }
                }
            } else {
                HStack(spacing: RQSpacing.sm) {
                    Image(systemName: "scope")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(RQColors.accent)
                    Text("First time — set your baseline")
                        .font(RQTypography.caption)
                        .foregroundColor(RQColors.textSecondary)
                    Spacer()
                    Text(exercise.isBodyweightOnly
                         ? "do as many clean reps as you can"
                         : "pick a weight you can lift \(exercise.repRangeDisplay) times")
                        .font(RQTypography.footnote)
                        .foregroundColor(RQColors.textTertiary)
                }
                .padding(.horizontal, RQSpacing.md)
                .padding(.vertical, RQSpacing.md)
            }

            if let previous {
                Rectangle().fill(RQColors.glassDivider).frame(height: 1)

                HStack(spacing: RQSpacing.sm) {
                    Circle().fill(RQColors.textTertiary).frame(width: 6, height: 6)
                    Text("Last")
                        .font(RQTypography.caption)
                        .foregroundColor(RQColors.textSecondary)
                    Spacer()
                    Text(previousLine(previous))
                        .font(RQTypography.numbersSmall)
                        .foregroundColor(RQColors.textSecondary)
                }
                .padding(.horizontal, RQSpacing.md)
                .padding(.vertical, RQSpacing.md)
            }
        }
        .rqGlass(radius: 18)
    }

    /// Which step of the wave a working set is — by position, since the wave
    /// is exactly three working rows.
    private func waveStep(_ exercise: ExerciseLogEntry, set: SetEntry, context: WaveContext) -> WaveProgression.SetPrescription? {
        guard set.setType == .working else { return nil }
        let position = workingPosition(of: set, in: exercise)
        return WaveProgression.prescribe(
            trainingMax: context.prescribingMax, waveIndex: context.waveIndex, equipment: exercise.equipment
        )[safe: position]
    }

    /// Where the lift is in its cycle: the four waves as a rail, plus the TM.
    private func waveRow(_ context: WaveContext) -> some View {
        HStack(spacing: RQSpacing.sm) {
            Circle().fill(RQColors.strength).frame(width: 6, height: 6)
            Text("Wave \(context.waveIndex + 1) of \(WaveProgression.waves.count)")
                .font(RQTypography.caption)
                .foregroundColor(RQColors.textSecondary)
            Spacer()
            HStack(alignment: .top, spacing: RQSpacing.lg) {
                ForEach(Array(WaveProgression.waves.enumerated()), id: \.offset) { index, wave in
                    let isCurrent = index == context.waveIndex
                    let isDone = index < context.waveIndex
                    VStack(spacing: 4) {
                        Circle()
                            .fill(isCurrent || isDone ? RQColors.accent : Color.clear)
                            .overlay(Circle().stroke(RQColors.textTertiary, lineWidth: isCurrent || isDone ? 0 : 1))
                            .frame(width: 6, height: 6)
                            .background(
                                Circle().fill(RQColors.accent.opacity(isCurrent ? 0.25 : 0)).frame(width: 12, height: 12)
                            )
                        Text(wave.name)
                            .font(RQTypography.caption.weight(isCurrent ? .medium : .regular))
                            .foregroundColor(isCurrent ? RQColors.textPrimary : RQColors.textTertiary)
                    }
                }
            }
            Text("TM ")
                .font(RQTypography.footnote)
                .foregroundColor(RQColors.textTertiary)
            + Text(formatWeight(context.trainingMax))
                .font(RQTypography.footnote.weight(.medium))
                .foregroundColor(RQColors.textPrimary)
        }
        .padding(.horizontal, RQSpacing.md)
        .padding(.vertical, RQSpacing.md)
    }

    /// Hypertrophy targets deliberately omit the prescribed RPE: its decisions
    /// are rep-driven and the per-set RPE curve is an expectation, not an
    /// instruction. Strength keeps it — the top-set RPE genuinely guides the ramp.
    private func targetLine(_ exercise: ExerciseLogEntry, weight: Double, reps: Int, rpe: Double?) -> String {
        let core = usesLoad ? "\(formatWeight(weight)) × \(reps)" : "\(reps) reps"
        if exercise.trainingMode == .strength, let rpe {
            return "\(core) @\(formatRPE(rpe))"
        }
        return core
    }

    private func previousLine(_ previous: WorkoutSet) -> String {
        let core = usesLoad ? "\(formatWeight(previous.weight)) × \(previous.reps)" : "\(previous.reps) reps"
        if let rpe = previous.rpe, rpe > 0 {
            return "\(core) @\(formatRPE(rpe))"
        }
        return core
    }

    @ViewBuilder
    private func deviationTag(set: SetEntry, targetWeight: Double, targetReps: Int) -> some View {
        let weightDelta = set.weight - targetWeight
        let repsDelta = set.reps - targetReps

        if abs(weightDelta) < 0.001 && repsDelta == 0 {
            Text("matched")
                .font(RQTypography.footnote)
                .foregroundColor(RQColors.textTertiary)
        } else {
            // Green when the set meets or beats the target on both counts,
            // amber when it falls short on either.
            let atOrAbove = weightDelta >= -0.001 && repsDelta >= 0
            Text(deviationText(weightDelta: weightDelta, repsDelta: repsDelta))
                .font(RQTypography.footnote.weight(.medium))
                .foregroundColor(atOrAbove ? RQColors.stateAdvancing : RQColors.stateHolding)
        }
    }

    private func deviationText(weightDelta: Double, repsDelta: Int) -> String {
        var parts: [String] = []
        if abs(weightDelta) >= 0.001, usesLoad {
            parts.append("\(weightDelta > 0 ? "+" : "−")\(formatWeight(abs(weightDelta))) \(weightUnit)")
        }
        if repsDelta != 0 {
            parts.append("\(repsDelta > 0 ? "+" : "−")\(abs(repsDelta)) rep\(abs(repsDelta) == 1 ? "" : "s")")
        }
        return parts.joined(separator: " · ")
    }

    // MARK: - Adjust card

    /// Steppers only: the values themselves are shown once, in the ring
    /// (tap them there, or the plates, to type). Weight on top, reps below.
    @ViewBuilder
    private func adjustCard(_ exercise: ExerciseLogEntry, set: SetEntry) -> some View {
        let showPlates = isBarbell && set.weight > WeightUnit.current.barWeight

        VStack(spacing: 0) {
            if usesLoad {
                HStack(spacing: RQSpacing.xs) {
                    RepeatStepButton(label: "−\(formatWeight(coarseIncrement))") { adjustWeight(by: -coarseIncrement) }
                    RepeatStepButton(systemName: "minus") { adjustWeight(by: -fineIncrement) }
                    Spacer(minLength: RQSpacing.xs)
                    Button { entry = .weight } label: {
                        if showPlates {
                            PlateBreakdownView(weight: set.weight)
                        } else {
                            Text("Weight")
                                .font(RQTypography.subheadline)
                                .foregroundColor(RQColors.textSecondary)
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Type a weight")
                    Spacer(minLength: RQSpacing.xs)
                    RepeatStepButton(systemName: "plus") { adjustWeight(by: fineIncrement) }
                    RepeatStepButton(label: "+\(formatWeight(coarseIncrement))") { adjustWeight(by: coarseIncrement) }
                }
                .padding(.horizontal, RQSpacing.md)
                .padding(.vertical, RQSpacing.sm)

                Rectangle().fill(RQColors.glassDivider).frame(height: 1).padding(.horizontal, RQSpacing.md)
            }

            HStack(spacing: RQSpacing.sm) {
                Button { entry = .reps } label: {
                    Text("Reps")
                        .font(RQTypography.subheadline)
                        .foregroundColor(RQColors.textSecondary)
                }
                .buttonStyle(.plain)

                if set.setType == .working, exercise.hasPrescription {
                    let isAMRAP = exercise.waveContext.flatMap { waveStep(exercise, set: set, context: $0) }?.isAMRAP == true
                    repsStatusNote(reps: set.reps, target: set.targetReps, isAMRAP: isAMRAP)
                }

                Spacer()

                RepeatStepButton(systemName: "minus") { adjustReps(by: -1) }
                RepeatStepButton(systemName: "plus") { adjustReps(by: 1) }
            }
            .padding(.horizontal, RQSpacing.md)
            .padding(.vertical, RQSpacing.sm)
        }
        .rqGlass(radius: 18)
    }

    /// On a + set the target is a floor, so the note says so instead of
    /// "on target" — a lifter who logs the minimum has missed the point.
    @ViewBuilder
    private func repsStatusNote(reps: Int, target: Int, isAMRAP: Bool = false) -> some View {
        let delta = reps - target
        Group {
            if isAMRAP, delta == 0 {
                Text("\(target) is the minimum — log what you get")
                    .foregroundColor(RQColors.accent)
            } else if isAMRAP, delta > 0 {
                Text("+\(delta) past the minimum")
                    .foregroundColor(RQColors.stateAdvancing)
            } else if delta == 0 {
                Text("on target")
                    .foregroundColor(RQColors.stateAdvancing)
            } else if delta > 0 {
                Text("+\(delta) vs target")
                    .foregroundColor(RQColors.stateAdvancing)
            } else {
                Text("\(delta) vs target")
                    .foregroundColor(RQColors.stateHolding)
            }
        }
        .font(RQTypography.footnote.weight(.medium))
        .lineLimit(2)
        .minimumScaleFactor(0.85)
    }

    // MARK: - Starting points

    /// Weights the lifter can tap to start from when nothing is prescribed:
    /// a warm-up's suggested ramp step, or — on a lift with no target here —
    /// the empty bar and the last weight used for it on any day. Offered,
    /// never applied: warm-ups and first sets stay the lifter's choice.
    @ViewBuilder
    private func startingPoints(_ exercise: ExerciseLogEntry, set: SetEntry) -> some View {
        let picks = startingPicks(exercise, set: set)
        if usesLoad, set.weight <= 0, !picks.isEmpty, let index = liveSetIndex {
            HStack(spacing: RQSpacing.sm) {
                Text(set.setType == .warmup ? "Suggested" : "Start at")
                    .font(RQTypography.footnote)
                    .foregroundColor(RQColors.textTertiary)
                ForEach(picks, id: \.label) { pick in
                    Button {
                        viewModel.updateWeight(exerciseIndex: exerciseIndex, setIndex: index, weight: pick.weight)
                        if let reps = pick.reps, set.reps == 0 {
                            viewModel.updateReps(exerciseIndex: exerciseIndex, setIndex: index, reps: reps)
                        }
                    } label: {
                        Text(pick.label)
                            .font(RQTypography.footnote.weight(.medium))
                            .foregroundColor(set.setType == .warmup ? RQColors.warmup : RQColors.accentInk)
                            .padding(.horizontal, RQSpacing.md)
                            .padding(.vertical, RQSpacing.sm)
                            .background(Capsule().fill((set.setType == .warmup ? RQColors.warmup : RQColors.accent).opacity(0.12)))
                    }
                    .buttonStyle(.plain)
                }
                Spacer(minLength: 0)
            }
        }
    }

    private struct StartingPick {
        let label: String
        let weight: Double
        let reps: Int?
    }

    private func startingPicks(_ exercise: ExerciseLogEntry, set: SetEntry) -> [StartingPick] {
        switch set.setType {
        case .warmup:
            let position = warmupPosition(of: set, in: exercise)
            if let ramp = viewModel.waveWarmups(exerciseIndex: exerciseIndex), let step = ramp[safe: position] {
                return [StartingPick(label: "Use \(formatWeight(step.weight)) × \(step.reps)", weight: step.weight, reps: step.reps)]
            }
            if let weights = viewModel.suggestedWarmupWeights(exerciseIndex: exerciseIndex) {
                let step = [weights.warmup1, weights.warmup2][safe: position] ?? weights.warmup2
                return step > 0 ? [StartingPick(label: "Use \(formatWeight(step))", weight: step, reps: nil)] : []
            }
            return []
        case .working where !exercise.hasPrescription:
            var picks: [StartingPick] = []
            if isBarbell {
                picks.append(StartingPick(label: "Bar \(formatWeight(WeightUnit.current.barWeight))", weight: WeightUnit.current.barWeight, reps: nil))
            }
            if let last = viewModel.lastUsedWeights[exercise.exerciseId] {
                picks.append(StartingPick(label: "Last used \(formatWeight(last))", weight: last, reps: nil))
            }
            return picks
        default:
            return []
        }
    }

    // MARK: - Rating

    /// RPE for the set just logged, asked while resting rather than before
    /// logging — optional, and never prefilled.
    private func ratingCard(_ ref: ActiveWorkoutViewModel.LoggedSetRef) -> some View {
        VStack(alignment: .leading, spacing: RQSpacing.sm) {
            HStack {
                Text("How hard was that set?")
                    .font(RQTypography.subheadline)
                    .foregroundColor(RQColors.textPrimary)
                Spacer()
                Button("Skip") { withAnimation { viewModel.skipRating() } }
                    .font(RQTypography.footnote)
                    .foregroundColor(RQColors.textTertiary)
            }
            RPEChips(selected: nil) { value in
                withAnimation { viewModel.rateLoggedSet(ref, rpe: value) }
            }
        }
        .padding(RQSpacing.md)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(RQColors.accent.opacity(0.06)))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(RQColors.accentLight.opacity(0.35), lineWidth: 1))
    }

    // MARK: - Rest Controls + Coach

    private var restControls: some View {
        HStack(spacing: RQSpacing.sm) {
            Button { viewModel.adjustRunningTimer(by: -15) } label: { Text("−15 s").frame(maxWidth: .infinity) }
                .buttonStyle(.rqOutline)
            Button { viewModel.adjustRunningTimer(by: 30) } label: { Text("+30 s").frame(maxWidth: .infinity) }
                .buttonStyle(.rqOutline)
            Button { viewModel.cancelRestTimer() } label: { Text("Skip rest").frame(maxWidth: .infinity) }
                .buttonStyle(.rqOutline)
        }
    }

    /// Post-set coaching for the set just logged, shown while resting — the
    /// one moment mid-workout the user is actually reading the screen.
    @ViewBuilder
    private func coachCard(_ exercise: ExerciseLogEntry) -> some View {
        let feedback = exercise.sets
            .filter(\.isCompleted)
            .compactMap { viewModel.setFeedback[$0.id] }
            .last

        if let feedback {
            HStack(alignment: .top, spacing: RQSpacing.md) {
            RQIconBadge(systemName: "sparkles", tint: feedback.outcome.color)
            VStack(alignment: .leading, spacing: RQSpacing.xs) {
                Text("Coach")
                    .font(RQTypography.footnote)
                    .foregroundColor(RQColors.textSecondary)

                Text(feedback.headline)
                    .font(RQTypography.subheadline)
                    .foregroundColor(RQColors.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)

                Text(feedback.detail)
                    .font(RQTypography.caption)
                    .foregroundColor(RQColors.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(RQSpacing.md)
            .rqGlass(radius: 18)
        }
    }

    // MARK: - Bottom dock

    /// Pinned below the scroll: the Undo banner for the set just logged,
    /// then one primary action — log the live set, move on to the next
    /// exercise, or finish the workout.
    @ViewBuilder
    private func bottomDock(_ exercise: ExerciseLogEntry) -> some View {
        VStack(spacing: RQSpacing.sm) {
            if let logged = viewModel.lastLogged, logged.exerciseIndex == exerciseIndex || exercise.supersetGroup != nil {
                undoBanner(logged)
            }

            if let set = liveSet, !exercise.needsTrainingMax {
                logButton(exercise, set: set)
            } else if !exercise.needsTrainingMax {
                if let next = viewModel.nextExercise {
                    primaryButton(trailingIcon: "arrow.right") {
                        Text("Next: \(next.exerciseName)")
                    } action: {
                        withAnimation(.easeInOut(duration: 0.2)) { viewModel.goToNextExercise() }
                    }
                    Text(nextSummary(next))
                        .font(RQTypography.footnote)
                        .foregroundColor(RQColors.textSecondary)
                } else {
                    primaryButton(leadingIcon: "checkmark") {
                        Text("Finish workout")
                    } action: {
                        viewModel.showFinishConfirmation = true
                    }
                }
            }
        }
        .padding(.horizontal, RQSpacing.screenHorizontal)
        .padding(.top, RQSpacing.sm)
        .padding(.bottom, RQSpacing.xs)
        .background(
            LinearGradient(colors: [RQColors.background.opacity(0), RQColors.background.opacity(0.95)], startPoint: .top, endPoint: .center)
                .ignoresSafeArea()
        )
        .animation(.easeInOut(duration: 0.2), value: viewModel.lastLogged)
    }

    /// "3 sets · 95 lb × 12 to start".
    private func nextSummary(_ next: ExerciseLogEntry) -> String {
        let working = next.sets.filter { $0.setType == .working }
        var text = "\(working.count) set\(working.count == 1 ? "" : "s")"
        if let first = working.first, first.reps > 0 {
            let load = first.weight > 0 ? "\(formatWeight(first.weight)) \(weightUnit) × \(first.reps)" : "\(first.reps) reps"
            text += " · \(load) to start"
        }
        return text
    }

    private func undoBanner(_ logged: ActiveWorkoutViewModel.LoggedSetRef) -> some View {
        let set = viewModel.exercises[safe: logged.exerciseIndex]?.sets.first { $0.id == logged.setId }
        let text = set.map { usesLoad && $0.weight > 0 ? "\(formatWeight($0.weight)) × \($0.reps)" : "\($0.reps) reps" } ?? "set"
        return HStack(spacing: RQSpacing.sm) {
            Image(systemName: "checkmark")
                .font(.system(size: 12, weight: .bold))
                .foregroundColor(RQColors.stateAdvancing)
            Text("Logged \(text)")
                .font(RQTypography.callout)
                .foregroundColor(RQColors.textPrimary)
            Spacer()
            Button("Undo") {
                Task { await viewModel.undoLastLog() }
            }
            .font(RQTypography.callout.weight(.medium))
            .foregroundColor(RQColors.accentInk)
        }
        .padding(.horizontal, RQSpacing.md)
        .padding(.vertical, RQSpacing.sm)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(RQColors.surfaceSecondary))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(RQColors.accentLight.opacity(0.3), lineWidth: 1))
        .transition(.move(edge: .bottom).combined(with: .opacity))
        // Gone after a few seconds; a mistake noticed later is fixed by
        // tapping the set in the list.
        .task(id: logged.setId) {
            try? await Task.sleep(for: .seconds(6))
            if viewModel.lastLogged == logged { withAnimation { viewModel.dismissLastLogged() } }
        }
    }

    private func primaryButton<Label: View>(
        leadingIcon: String? = nil, trailingIcon: String? = nil,
        @ViewBuilder label: () -> Label, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: RQSpacing.sm) {
                if let leadingIcon { Image(systemName: leadingIcon).font(.system(size: 14, weight: .bold)) }
                label().font(RQFont.outfit(17, .medium, relativeTo: .headline)).lineLimit(1)
                if let trailingIcon { Image(systemName: trailingIcon).font(.system(size: 14, weight: .bold)) }
            }
            .foregroundColor(RQColors.onAccent)
            .frame(maxWidth: .infinity, minHeight: 56)
            .background(Capsule().fill(LinearGradient(colors: [RQColors.accentDeep, RQColors.accentLight], startPoint: .leading, endPoint: .trailing)))
            .rqGlow(RQColors.accent, radius: 14, opacity: 0.4)
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func logButton(_ exercise: ExerciseLogEntry, set: SetEntry) -> some View {
        let disabled = (usesLoad && set.weight <= 0) || set.reps <= 0 || set.isSaving
        let isWarmup = set.setType == .warmup

        Button {
            guard let index = liveSetIndex else { return }
            if set.setType == .working, exercise.hasPrescription { hintShownCount += 1 }
            Task {
                await viewModel.completeSet(exerciseIndex: exerciseIndex, setIndex: index)
                advanceSupersetIfNeeded()
            }
        } label: {
            HStack(spacing: RQSpacing.sm) {
                if set.isSaving {
                    ProgressView().tint(isWarmup ? RQColors.warmup : RQColors.onAccent)
                } else {
                    Image(systemName: "checkmark").font(.system(size: 14, weight: .bold))
                }
                Text(logButtonTitle(set: set, isWarmup: isWarmup))
                    .font(RQFont.outfit(17, .medium, relativeTo: .headline))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .foregroundColor(isWarmup ? RQColors.warmup : RQColors.onAccent)
            .frame(maxWidth: .infinity, minHeight: 56)
            .background(
                Capsule().fill(isWarmup
                    ? AnyShapeStyle(Color.clear)
                    : AnyShapeStyle(LinearGradient(colors: [RQColors.accentDeep, RQColors.accentLight], startPoint: .leading, endPoint: .trailing)))
            )
            .overlay(Capsule().strokeBorder(isWarmup ? RQColors.warmup : Color.clear, lineWidth: 1))
            .rqGlow(isWarmup ? .clear : RQColors.accent, radius: 14, opacity: disabled ? 0 : 0.4)
            .opacity(disabled ? 0.35 : 1)
        }
        .buttonStyle(.plain)
        .disabled(disabled)

        if set.setType == .working, exercise.hasPrescription, hintShownCount < 3 {
            Text("Prefilled from your target — one tap if you hit it")
                .font(RQTypography.footnote)
                .foregroundColor(RQColors.textTertiary)
        }
    }

    private func logButtonTitle(set: SetEntry, isWarmup: Bool) -> String {
        let prefix = isWarmup ? "Log warmup" : "Log"
        let untouchedAMRAP = exercise.flatMap { ex in
            ex.waveContext.flatMap { waveStep(ex, set: set, context: $0) }
        }?.isAMRAP == true && set.reps == set.targetReps
        let reps = untouchedAMRAP ? "\(set.reps)+" : "\(set.reps)"
        let core: String
        if usesLoad {
            core = "\(prefix) \(formatWeight(set.weight)) × \(reps)"
        } else {
            core = "\(prefix) \(reps) reps"
        }
        if set.setType == .working, let rpe = set.rpe {
            return "\(core) @\(formatRPE(rpe))"
        }
        return core
    }

    /// After logging a superset member's set, jump straight to the partner —
    /// no rest inside the round. The VM's rest logic is already round-aware
    /// (rest starts only when the round's last member completes).
    private func advanceSupersetIfNeeded() {
        guard exercise?.supersetGroup != nil else { return }
        let members = viewModel.supersetExercises(for: exerciseIndex)
        guard members.count > 1,
              let myPosition = members.firstIndex(where: { $0.index == exerciseIndex }) else { return }

        let partner = members[(myPosition + 1) % members.count]
        if partner.entry.sets.contains(where: { !$0.isCompleted }) {
            withAnimation(.easeInOut(duration: 0.2)) {
                viewModel.currentExerciseIndex = partner.index
            }
        }
    }

    // MARK: - Warmup Suggestion

    private func shouldShowWarmupSuggestion(_ exercise: ExerciseLogEntry) -> Bool {
        !warmupSuggestionDismissed
            && exercise.completedWorkingSetCount == 0
            && !exercise.sets.contains(where: { $0.setType == .warmup })
            && viewModel.shouldSuggestWarmup(exerciseIndex: exerciseIndex)
    }

    /// Suggests ramp weights as guidance text only — warmup sets are never
    /// pre-filled (hard constraint), so Apply inserts empty sets.
    @ViewBuilder
    private func warmupSuggestionCard(_ exercise: ExerciseLogEntry) -> some View {
        let waveWarmups = viewModel.waveWarmups(exerciseIndex: exerciseIndex)
        let warmupCount = waveWarmups?.count ?? 2

        HStack(spacing: RQSpacing.sm) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Coach")
                    .rqLabel()
                    .foregroundColor(RQColors.warmup)
                if let waveWarmups {
                    let ramp = waveWarmups.map { "\(formatWeight($0.weight)) × \($0.reps)" }.joined(separator: ", ")
                    Text("Warm up first? 5/3/1 ramps \(ramp) (40 / 50 / 60% of your TM).")
                        .font(RQTypography.footnote)
                        .foregroundColor(RQColors.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else if let weights = viewModel.suggestedWarmupWeights(exerciseIndex: exerciseIndex) {
                    Text("Cold start — warm up first? Try ~\(formatWeight(weights.warmup1)) then ~\(formatWeight(weights.warmup2)).")
                        .font(RQTypography.footnote)
                        .foregroundColor(RQColors.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Text("Cold start — add a couple of warmup sets first?")
                        .font(RQTypography.footnote)
                        .foregroundColor(RQColors.textSecondary)
                }
            }

            Spacer()

            Button {
                withAnimation {
                    for _ in 0..<warmupCount {
                        viewModel.addSet(exerciseIndex: exerciseIndex, setType: .warmup)
                    }
                    warmupSuggestionDismissed = true
                }
            } label: {
                Text("Add \(warmupCount)")
                    .font(RQTypography.caption)
                    .fontWeight(.semibold)
                    .foregroundColor(RQColors.warmup)
                    .padding(.horizontal, RQSpacing.lg)
                    .padding(.vertical, RQSpacing.sm)
                    .background(RQColors.warmup.opacity(0.12))
                    .clipShape(Capsule())
            }

            Button {
                withAnimation { warmupSuggestionDismissed = true }
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundColor(RQColors.textTertiary)
                    .frame(width: 24, height: 24)
            }
        }
        .padding(RQSpacing.md)
        .rqGlass(radius: 18)
    }

    // MARK: - Ledger

    @ViewBuilder
    private func ledger(_ exercise: ExerciseLogEntry) -> some View {
        let workingSets = exercise.sets.filter { $0.setType == .working }
        let logged = workingSets.filter(\.isCompleted).count

        VStack(alignment: .leading, spacing: RQSpacing.sm) {
            HStack {
                Text(logged > 0 ? "This exercise · tap a set to edit" : "This exercise")
                    .rqLabel()
                    .foregroundColor(RQColors.textTertiary)
                Spacer()
                Text("\(logged) of \(workingSets.count) logged")
                    .rqLabel()
                    .foregroundColor(RQColors.textSecondary)
            }
            .padding(.top, RQSpacing.md)

            // Add-warmup entry point — visible until the working sets begin.
            if exercise.completedWorkingSetCount == 0 {
                addRowButton(label: "Warm up", color: RQColors.warmup) {
                    withAnimation { viewModel.addSet(exerciseIndex: exerciseIndex, setType: .warmup) }
                }
            }

            ForEach(exercise.sets.indices, id: \.self) { index in
                if let set = exercise.sets[safe: index] {
                    SwipeToDeleteWrapper {
                        ledgerRow(exercise, set: set, index: index)
                    } onDelete: {
                        // A logged set is removed from its edit sheet, behind
                        // a confirmation; an unlogged one holds no data.
                        if set.isCompleted {
                            editing = EditTarget(index: index)
                        } else {
                            Task { await viewModel.removeSet(exerciseIndex: exerciseIndex, setIndex: index) }
                        }
                    }
                }
            }

            Menu {
                Button("Working set") {
                    withAnimation { viewModel.addSet(exerciseIndex: exerciseIndex, setType: .working) }
                }
                Button("Drop set") {
                    withAnimation { viewModel.addSet(exerciseIndex: exerciseIndex, setType: .drop) }
                }
                Button("Failure set") {
                    withAnimation { viewModel.addSet(exerciseIndex: exerciseIndex, setType: .failure) }
                }
                // Optional, and never prefilled — like a warm-up.
                Button("Cool-down set") {
                    withAnimation { viewModel.addSet(exerciseIndex: exerciseIndex, setType: .cooldown) }
                }
            } label: {
                addRowLabel(label: "Set", color: RQColors.textTertiary)
            }
        }
    }

    @ViewBuilder
    private func ledgerRow(_ exercise: ExerciseLogEntry, set: SetEntry, index: Int) -> some View {
        let isLive = index == liveSetIndex
        let previous = set.setType == .working ? previousWorkingSet(for: set, in: exercise) : nil

        HStack(spacing: RQSpacing.md) {
            ledgerBadge(exercise, set: set)

            VStack(alignment: .leading, spacing: 1) {
                let step = exercise.waveContext.flatMap { waveStep(exercise, set: set, context: $0) }
                // The "+" marks the prescribed minimum; once the lifter has
                // edited the reps the row shows what they're about to log.
                ledgerValueLine(set: set, isAMRAP: step?.isAMRAP == true && !set.isCompleted && set.reps == set.targetReps)

                if let step {
                    Text("\(Int((step.percent * (exercise.waveContext?.sessionLoadFactor ?? 1) * 100).rounded()))% of TM" + (step.isAMRAP ? " · as many as you can" : ""))
                        .font(RQTypography.footnote)
                        .foregroundColor(RQColors.textTertiary)
                }

                if let previous {
                    Text("last · \(previousLine(previous))")
                        .font(RQTypography.footnote)
                        .foregroundColor(RQColors.textTertiary)
                }

                if let note = set.notes, !note.isEmpty {
                    Text(note)
                        .font(RQTypography.footnote)
                        .foregroundColor(RQColors.textTertiary)
                        .lineLimit(1)
                }
            }

            Spacer()

            if set.isCompleted {
                verdictTag(set: set, previous: previous, isWave: exercise.waveContext != nil)
                Image(systemName: "pencil")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(RQColors.textTertiary)
            } else if isLive {
                Text("Now")
                    .rqLabel()
                    .foregroundColor(set.setType == .warmup ? RQColors.warmup : RQColors.accent)
            } else {
                Text("Up next")
                    .rqLabel()
                    .foregroundColor(RQColors.textTertiary)
            }
        }
        .padding(.horizontal, RQSpacing.md)
        .padding(.vertical, RQSpacing.sm)
        .rqGlass(radius: 16, highlighted: isLive)
        .opacity(set.isCompleted || isLive ? 1 : 0.55)
        .contentShape(Rectangle())
        .onTapGesture {
            // Edit, never un-log: a stray tap used to erase a logged set.
            if set.isCompleted { editing = EditTarget(index: index) }
        }
    }

    @ViewBuilder
    private func ledgerBadge(_ exercise: ExerciseLogEntry, set: SetEntry) -> some View {
        let color = setTypeColor(set.setType)

        if set.isCompleted {
            Image(systemName: "checkmark")
                .font(.system(size: 11, weight: .bold))
                .foregroundColor(RQColors.onAccent)
                .frame(width: 24, height: 24)
                .background(Circle().fill(color))
                .shadow(color: color.opacity(0.5), radius: 5)
        } else {
            Text(ledgerBadgeLabel(exercise, set: set))
                .font(RQTypography.footnote.weight(.medium))
                .foregroundColor(set.setType == .working ? RQColors.textTertiary : color)
                .frame(width: 24, height: 24)
                .overlay(
                    Circle().stroke(
                        set.setType == .working ? RQColors.surfaceTertiary : color.opacity(0.5),
                        lineWidth: 1
                    )
                )
        }
    }

    private func ledgerBadgeLabel(_ exercise: ExerciseLogEntry, set: SetEntry) -> String {
        switch set.setType {
        case .warmup: return "W\(warmupPosition(of: set, in: exercise) + 1)"
        case .working: return "\(workingPosition(of: set, in: exercise) + 1)"
        case .drop: return "D"
        case .failure: return "F"
        case .cooldown: return "C"
        }
    }

    @ViewBuilder
    private func ledgerValueLine(set: SetEntry, isAMRAP: Bool = false) -> some View {
        HStack(spacing: 4) {
            if usesLoad {
                Text("\(set.weight > 0 ? formatWeight(set.weight) : "—") \(weightUnit) × \(set.reps)\(isAMRAP ? "+" : "")")
                    .font(RQFont.outfit(13, .medium))
                    .foregroundColor(set.isCompleted ? RQColors.textPrimary : RQColors.textSecondary)
            } else {
                Text("\(set.reps) reps")
                    .font(RQFont.outfit(13, .medium))
                    .foregroundColor(set.isCompleted ? RQColors.textPrimary : RQColors.textSecondary)
            }

            if let rpe = set.rpe, set.isCompleted {
                Text("@\(formatRPE(rpe))")
                    .font(RQFont.outfit(12, .medium))
                    .foregroundColor(RQColors.stateHolding)
            }
        }
    }

    /// Per-set verdict against the same position last session. PR outranks
    /// BEAT; a lighter or shorter set reads MISS in the backing color — a
    /// fact, not a judgment (the single off-day logic decides what it means).
    @ViewBuilder
    private func verdictTag(set: SetEntry, previous: WorkoutSet?, isWave: Bool = false) -> some View {
        if set.prType != nil {
            tagPill("PR", color: RQColors.accentLight)
        } else if isWave, set.setType == .working, set.targetReps > 0 {
            // The wave is the comparison: did the set meet its prescription.
            if set.weight >= set.targetWeight && set.reps >= set.targetReps {
                tagPill(set.reps > set.targetReps ? "▲ +\(set.reps - set.targetReps)" : "Hit", color: RQColors.stateAdvancing)
            } else {
                tagPill("▼ Miss", color: RQColors.stateBacking)
            }
        } else if let previous, set.setType == .working, set.targetReps > 0,
                  set.targetWeight > 0, set.targetWeight < previous.weight - WeightUnit.current.fineStep / 2 {
            // A deliberately lighter prescription (easing back in after time
            // off, a deload) is judged against what was asked, not against
            // last time's heavier set — doing exactly the plan isn't a miss.
            if set.weight >= set.targetWeight && set.reps >= set.targetReps {
                tagPill("Hit", color: RQColors.stateAdvancing)
            } else {
                tagPill("▼ Miss", color: RQColors.stateBacking)
            }
        } else if let previous, set.setType == .working {
            // "Same load" within half the smallest plate step, not exactly:
            // after a unit switch last session's 155 lb reads 70.31 kg, and the
            // 70 kg loaded today is the same bar, not a miss.
            let sameLoad = abs(set.weight - previous.weight) < WeightUnit.current.fineStep / 2
            let beat = (set.weight > previous.weight && !sameLoad)
                || (sameLoad && set.reps > previous.reps)
            let match = sameLoad && set.reps == previous.reps

            if beat {
                tagPill("▲ Beat", color: RQColors.stateAdvancing)
            } else if match {
                tagPill("Match", color: RQColors.textSecondary)
            } else {
                tagPill("▼ Miss", color: RQColors.stateBacking)
            }
        }
    }

    private func tagPill(_ text: String, color: Color) -> some View {
        Text(text)
            .font(RQTypography.tag)
            .foregroundColor(color)
            .padding(.horizontal, RQSpacing.sm)
            .padding(.vertical, 3)
            .background(color.opacity(0.12))
            .clipShape(Capsule())
    }

    @ViewBuilder
    private func addRowButton(label: String, color: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            addRowLabel(label: label, color: color)
        }
        .buttonStyle(.plain)
    }

    private func addRowLabel(label: String, color: Color) -> some View {
        HStack(spacing: RQSpacing.xs) {
            Image(systemName: "plus")
                .font(.system(size: 10, weight: .semibold))
            Text(label)
                .font(RQTypography.caption)
        }
        .foregroundColor(color)
        .frame(maxWidth: .infinity)
        .padding(.vertical, RQSpacing.sm)
        .overlay(
            Capsule()
                .stroke(style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
                .foregroundColor(color.opacity(0.4))
        )
        .contentShape(Rectangle())
    }

    // MARK: - Actions

    private func adjustWeight(by delta: Double) {
        guard let index = liveSetIndex, let set = liveSet else { return }
        viewModel.updateWeight(exerciseIndex: exerciseIndex, setIndex: index, weight: max(0, set.weight + delta))
    }

    private func adjustReps(by delta: Int) {
        guard let index = liveSetIndex, let set = liveSet else { return }
        viewModel.updateReps(exerciseIndex: exerciseIndex, setIndex: index, reps: max(0, set.reps + delta))
    }

    // MARK: - Helpers

    private func workingPosition(of set: SetEntry, in exercise: ExerciseLogEntry) -> Int {
        exercise.sets.filter { $0.setType == .working }.firstIndex(where: { $0.id == set.id }) ?? 0
    }

    private func warmupPosition(of set: SetEntry, in exercise: ExerciseLogEntry) -> Int {
        exercise.sets.filter { $0.setType == .warmup }.firstIndex(where: { $0.id == set.id }) ?? 0
    }

    /// Positional comparison: this working set's counterpart from last
    /// session. previousSets is already filtered to working-only at load.
    /// Positional comparison to last session. Meaningless for a wave lift —
    /// last session was a different wave at different percentages — so those
    /// compare to the prescription instead (see `verdictTag`).
    private func previousWorkingSet(for set: SetEntry, in exercise: ExerciseLogEntry) -> WorkoutSet? {
        guard set.setType == .working, exercise.waveContext == nil else { return nil }
        let position = workingPosition(of: set, in: exercise)
        return exercise.previousSets.first?[safe: position]
    }

    private func setTypeColor(_ type: SetType) -> Color {
        switch type {
        case .warmup: return RQColors.warmup
        case .working: return RQColors.accent
        case .cooldown: return RQColors.cooldown
        case .drop: return RQColors.dropSet
        case .failure: return RQColors.failure
        }
    }

    private func formatWeight(_ weight: Double) -> String {
        weight.truncatingRemainder(dividingBy: 1) == 0
            ? String(format: "%.0f", weight)
            : String(format: "%.1f", weight)
    }

    private func formatRPE(_ value: Double) -> String {
        String(format: "%.0f", value)
    }
}
