import SwiftUI

struct ActiveWorkoutView: View {
    /// The long-layoff TM cut in the welcome-back prompt; on by default.
    @State private var cutTrainingMax = true
    /// Welcome-back prompt: restart the 5/3/1 cycle on every day of the
    /// program, not only today's lifts.
    @State private var restartProgram = true
    @State private var showCycleRestart = false
    @State private var showAddExercise = false
    @Bindable var viewModel: ActiveWorkoutViewModel
    let onDismiss: () -> Void

    @Environment(WorkoutCoordinator.self) private var coordinator

    var body: some View {
        NavigationStack {
            ZStack {
                // Main workout content. Rest lives in the set logger's hero
                // ring now — no full-screen timer overlay.
                workoutContent

                // PR celebration overlay
                if let celebration = viewModel.prCelebration {
                    Rectangle()
                        .fill(.ultraThinMaterial)
                        .ignoresSafeArea()
                        .transition(.opacity)
                        .onTapGesture {
                            withAnimation(.spring(response: 0.3)) {
                                viewModel.prCelebration = nil
                            }
                        }

                    PRCelebrationView(celebration: celebration) {
                        withAnimation(.spring(response: 0.3)) {
                            viewModel.prCelebration = nil
                        }
                    }
                    .transition(.scale(scale: 0.8).combined(with: .opacity))
                }

                // Loading overlay
                if viewModel.isLoading && viewModel.exercises.isEmpty {
                    LoadingOverlay(message: "Starting workout...")
                }

                // Workout complete transition overlay
                if viewModel.isCompleting {
                    workoutCompleteOverlay
                        .transition(.opacity)
                }
            }
            .animation(.spring(response: 0.35), value: viewModel.prCelebration != nil)
            .animation(.easeInOut(duration: 0.3), value: viewModel.isCompleting)
            .rqScreenBackground()
            .toolbar(.hidden, for: .navigationBar)
            .alert("Finish workout?", isPresented: $viewModel.showFinishConfirmation) {
                Button("Finish", role: .none) {
                    Task { await viewModel.completeWorkout() }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text(finishMessage)
            }
            .sheet(isPresented: $showAddExercise) {
                ExercisePickerView { exercise in
                    Task { await viewModel.addExercise(exercise) }
                }
            }
            .sheet(isPresented: $showCycleRestart) {
                if let template = viewModel.cycleRestartTemplate {
                    CycleRestartSheet(template: template, workout: viewModel)
                }
            }
            .alert("Abandon workout?", isPresented: $viewModel.showAbandonConfirmation) {
                Button("Abandon", role: .destructive) {
                    Task {
                        await viewModel.abandonWorkout()
                        onDismiss()
                    }
                }
                Button("Keep going", role: .cancel) {}
            } message: {
                Text("Your logged sets will be saved, but the session will be marked as abandoned.")
            }
            .alert("Incomplete working sets", isPresented: $viewModel.showIncompleteWorkingSetsAlert) {
                Button("Continue anyway") {
                    withAnimation(.easeInOut(duration: 0.15)) {
                        viewModel.confirmPendingNavigation()
                    }
                }
                Button("Stay here", role: .cancel) {
                    viewModel.pendingNavigationAction = nil
                }
            } message: {
                if let exercise = viewModel.currentExercise {
                    Text("You've completed \(exercise.completedWorkingSetCount) of \(exercise.targetSets) working sets for \(exercise.exerciseName).")
                } else {
                    Text("You still have unfinished working sets for this exercise.")
                }
            }
            .sheet(isPresented: $viewModel.showExerciseSubstitution) {
                if let exercise = viewModel.currentExercise {
                    ExerciseSubstitutionView(currentExercise: exercise) { newExercise in
                        Task {
                            await viewModel.substituteExercise(
                                at: viewModel.currentExerciseIndex,
                                with: newExercise
                            )
                        }
                    }
                }
            }
            .fullScreenCover(item: summaryBinding) { summary in
                WorkoutSummaryView(summary: summary) {
                    onDismiss()
                }
            }
            .task {
                // Skip if already restored from saved state
                guard viewModel.sessionId == nil else { return }
                if let template = coordinator.selectedTemplate,
                   let day = coordinator.selectedWorkoutDay {
                    let date = coordinator.selectedWorkoutDate ?? Date()
                    await viewModel.startWorkout(template: template, day: day, date: date)
                }
            }
            .interactiveDismissDisabled()
        }
    }

    /// Sets logged and volume, plus any working sets left unlogged — so
    /// skipping ahead mid-workout is never questioned, but finishing says
    /// what's missing.
    private var finishMessage: String {
        var text = "\(viewModel.totalCompletedSets) set\(viewModel.totalCompletedSets == 1 ? "" : "s") completed · \(formattedVolume) total volume"
        let unfinished = viewModel.unfinishedExercises
        if !unfinished.isEmpty {
            let list = unfinished.prefix(3).map { "\($0.name) (\($0.missing))" }.joined(separator: ", ")
            let more = unfinished.count > 3 ? " and \(unfinished.count - 3) more" : ""
            text += "\n\nNot logged: \(list)\(more)."
        }
        return text
    }

    // MARK: - Header

    /// Minimize and the session menu on the left, day and clock in the
    /// middle, Finish on the right. Drawn by hand rather than as toolbar
    /// items: iOS 26 wraps toolbar items in its own glass capsules.
    private var header: some View {
        HStack(spacing: RQSpacing.sm) {
            Button {
                coordinator.minimize()
            } label: {
                RQCircleIcon(systemName: "chevron.down", size: 34)
            }
            .accessibilityLabel("Minimize workout")

            Menu {
                if let exercise = viewModel.currentExercise {
                    Button {
                        viewModel.showExerciseSubstitution = true
                    } label: {
                        Label("Swap \(exercise.exerciseName)", systemImage: "arrow.left.arrow.right")
                    }
                }
                Button {
                    showAddExercise = true
                } label: {
                    Label("Add an exercise", systemImage: "plus")
                }
                Button {
                    viewModel.restTimerEnabled.toggle()
                } label: {
                    Label(
                        viewModel.restTimerEnabled ? "Rest timer: on · \(formattedRestDuration)" : "Rest timer: off",
                        systemImage: viewModel.restTimerEnabled ? "timer" : "timer.slash"
                    )
                }
                Divider()
                if viewModel.cycleRestartTemplate != nil {
                    Button {
                        showCycleRestart = true
                    } label: {
                        Label("Restart 5/3/1 cycle", systemImage: "arrow.counterclockwise")
                    }
                    Divider()
                }
                Button(role: .destructive) {
                    viewModel.showAbandonConfirmation = true
                } label: {
                    Label("Abandon workout", systemImage: "xmark.circle")
                }
            } label: {
                RQCircleIcon(systemName: "ellipsis", size: 34)
            }
            .accessibilityLabel("Workout options")

            Spacer(minLength: 0)

            VStack(spacing: 1) {
                Text(viewModel.dayName)
                    .font(RQTypography.headline)
                    .foregroundColor(RQColors.textPrimary)
                HStack(spacing: RQSpacing.xs) {
                    Text(viewModel.elapsedDisplay)
                        .font(RQTypography.caption)
                        .monospacedDigit()
                        .foregroundColor(RQColors.textSecondary)
                    if viewModel.isOffline {
                        Image(systemName: "wifi.slash")
                            .font(.system(size: 9))
                            .foregroundColor(RQColors.warning)
                    }
                    if viewModel.hasPendingSets {
                        HStack(spacing: 2) {
                            Image(systemName: "arrow.triangle.2.circlepath")
                                .font(.system(size: 9))
                            Text("\(viewModel.pendingSetCount)")
                                .font(RQTypography.caption)
                        }
                        .foregroundColor(RQColors.warning)
                    }
                }
            }

            Spacer(minLength: 0)

            Button {
                viewModel.showFinishConfirmation = true
            } label: {
                // Everything logged: Finish becomes the screen's primary
                // action; until then it stays a quiet glass pill.
                if viewModel.isWorkoutComplete {
                    HStack(spacing: 4) {
                        Image(systemName: "checkmark")
                            .font(.system(size: 11, weight: .bold))
                        Text("Finish")
                    }
                    .font(RQTypography.footnote.weight(.medium))
                    .foregroundColor(RQColors.onAccent)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(Capsule().fill(LinearGradient(colors: [RQColors.accentDeep, RQColors.accentLight], startPoint: .leading, endPoint: .trailing)))
                    .rqGlow(radius: 8, opacity: 0.4)
                } else {
                    Text("Finish")
                        .font(RQTypography.footnote)
                        .foregroundColor(RQColors.textPrimary)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(Capsule().fill(Color.white.opacity(0.06)))
                }
            }
            // The left side holds two buttons; balance it so the title stays
            // centred.
            .frame(minWidth: 76, alignment: .trailing)
        }
        .padding(.horizontal, RQSpacing.screenHorizontal)
        .padding(.top, RQSpacing.xs)
        .padding(.bottom, RQSpacing.md)
    }

    // MARK: - Workout Content

    @ViewBuilder
    private var workoutContent: some View {
        VStack(spacing: 0) {
            header

            // Workout progress bar
            if !viewModel.exercises.isEmpty {
                workoutProgressBar
            }

            // Back after time off: ease in or continue. Shown before the
            // performance deload prompt, which waits behind it.
            if let pending = viewModel.pendingReturn {
                returnBanner(pending)
            } else if let pending = viewModel.pendingDeload {
                // Performance-based deload prompt (take it or keep progressing)
                performanceDeloadBanner(pending)
            }

            if let notice = viewModel.offlineStartNotice {
                offlineStartBanner(notice)
            }

            // Proactive deload suggestion banner
            if let suggestion = viewModel.deloadSuggestion {
                deloadSuggestionBanner(suggestion)
            }

            // 5/3/1 cycle-end verdict that departed from the book: offered
            // back with the book's alternative, on the lift it concerns.
            if let exercise = viewModel.currentExercise,
               let context = exercise.waveContext,
               let review = context.pendingReview {
                trainingMaxReviewBanner(exercise, context: context, review: review)
            }

            // Exercise selector with integrated navigation + rest timer
            if !viewModel.exercises.isEmpty {
                exerciseSelector
            }

            // One exercise per screen: the set logger owns its own internal
            // scroll so the hero ring stays pinned. Superset members page
            // between each other (the logger auto-advances on log).
            if !viewModel.exercises.isEmpty {
                if let error = viewModel.errorMessage {
                    Text(error)
                        .font(RQTypography.footnote)
                        .foregroundColor(RQColors.error)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, RQSpacing.md)
                }

                let groupIndices = viewModel.currentGroupIndices
                if groupIndices.count > 1 {
                    supersetHeader(groupIndices: groupIndices)
                        .padding(.horizontal, RQSpacing.screenHorizontal)
                        .padding(.top, RQSpacing.sm)
                }

                SetLoggerView(
                    viewModel: viewModel,
                    exerciseIndex: viewModel.currentExerciseIndex
                )
                .id(viewModel.currentExerciseIndex)
            } else {
                Spacer()
            }
        }
    }

