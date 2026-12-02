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

    @State private var showWeightEntry = false
    @State private var showRepsEntry = false
    @State private var weightEntryText = ""
    @State private var repsEntryText = ""
    @State private var setToDelete: Int?
    @State private var showDeleteConfirmation = false
    @State private var warmupSuggestionDismissed = false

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

    var body: some View {
        guard let exercise else { return AnyView(EmptyView()) }

        return AnyView(
            VStack(spacing: 0) {
                heroRing(exercise)
                    .padding(.top, RQSpacing.sm)
                    .padding(.bottom, RQSpacing.lg)

                ScrollView {
                    VStack(spacing: RQSpacing.md) {
                        if let group = exercise.supersetGroup {
                            supersetStrip(exercise, group: group)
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

                        if let set = liveSet, set.setType == .working, !exercise.needsTrainingMax {
                            targetLastCard(exercise, set: set)
                        }

                        if let set = liveSet, !exercise.needsTrainingMax {
                            if usesLoad {
                                weightBlock(exercise, set: set)
                            }
                            repsBlock(exercise, set: set)
                            if set.setType == .working {
                                rpeBlock(set: set)
                            }
                        }

                        if viewModel.restTimerActive {
                            restControls
                            coachCard(exercise)
                        }

                        if let set = liveSet, !exercise.needsTrainingMax {
                            logButton(exercise, set: set)
                        }

                        if shouldShowWarmupSuggestion(exercise) {
                            warmupSuggestionCard(exercise)
                        }

                        ledger(exercise)
                    }
                    .padding(.horizontal, RQSpacing.screenHorizontal)
                    .padding(.top, RQSpacing.xs)
                    .padding(.bottom, RQSpacing.xxxl)
                }
                .scrollDismissesKeyboard(.interactively)
            }
            .alert("Enter weight", isPresented: $showWeightEntry) {
                TextField("Weight (\(weightUnit))", text: $weightEntryText)
                    .keyboardType(.decimalPad)
                Button("Set") {
                    if let index = liveSetIndex, let weight = Double(weightEntryText), weight >= 0 {
                        viewModel.updateWeight(exerciseIndex: exerciseIndex, setIndex: index, weight: weight)
                    }
                }
                Button("Cancel", role: .cancel) {}
            }
            .alert("Enter reps", isPresented: $showRepsEntry) {
                TextField("Reps", text: $repsEntryText)
                    .keyboardType(.numberPad)
                Button("Set") {
                    if let index = liveSetIndex, let reps = Int(repsEntryText), reps >= 0 {
                        viewModel.updateReps(exerciseIndex: exerciseIndex, setIndex: index, reps: reps)
                    }
                }
                Button("Cancel", role: .cancel) {}
            }
            .alert("Delete set?", isPresented: $showDeleteConfirmation) {
                Button("Delete", role: .destructive) {
                    if let index = setToDelete {
                        Task { await viewModel.removeSet(exerciseIndex: exerciseIndex, setIndex: index) }
                    }
                    setToDelete = nil
                }
                Button("Cancel", role: .cancel) { setToDelete = nil }
            } message: {
                if let index = setToDelete, let set = exercise.sets[safe: index], set.isCompleted {
                    Text("This set has been logged. Deleting it will remove it from your workout record.")
                } else {
                    Text("Are you sure you want to remove this set?")
                }
            }
        )
    }

    // MARK: - Hero Ring

    @ViewBuilder
    private func heroRing(_ exercise: ExerciseLogEntry) -> some View {
        let workingSets = exercise.sets.filter { $0.setType == .working }
        let segmentCount = max(workingSets.count, 1)
        let filledCount = workingSets.filter(\.isCompleted).count

        ZStack {
            segmentedRing(count: segmentCount, filled: filledCount, live: viewModel.restTimerActive ? nil : liveWorkingPosition(exercise))
                .frame(width: 220, height: 220)

            // Between sets the same ring counts the rest down — no separate
            // timer screen, so nothing jumps around mid-workout.
            if viewModel.restTimerActive {
                Circle()
                    .trim(from: 0, to: viewModel.restTimerProgress)
                    .stroke(RQColors.accentLight, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .frame(width: 186, height: 186)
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
                    Button { presentWeightEntry(set) } label: {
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

                    Button { presentRepsEntry(set) } label: {
                        Text("× \(set.reps) rep\(set.reps == 1 ? "" : "s")")
                            .font(RQTypography.headline)
                            .foregroundColor(RQColors.textPrimary)
                    }
                    .buttonStyle(.plain)
                } else {
                    Button { presentRepsEntry(set) } label: {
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
                                .font(RQFont.outfit(10))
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
                            .font(RQFont.outfit(10))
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
                    Text("pick a weight you can lift \(exercise.repRangeDisplay) times")
                        .font(RQFont.outfit(10))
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
                            .font(RQFont.outfit(9, isCurrent ? .medium : .regular))
                            .foregroundColor(isCurrent ? RQColors.textPrimary : RQColors.textTertiary)
                    }
                }
            }
            Text("TM ")
                .font(RQFont.outfit(10))
                .foregroundColor(RQColors.textTertiary)
            + Text(formatWeight(context.trainingMax))
                .font(RQFont.outfit(10, .medium))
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
                .font(RQFont.outfit(10))
                .foregroundColor(RQColors.textTertiary)
        } else {
            // Green when the set meets or beats the target on both counts,
            // amber when it falls short on either.
            let atOrAbove = weightDelta >= -0.001 && repsDelta >= 0
            Text(deviationText(weightDelta: weightDelta, repsDelta: repsDelta))
                .font(RQFont.outfit(10, .medium))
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

    // MARK: - Weight Block

    @ViewBuilder
    private func weightBlock(_ exercise: ExerciseLogEntry, set: SetEntry) -> some View {
        let showPlates = (exercise.equipment == "barbell" || exercise.equipment == "smith_machine")
            && set.weight > WeightUnit.current.barWeight

        VStack(alignment: .leading, spacing: RQSpacing.sm) {
            HStack(spacing: RQSpacing.xs) {
                stepperButton("−\(formatWeight(coarseIncrement))") { adjustWeight(set, by: -coarseIncrement) }
                stepperButton(icon: "minus") { adjustWeight(set, by: -fineIncrement) }

                Spacer(minLength: RQSpacing.xs)

                if showPlates {
                    Button { presentWeightEntry(set) } label: {
                        PlateBreakdownView(weight: set.weight)
                    }
                    .buttonStyle(.plain)
                } else {
                    Button { presentWeightEntry(set) } label: {
                        Text(set.weight > 0 ? formatWeight(set.weight) : "—")
                            .font(RQTypography.numbers)
                            .foregroundColor(set.weight > 0 ? RQColors.textPrimary : RQColors.textTertiary)
                    }
                    .buttonStyle(.plain)
                }

                Spacer(minLength: RQSpacing.xs)

                stepperButton(icon: "plus") { adjustWeight(set, by: fineIncrement) }
                stepperButton("+\(formatWeight(coarseIncrement))") { adjustWeight(set, by: coarseIncrement) }
            }
        }
        .padding(RQSpacing.md)
        .rqGlass(radius: 18)
    }

    // MARK: - Reps Block

    @ViewBuilder
    private func repsBlock(_ exercise: ExerciseLogEntry, set: SetEntry) -> some View {
        HStack(spacing: RQSpacing.sm) {
            Text("Reps")
                .rqLabel()
                .foregroundColor(RQColors.textTertiary)

            Button { presentRepsEntry(set) } label: {
                Text("\(set.reps)")
                    .font(RQTypography.numbers)
                    .foregroundColor(RQColors.textPrimary)
            }
            .buttonStyle(.plain)

            if set.setType == .working, exercise.hasPrescription {
                let isAMRAP = exercise.waveContext.flatMap { waveStep(exercise, set: set, context: $0) }?.isAMRAP == true
                repsStatusNote(reps: set.reps, target: set.targetReps, isAMRAP: isAMRAP)
            }

            Spacer()

            stepperButton(icon: "minus") {
                if set.reps > 0, let index = liveSetIndex {
                    viewModel.updateReps(exerciseIndex: exerciseIndex, setIndex: index, reps: set.reps - 1)
                }
            }
            stepperButton(icon: "plus") {
                if let index = liveSetIndex {
                    viewModel.updateReps(exerciseIndex: exerciseIndex, setIndex: index, reps: set.reps + 1)
                }
            }
        }
        .padding(.horizontal, RQSpacing.md)
        .padding(.vertical, RQSpacing.sm)
        .rqGlass(radius: 18)
    }

    /// On a + set the target is a floor, so the note says so instead of
    /// "on target" — a lifter who logs the minimum has missed the point.
    @ViewBuilder
    private func repsStatusNote(reps: Int, target: Int, isAMRAP: Bool = false) -> some View {
        let delta = reps - target
        if isAMRAP, delta == 0 {
            Text("\(target) is the minimum — log what you get")
                .font(RQFont.outfit(10, .medium))
                .foregroundColor(RQColors.accent)
        } else if isAMRAP, delta > 0 {
            Text("+\(delta) past the minimum")
                .font(RQFont.outfit(10, .medium))
                .foregroundColor(RQColors.stateAdvancing)
        } else if delta == 0 {
            Text("on target")
                .font(RQFont.outfit(10, .medium))
                .foregroundColor(RQColors.stateAdvancing)
        } else if delta > 0 {
            Text("+\(delta) vs target")
                .font(RQFont.outfit(10, .medium))
                .foregroundColor(RQColors.stateAdvancing)
        } else {
            Text("\(delta) vs target")
                .font(RQFont.outfit(10, .medium))
                .foregroundColor(RQColors.stateHolding)
        }
    }

    // MARK: - RPE Block

    /// Whole numbers only, never prefilled: a target-seeded default would feed
    /// fabricated effort into the progression engine. Unrated stays nil and
    /// the engine degrades cleanly.
    @ViewBuilder
    private func rpeBlock(set: SetEntry) -> some View {
        VStack(alignment: .leading, spacing: RQSpacing.sm) {
            HStack {
                Text("RPE")
                    .rqLabel()
                    .foregroundColor(RQColors.textTertiary)
                Spacer()
                if let rpe = set.rpe {
                    Text(repsLeftText(rpe: rpe))
                        .font(RQFont.outfit(10, .medium))
                        .foregroundColor(rpeHeat(Int(rpe)))
                } else {
                    Text("Optional")
                        .font(RQTypography.caption)
                        .foregroundColor(RQColors.textTertiary)
                }
            }

            HStack(spacing: 4) {
                ForEach(1...10, id: \.self) { value in
                    rpeChip(value: value, set: set)
                }
            }
        }
        .padding(RQSpacing.md)
        .rqGlass(radius: 18)
    }

    @ViewBuilder
    private func rpeChip(value: Int, set: SetEntry) -> some View {
        let isSelected = set.rpe.map { Int($0) == value } ?? false
        Button {
            guard let index = liveSetIndex else { return }
            viewModel.updateRPE(
                exerciseIndex: exerciseIndex,
                setIndex: index,
                rpe: isSelected ? nil : Double(value)
            )
        } label: {
            Text("\(value)")
                .font(RQFont.outfit(13, isSelected ? .medium : .regular))
                .foregroundColor(isSelected ? RQColors.accentInk : RQColors.textSecondary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 7)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(isSelected ? RQColors.accent.opacity(0.15) : Color.clear)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(isSelected ? RQColors.accentLight : Color.white.opacity(0.1), lineWidth: 1)
                )
        }
        .buttonStyle(.plain)
    }

    private func rpeHeat(_ value: Int) -> Color {
        switch value {
        case ...5: return RQColors.stateAdvancing
        case 6...8: return RQColors.stateHolding
        default: return RQColors.stateBacking
        }
    }

    private func repsLeftText(rpe: Double) -> String {
        let left = max(0, 10 - Int(rpe))
        if left == 0 { return "max effort" }
        return "\(left) rep\(left == 1 ? "" : "s") left"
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

    // MARK: - Log Button

    @ViewBuilder
    private func logButton(_ exercise: ExerciseLogEntry, set: SetEntry) -> some View {
        let disabled = (usesLoad && set.weight <= 0) || set.reps <= 0 || set.isSaving
        let isWarmup = set.setType == .warmup

        VStack(spacing: RQSpacing.sm) {
            Button {
                guard let index = liveSetIndex else { return }
                Task {
                    await viewModel.completeSet(exerciseIndex: exerciseIndex, setIndex: index)
                    advanceSupersetIfNeeded()
                }
            } label: {
                HStack(spacing: RQSpacing.sm) {
                    if set.isSaving {
                        ProgressView()
                            .tint(isWarmup ? RQColors.warmup : RQColors.onAccent)
                    } else {
                        Image(systemName: "checkmark")
                            .font(.system(size: 13, weight: .bold))
                    }
                    Text(logButtonTitle(set: set, isWarmup: isWarmup))
                        .font(RQTypography.button)
                }
                .foregroundColor(isWarmup ? RQColors.warmup : RQColors.onAccent)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 15)
                .background(
                    Capsule().fill(isWarmup
                        ? AnyShapeStyle(Color.clear)
                        : AnyShapeStyle(LinearGradient(colors: [RQColors.accentDeep, RQColors.accentLight], startPoint: .leading, endPoint: .trailing)))
                )
                .overlay(Capsule().strokeBorder(isWarmup ? RQColors.warmup : Color.clear, lineWidth: 1))
                .rqGlow(isWarmup ? .clear : RQColors.accent, radius: 14, opacity: disabled ? 0 : 0.4)
                .opacity(disabled ? 0.35 : 1)
            }
            .disabled(disabled)

            if set.setType == .working, exercise.hasPrescription {
                Text("Prefilled from your target — one tap if you hit it")
                    .font(RQTypography.caption)
                    .foregroundColor(RQColors.textTertiary)
            }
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
                Text("This exercise")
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
                        setToDelete = index
                        showDeleteConfirmation = true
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
                        .font(RQFont.outfit(10))
                        .foregroundColor(RQColors.textTertiary)
                }

                if let previous {
                    Text("last · \(previousLine(previous))")
                        .font(RQFont.outfit(10))
                        .foregroundColor(RQColors.textTertiary)
                }

                if let note = set.notes, !note.isEmpty {
                    Text(note)
                        .font(RQFont.outfit(10))
                        .foregroundColor(RQColors.textTertiary)
                        .lineLimit(1)
                }
            }

            Spacer()

            if set.isCompleted {
                verdictTag(set: set, previous: previous, isWave: exercise.waveContext != nil)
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
            if set.isCompleted {
                Task { await viewModel.uncompleteSet(exerciseIndex: exerciseIndex, setIndex: index) }
            }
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
                .font(RQFont.outfit(10, .medium))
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

    private func adjustWeight(_ set: SetEntry, by delta: Double) {
        guard let index = liveSetIndex else { return }
        let next = max(0, set.weight + delta)
        viewModel.updateWeight(exerciseIndex: exerciseIndex, setIndex: index, weight: next)
    }

    private func presentWeightEntry(_ set: SetEntry) {
        weightEntryText = set.weight > 0 ? formatWeight(set.weight) : ""
        showWeightEntry = true
    }

    private func presentRepsEntry(_ set: SetEntry) {
        repsEntryText = set.reps > 0 ? "\(set.reps)" : ""
        showRepsEntry = true
    }

    // MARK: - Helpers

    private func stepperButton(_ label: String = "", icon: String? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Group {
                if let icon {
                    Image(systemName: icon)
                        .font(.system(size: 14, weight: .semibold))
                } else {
                    Text(label)
                        .font(RQFont.outfit(12, .medium))
                }
            }
            .foregroundColor(RQColors.textPrimary)
            .frame(width: 44, height: 44)
            .background(Circle().fill(Color.white.opacity(0.06)))
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
    }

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