    // MARK: - Offline Start Banner

    private func offlineStartBanner(_ notice: String) -> some View {
        HStack(alignment: .top, spacing: RQSpacing.sm) {
            Image(systemName: "wifi.slash")
                .font(.system(size: 14))
                .foregroundColor(RQColors.warning)
            Text(notice)
                .font(RQTypography.caption)
                .foregroundColor(RQColors.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Button {
                withAnimation { viewModel.offlineStartNotice = nil }
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundColor(RQColors.textTertiary)
                    .frame(width: 24, height: 24)
            }
            .accessibilityLabel("Dismiss")
        }
        .padding(RQSpacing.md)
        .rqGlass(radius: 18)
        .padding(.horizontal, RQSpacing.screenHorizontal)
        .padding(.top, RQSpacing.sm)
        .transition(.move(edge: .top).combined(with: .opacity))
    }

    // MARK: - Deload Suggestion Banner

    private func deloadSuggestionBanner(_ suggestion: ProgressionService.DeloadSuggestion) -> some View {
        VStack(alignment: .leading, spacing: RQSpacing.sm) {
            HStack(spacing: RQSpacing.sm) {
                Image(systemName: "lightbulb.fill")
                    .font(.system(size: 16))
                    .foregroundColor(RQColors.accent)

                Text("Consider a Deload Week")
                    .font(RQTypography.headline)
                    .foregroundColor(RQColors.textPrimary)

                Spacer()

                Button {
                    withAnimation { viewModel.dismissDeloadSuggestion() }
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundColor(RQColors.textTertiary)
                        .frame(width: 24, height: 24)
                }
            }

            Text("You've completed \(suggestion.sessionCount) sessions in the last 5 weeks\(suggestion.weeksSinceLastDeload.map { " (\($0)+ weeks since last deload)" } ?? "") without a deload. A lighter week can help recovery and long-term strength gains.")
                .font(RQTypography.caption)
                .foregroundColor(RQColors.textSecondary)

            HStack(spacing: RQSpacing.md) {
                Button {
                    withAnimation { viewModel.dismissDeloadSuggestion() }
                } label: {
                    Text("Dismiss")
                        .font(RQTypography.caption)
                        .fontWeight(.semibold)
                        .foregroundColor(RQColors.textSecondary)
                        .padding(.horizontal, RQSpacing.lg)
                        .padding(.vertical, RQSpacing.sm)
                        .background(Capsule().fill(Color.white.opacity(0.06)))
                }

                Button {
                    withAnimation { viewModel.applyDeloadToAllExercises() }
                } label: {
                    Text("Apply deload")
                        .font(RQTypography.caption)
                        .fontWeight(.semibold)
                        .foregroundColor(RQColors.background)
                        .padding(.horizontal, RQSpacing.lg)
                        .padding(.vertical, RQSpacing.sm)
                        .background(Capsule().fill(LinearGradient(colors: [RQColors.accentDeep, RQColors.accentLight], startPoint: .leading, endPoint: .trailing)))
                }
            }
        }
        .padding(RQSpacing.md)
        .rqGlass(radius: 18)
        .padding(.horizontal, RQSpacing.screenHorizontal)
        .padding(.top, RQSpacing.sm)
        .transition(.move(edge: .top).combined(with: .opacity))
    }

    // MARK: - Performance Deload Banner

    private func performanceDeloadBanner(_ pending: ActiveWorkoutViewModel.PendingDeload) -> some View {
        let names = pending.exerciseNames
        let detail: String
        switch names.count {
        case 1:
            detail = "\(names[0]) has been declining, so a lighter recovery week is recommended. Take the deload, or keep progressing as you have been."
        case 2:
            detail = "\(names[0]) and \(names[1]) have been declining, so a lighter recovery week is recommended. Take the deload, or keep progressing as you have been."
        default:
            detail = "\(names.count) lifts have been declining, so a lighter recovery week is recommended. Take the deload, or keep progressing as you have been."
        }

        return VStack(alignment: .leading, spacing: RQSpacing.sm) {
            HStack(spacing: RQSpacing.sm) {
                Image(systemName: "arrow.down.heart.fill")
                    .font(.system(size: 16))
                    .foregroundColor(RQColors.warning)

                Text("Recovery recommended")
                    .font(RQTypography.headline)
                    .foregroundColor(RQColors.textPrimary)

                Spacer()
            }

            Text(detail)
                .font(RQTypography.caption)
                .foregroundColor(RQColors.textSecondary)

            HStack(spacing: RQSpacing.md) {
                Button {
                    withAnimation { viewModel.takeDeload() }
                } label: {
                    Text("Take deload")
                        .font(RQTypography.caption)
                        .fontWeight(.semibold)
                        .foregroundColor(RQColors.background)
                        .padding(.horizontal, RQSpacing.lg)
                        .padding(.vertical, RQSpacing.sm)
                        .background(RQColors.warning)
                        .cornerRadius(RQRadius.medium)
                }

                Button {
                    Task { await viewModel.keepProgressing() }
                } label: {
                    Text("Keep progressing")
                        .font(RQTypography.caption)
                        .fontWeight(.semibold)
                        .foregroundColor(RQColors.textPrimary)
                        .padding(.horizontal, RQSpacing.lg)
                        .padding(.vertical, RQSpacing.sm)
                        .background(Capsule().fill(Color.white.opacity(0.06)))
                }
            }
        }
        .padding(RQSpacing.md)
        .rqGlass(radius: 18)
        .padding(.horizontal, RQSpacing.screenHorizontal)
        .padding(.top, RQSpacing.sm)
        .transition(.move(edge: .top).combined(with: .opacity))
    }

    // MARK: - Returning After Time Off Banner

    private func returnBanner(_ pending: ActiveWorkoutViewModel.PendingReturn) -> some View {
        let weeks = pending.daysAway / 7
        let away = weeks >= 2 ? "\(weeks) weeks" : "\(pending.daysAway) days"
        let everywhere = pending.offersProgramRestart && restartProgram
        // Restarting the whole program is a deliberate reset, so the TM
        // choice is offered with it whatever the time away.
        let offersCut = pending.offersTrainingMaxCut || everywhere
        let cut = offersCut && cutTrainingMax
        var parts: [String] = []
        if everywhere {
            parts.append("every 5/3/1 lift in \(viewModel.templateName) starts the cycle over at the 5s week")
            if cut { parts.append("training maxes drop 10%") }
        } else if !pending.restartNames.isEmpty {
            parts.append("\(Self.listed(pending.restartNames)) restart\(pending.restartNames.count == 1 ? "s" : "") at the 5s week")
        }
        if everywhere {
            // Covered above.
        } else if cut {
            let names = pending.trainingMaxIndices.compactMap { viewModel.exercises[safe: $0]?.exerciseName }
            parts.append("\(Self.listed(names))'s training max drops 10%")
        } else if !pending.waveEaseNames.isEmpty {
            parts.append("\(Self.listed(pending.waveEaseNames)) run\(pending.waveEaseNames.count == 1 ? "s" : "") at 90% of the training max today")
        }
        if !pending.easeNames.isEmpty {
            let lifts = parts.isEmpty ? "your lifts" : "the rest"
            parts.append("\(lifts) start at 90% of the plan")
        }
        let plan = parts.isEmpty ? "" : " To ease back in, " + parts.joined(separator: " and ") + "."
        let detail = "It's been \(away) since your last \(viewModel.dayName) session.\(plan) Or continue where you left off."

        return VStack(alignment: .leading, spacing: RQSpacing.sm) {
            HStack(spacing: RQSpacing.sm) {
                RQIconBadge(systemName: "arrow.uturn.backward", size: 28)
                Text("Welcome back")
                    .font(RQTypography.headline)
                    .foregroundColor(RQColors.textPrimary)
                Spacer()
            }

            Text(detail)
                .font(RQTypography.caption)
                .foregroundColor(RQColors.textSecondary)
                .fixedSize(horizontal: false, vertical: true)

            if pending.offersProgramRestart {
                Toggle(isOn: $restartProgram) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Restart the cycle on every day")
                            .font(RQTypography.subheadline)
                            .foregroundColor(RQColors.textPrimary)
                        Text("Every 5/3/1 lift in the program goes back to the 5s week, not just today's.")
                            .font(RQTypography.caption)
                            .foregroundColor(RQColors.textTertiary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .tint(RQColors.accent)
                .padding(.vertical, RQSpacing.xs)
            }

            if offersCut {
                Toggle(isOn: $cutTrainingMax) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Lower training max 10%")
                            .font(RQTypography.subheadline)
                            .foregroundColor(RQColors.textPrimary)
                        Text(everywhere
                             ? "The program's reset. Every lift's next cycle runs lighter."
                             : "Recommended after a month off. The whole next cycle runs lighter.")
                            .font(RQTypography.caption)
                            .foregroundColor(RQColors.textTertiary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .tint(RQColors.accent)
                .padding(.vertical, RQSpacing.xs)
            }

            HStack(spacing: RQSpacing.sm) {
                Button(everywhere ? "Restart cycle" : "Ease back in") {
                    if everywhere {
                        Task {
                            await viewModel.restartCycleEverywhere(cutTrainingMax: cut)
                        }
                    } else {
                        withAnimation { viewModel.easeBackIn(cutTrainingMax: cutTrainingMax) }
                    }
                }
                .buttonStyle(.rqPrimaryCompact)

                Button("Continue as planned") {
                    withAnimation { viewModel.continueAsPlanned() }
                }
                .buttonStyle(.rqOutline)
            }

            if everywhere {
                Button {
                    showCycleRestart = true
                } label: {
                    Text("Choose which lifts to lower")
                        .font(RQTypography.footnote)
                        .foregroundColor(RQColors.accentInk)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(RQSpacing.md)
        .rqGlass(radius: 18, highlighted: true)
        .padding(.horizontal, RQSpacing.screenHorizontal)
        .padding(.top, RQSpacing.sm)
        .transition(.move(edge: .top).combined(with: .opacity))
    }

    /// "Bench", "Bench and Squat", "Bench, Squat and Press".
    private static func listed(_ names: [String]) -> String {
        switch names.count {
        case 0: return ""
        case 1: return names[0]
        default: return names.dropLast().joined(separator: ", ") + " and " + names.last!
        }
    }

    // MARK: - Training Max Review Banner

    private func trainingMaxReviewBanner(
        _ exercise: ExerciseLogEntry,
        context: WaveContext,
        review: PendingTrainingMaxReview
    ) -> some View {
        let tm = WaveProgression.format(context.trainingMax)
        let alternative = WaveProgression.format(review.bookAlternative)
        let headline: String
        let keepLabel: String
        switch review.source {
        case .hold:
            headline = "Held your \(exercise.exerciseName.lowercased()) training max at \(tm) instead of bumping to \(alternative)."
            keepLabel = "Keep \(tm)"
        default:
            headline = "Recalibrated your \(exercise.exerciseName.lowercased()) training max to \(tm) instead of the standard bump to \(alternative)."
            keepLabel = "Keep \(tm)"
        }

        return VStack(alignment: .leading, spacing: RQSpacing.sm) {
            HStack(spacing: RQSpacing.sm) {
                Image(systemName: "flag.fill")
                    .font(.system(size: 13))
                    .foregroundColor(RQColors.stateHolding)
                Text("Training max review")
                    .rqLabel()
                    .foregroundColor(RQColors.stateHolding)
                Spacer()
                Text("cycle done")
                    .font(RQFont.outfit(10, .regular)).monospacedDigit()
                    .foregroundColor(RQColors.textTertiary)
            }

            Text(headline)
                .font(RQTypography.subheadline)
                .fontWeight(.semibold)
                .foregroundColor(RQColors.textPrimary)
                .fixedSize(horizontal: false, vertical: true)

            Text(review.reasoning)
                .font(RQTypography.caption)
                .foregroundColor(RQColors.textSecondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: RQSpacing.md) {
                Button {
                    Task { await viewModel.resolveTrainingMaxReview(exerciseIndex: viewModel.currentExerciseIndex, useBookAlternative: false) }
                } label: {
                    Text(keepLabel)
                        .font(RQFont.outfit(13, .semibold)).monospacedDigit()
                        .foregroundColor(RQColors.background)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, RQSpacing.md)
                        .background(RQColors.stateHolding)
                        .clipShape(Capsule())
                }

                Button {
                    Task { await viewModel.resolveTrainingMaxReview(exerciseIndex: viewModel.currentExerciseIndex, useBookAlternative: true) }
                } label: {
                    Text("Bump to \(alternative) anyway")
                        .font(RQFont.outfit(13, .semibold)).monospacedDigit()
                        .foregroundColor(RQColors.textPrimary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, RQSpacing.md)
                        .overlay(Capsule().stroke(RQColors.textSecondary, lineWidth: 1))
                }
            }
        }
        .padding(RQSpacing.md)
        .background(RQColors.surfacePrimary)
        .overlay(
            RoundedRectangle(cornerRadius: RQRadius.large, style: .continuous)
                .stroke(RQColors.stateHolding.opacity(0.4), lineWidth: 0.5)
        )
        .cornerRadius(RQRadius.large)
        .padding(.horizontal, RQSpacing.screenHorizontal)
        .padding(.top, RQSpacing.sm)
        .transition(.move(edge: .top).combined(with: .opacity))
    }

    // MARK: - Exercise Selector with Navigation

    private var exerciseSelector: some View {
        VStack(spacing: 0) {
            HStack(spacing: RQSpacing.sm) {
                // Previous button
                Button {
                    withAnimation(.easeInOut(duration: 0.15)) {
                        viewModel.goToPreviousExercise()
                    }
                } label: {
                    RQCircleIcon(systemName: "chevron.left", size: 32)
                        .opacity(viewModel.canGoToPrevious ? 1 : 0.3)
                }
                .disabled(!viewModel.canGoToPrevious)

                // Exercise dropdown
                Menu {
                    ForEach(viewModel.exercises.indices, id: \.self) { index in
                        let exercise = viewModel.exercises[index]
                        Button {
                            viewModel.goToExercise(at: index)
                        } label: {
                            HStack {
                                if exercise.supersetGroup != nil {
                                    Image(systemName: "link")
                                }
                                Text(exercise.exerciseName)
                                if exercise.isSubstituted {
                                    Image(systemName: "arrow.triangle.swap")
                                }
                                if exercise.isAllSetsCompleted {
                                    Image(systemName: "checkmark.circle.fill")
                                }
                            }
                        }
                    }
                } label: {
                    HStack(spacing: RQSpacing.sm) {
                        if let exercise = viewModel.currentExercise {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(exercise.exerciseName)
                                    .font(RQTypography.title3)
                                    .foregroundColor(RQColors.textPrimary)
                                    .lineLimit(1)
                                Text("Exercise \(viewModel.currentGroupPosition + 1) of \(viewModel.allGroups.count)")
                                    .font(RQTypography.caption)
                                    .foregroundColor(RQColors.textSecondary)
                            }

                            Image(systemName: "chevron.up.chevron.down")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundColor(RQColors.textTertiary)
                        }

                        Spacer()
                    }
                }

                // Next button
                Button {
                    withAnimation(.easeInOut(duration: 0.15)) {
                        viewModel.goToNextExercise()
                    }
                } label: {
                    RQCircleIcon(systemName: "chevron.right", size: 32)
                        .opacity(viewModel.canGoToNext ? 1 : 0.3)
                }
                .disabled(!viewModel.canGoToNext)
            }
            .padding(.horizontal, RQSpacing.screenHorizontal)
            .padding(.vertical, RQSpacing.sm)
        }
    }

    // MARK: - Superset Components

    private func supersetHeader(groupIndices: [Int]) -> some View {
        let groupLabel = supersetGroupLabel(for: groupIndices)
        let currentRound = viewModel.supersetCurrentRound(for: groupIndices)
        let totalRounds = viewModel.supersetTotalRounds(for: groupIndices)

        return HStack {
            Image(systemName: "link")
                .font(.system(size: 12, weight: .bold))
                .foregroundColor(RQColors.supersetGold)

            Text("Superset \(groupLabel)")
                .font(RQTypography.label)
                .foregroundColor(RQColors.supersetGold)

            Spacer()

            Text("Round \(currentRound) of \(totalRounds)")
                .font(RQFont.outfit(11, .semibold))
                .foregroundColor(RQColors.supersetGold)
        }
        .padding(.horizontal, RQSpacing.md)
        .padding(.vertical, RQSpacing.sm)
        .background(RQColors.supersetGold.opacity(0.1))
        .cornerRadius(RQRadius.small)
    }

    private func supersetGroupLabel(for groupIndices: [Int]) -> String {
        guard let firstIdx = groupIndices.first,
              let group = viewModel.exercises[safe: firstIdx]?.supersetGroup else { return "" }
        let labels = ["A", "B", "C", "D", "E"]
        return labels[safe: group] ?? "\(group + 1)"
    }

    // MARK: - Workout Progress Bar

    private var workoutProgressBar: some View {
        let totalExercises = viewModel.exercises.count
        let completedExercises = viewModel.exercises.filter(\.isAllSetsCompleted).count
        let progress = totalExercises > 0 ? Double(completedExercises) / Double(totalExercises) : 0

        return GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(RQColors.track)

                Capsule()
                    .fill(LinearGradient(colors: [RQColors.accentDeep, RQColors.accentLight], startPoint: .leading, endPoint: .trailing))
                    .frame(width: geo.size.width * progress)
                    .rqGlow(radius: 4, opacity: 0.6)
                    .animation(.easeInOut(duration: 0.3), value: progress)
            }
        }
        .frame(height: 3)
        .padding(.horizontal, RQSpacing.screenHorizontal)
    }

    // MARK: - Helpers

    /// The current exercise's rest — what the timer runs and the Rest
    /// figure on the set screen shows.
    private var formattedRestDuration: String {
        let rest = viewModel.currentExercise?.restSeconds ?? viewModel.restTimerDuration
        let minutes = rest / 60
        let seconds = rest % 60
        if minutes > 0 && seconds == 0 {
            return "\(minutes)m"
        } else if minutes > 0 {
            return String(format: "%d:%02d", minutes, seconds)
        }
        return "\(seconds)s"
    }

    private var formattedVolume: String {
        let volume = viewModel.totalVolume
        if volume >= 1000 {
            return String(format: "%.0fk %@", volume / 1000, WeightUnit.current.displayName)
        }
        return String(format: "%.0f %@", volume, WeightUnit.current.displayName)
    }

    private var summaryBinding: Binding<WorkoutSummaryData?> {
        Binding(
            get: { viewModel.workoutSummary },
            set: { viewModel.workoutSummary = $0 }
        )
    }

    // MARK: - Workout Complete Overlay

    private var workoutCompleteOverlay: some View {
        ZStack {
            RQScreenBackground()

            VStack(spacing: RQSpacing.xl) {
                Spacer()

                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 72))
                    .foregroundColor(RQColors.success)
                    .symbolEffect(.bounce, value: viewModel.isCompleting)

                Text("Workout complete!")
                    .font(RQTypography.title1)
                    .foregroundColor(RQColors.textPrimary)

                // Frozen stats
                HStack(spacing: RQSpacing.xxxl) {
                    VStack(spacing: RQSpacing.xxs) {
                        Text(formatDuration(viewModel.completionDuration))
                            .font(RQFont.outfit(20, .semibold)).monospacedDigit()
                            .foregroundColor(RQColors.textPrimary)
                        Text("Duration")
                            .font(RQTypography.caption)
                            .foregroundColor(RQColors.textTertiary)
                    }

                    VStack(spacing: RQSpacing.xxs) {
                        Text("\(viewModel.completionSets)")
                            .font(RQFont.outfit(20, .semibold)).monospacedDigit()
                            .foregroundColor(RQColors.textPrimary)
                        Text("Sets")
                            .font(RQTypography.caption)
                            .foregroundColor(RQColors.textTertiary)
                    }
                }
                .padding(.top, RQSpacing.sm)

                Spacer()

                // Loading indicator
                VStack(spacing: RQSpacing.sm) {
                    ProgressView()
                        .progressViewStyle(CircularProgressViewStyle(tint: RQColors.accent))
                    Text("Preparing your summary...")
                        .font(RQTypography.caption)
                        .foregroundColor(RQColors.textTertiary)
                }
                .padding(.bottom, RQSpacing.xxxl)
            }
        }
    }

    private func formatDuration(_ seconds: Int) -> String {
        let h = seconds / 3600
        let m = (seconds % 3600) / 60
        let s = seconds % 60
        if h > 0 {
            return String(format: "%d:%02d:%02d", h, m, s)
        }
        return String(format: "%d:%02d", m, s)
    }
}

