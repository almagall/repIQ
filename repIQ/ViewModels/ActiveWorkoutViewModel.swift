import Foundation
import Supabase
import UIKit

@Observable
final class ActiveWorkoutViewModel {
    // MARK: - Workout State
    // Edits made on the phone (steppers, number pad, starting-weight chips)
    // change these without going through `pushActivityUpdate`; the Watch
    // must still see them, or its Log button would show one value while the
    // phone logs another.
    var exercises: [ExerciseLogEntry] = [] { didSet { scheduleWatchSync() } }
    var currentExerciseIndex: Int = 0 { didSet { scheduleWatchSync() } }
    var sessionId: UUID?
    /// The workout day ID for the in-progress session, used to scope previous-data
    /// and progression-target queries by (exercise, day) instead of just exercise.
    var currentWorkoutDayId: UUID?
    var startTime: Date = Date()
    /// The day this workout is logged for — `date` from `startWorkout`. Kept
    /// apart from `startTime`, which restarts at the first set for the
    /// elapsed timer: reusing it lost the date of a backdated workout, which
    /// was then completed (and sorted in history) as if done today.
    private var workoutDate: Date = Date()
    var elapsedSeconds: Int = 0
    var isLoading = false
    var errorMessage: String?

    // MARK: - Completion State
    var showFinishConfirmation = false
    var showAbandonConfirmation = false
    var isCompleting = false
    var completionSets = 0
    var completionDuration = 0
    var workoutSummary: WorkoutSummaryData?
    var setFeedback: [UUID: SetFeedback] = [:]

    // MARK: - Exercise Substitution
    var showExerciseSubstitution = false

    // MARK: - Incomplete Sets Navigation
    /// When the user tries to navigate away from an exercise with incomplete
    /// working sets, store the pending action so they can confirm or cancel.
    var showIncompleteWorkingSetsAlert = false
    var pendingNavigationAction: (() -> Void)?

    // MARK: - Warmup Suggestion Dismissals
    var dismissedWarmupSuggestions: Set<Int> = [] // exercise indices where user dismissed suggestion

    // MARK: - PR Celebration
    var prCelebration: PRCelebration? { didSet { scheduleWatchSync() } }

    // MARK: - Deload Suggestion
    var deloadSuggestion: ProgressionService.DeloadSuggestion?

    // MARK: - Performance Deload Prompt
    /// Set when one or more of this day's exercises loaded with a performance-based
    /// deload target. The user is prompted to take the deload or keep progressing
    /// instead of having the lighter weights applied silently.
    struct PendingDeload {
        let exerciseIndices: [Int]
        let exerciseNames: [String]
    }
    var pendingDeload: PendingDeload? { didSet { scheduleWatchSync() } }

    // MARK: - Returning After Time Off
    /// Set when this day hasn't been trained for a missed week beyond the
    /// lifter's usual rhythm (`TimeAway`). Offers to ease back in — 5/3/1
    /// lifts mid-cycle restart at the 5s week, other lifts start at 90% of
    /// the plan — or to continue as planned. Like the deload prompt it is
    /// stateless: worked out from session dates at every start.
    struct PendingReturn {
        let daysAway: Int
        /// 5/3/1 lifts in their 3s or 5/3/1 week. The 5s week needs no
        /// restart and the deload week is already light.
        let restartIndices: [Int]
        /// 5/3/1 lifts already in their 5s week: eased to 90% of the TM for
        /// this session instead (a restart would change nothing).
        let waveEaseIndices: [Int]
        /// Engine lifts with a weighted prescription from last time.
        let easeIndices: [Int]
        /// Every 5/3/1 lift with a TM, for the long-layoff TM cut.
        let trainingMaxIndices: [Int]
        /// Other days of the program run 5/3/1 lifts too, so the cycle can be
        /// restarted on every day at once (`restartCycleEverywhere`).
        var offersProgramRestart = false

        /// After about a month away the book resets the TM 10%; the prompt
        /// offers it (on by default) alongside easing back in.
        var offersTrainingMaxCut: Bool { daysAway >= ActiveWorkoutViewModel.trainingMaxCutDays && !trainingMaxIndices.isEmpty }

        var restartNames: [String] = []
        var waveEaseNames: [String] = []
        var easeNames: [String] = []
    }
    var pendingReturn: PendingReturn? { didSet { scheduleWatchSync() } }
    /// What "ease back in" takes off a regular lift's planned weight, and
    /// off a 5s-week 5/3/1 lift's TM for the session.
    static let returnLoadFactor = 0.9
    /// Days away after which the prompt also offers cutting 5/3/1 TMs 10%.
    static let trainingMaxCutDays = 28

    // MARK: - Rest Timer
    var restTimerRemaining: Int = 0
    var restTimerTarget: Int = 0
    var restTimerActive = false
    /// On unless the lifter turned it off (workout menu); the choice carries
    /// over to the next workout. It used to start off every session, with
    /// only a small clock pill to turn it on.
    var restTimerEnabled: Bool = UserDefaults.standard.object(forKey: "restTimerEnabled") as? Bool ?? true {
        didSet { UserDefaults.standard.set(restTimerEnabled, forKey: "restTimerEnabled") }
    }
    var restTimerDuration: Int = AppConstants.Defaults.restTimerSeconds

    /// Preset durations available for quick selection (in seconds).
    static let timerPresets: [Int] = [30, 60, 90, 120, 150, 180, 240, 300]

    // MARK: - Context
    private(set) var templateName: String = ""
    /// The program this workout belongs to, for a program-wide cycle restart.
    /// Nil after crash recovery, where the restart isn't offered.
    private var template: Template?
    private(set) var dayName: String = ""
    private(set) var timerStarted = false

    // MARK: - Offline Support
    var isOffline: Bool { !NetworkMonitor.shared.isConnected }
    /// Every set passes through the outbox for a moment, so the badge only
    /// shows when uploads are actually stuck — offline, or the server failing.
    var hasPendingSets: Bool {
        SyncOutbox.shared.pendingSetCount > 0 && (isOffline || SyncOutbox.shared.lastSyncError != nil)
    }
    var pendingSetCount: Int { SyncOutbox.shared.pendingSetCount }
    /// Set when the day's history couldn't be fetched, so the session was
    /// prescribed from the last copy saved on this phone — or not at all.
    var offlineStartNotice: String?

    /// The signed-in user from the stored session. `auth.session` would try
    /// to refresh an expired token over the network and throw offline, which
    /// used to block starting — and finishing — a workout without signal.
    private var currentUserId: UUID? { supabase.auth.currentUser?.id }

    // MARK: - PR Tracking (for inline celebration)
    /// Per-exercise PR baseline fetched at workout start and advanced in place as
    /// sets complete, so later sets in the same session compare against earlier ones.
    private var prBaselines: [UUID: PRBaseline] = [:]

    // MARK: - Private
    private let workoutService = WorkoutService()
    private let progressionService = ProgressionService()
    private let exerciseLibraryService = ExerciseLibraryService()
    private let goalService = GoalService()
    private let trainingMaxService = TrainingMaxService()

    // MARK: - Training Max (5/3/1 lifts)
    /// Best e1RM on record for wave lifts that have no TM yet, so the TM card
    /// opens prefilled. Keyed by exercise id.
    var trainingMaxEstimates: [UUID: TrainingMaxService.OneRepMaxEstimate] = [:]
    private var timerTask: Task<Void, Never>?
    private var restTimerTask: Task<Void, Never>?
    private var autoSaveTask: Task<Void, Never>?

    deinit {
        timerTask?.cancel()
        restTimerTask?.cancel()
        autoSaveTask?.cancel()
        UIApplication.shared.isIdleTimerDisabled = false
        // Don't clear WorkoutIntentBridge handlers here — they're re-registered
        // by startLiveActivity, and clearing from a non-MainActor deinit would
        // require a hop. completeWorkout / abandonWorkout already clear them.
    }

    // MARK: - Computed

    var elapsedDisplay: String {
        if !timerStarted { return "0:00" }
        let hours = elapsedSeconds / 3600
        let minutes = (elapsedSeconds % 3600) / 60
        let seconds = elapsedSeconds % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, seconds)
        }
        return String(format: "%d:%02d", minutes, seconds)
    }

    var totalCompletedSets: Int {
        exercises.reduce(0) { $0 + $1.completedSetCount }
    }

    var totalVolume: Double {
        exercises.reduce(0) { $0 + $1.totalVolume }
    }

    var hasCompletedSets: Bool {
        totalCompletedSets > 0
    }

    var isWorkoutComplete: Bool {
        !exercises.isEmpty && exercises.allSatisfy(\.isAllSetsCompleted)
    }

    var restTimerDisplay: String {
        let minutes = restTimerRemaining / 60
        let seconds = restTimerRemaining % 60
        return String(format: "%d:%02d", minutes, seconds)
    }

    var restTimerProgress: Double {
        guard restTimerTarget > 0 else { return 0 }
        return Double(restTimerTarget - restTimerRemaining) / Double(restTimerTarget)
    }

    var currentExercise: ExerciseLogEntry? {
        exercises[safe: currentExerciseIndex]
    }

    var canGoToPrevious: Bool {
        currentGroupPosition > 0
    }

    var canGoToNext: Bool {
        currentGroupPosition < allGroups.count - 1
    }

    /// Triggers ScrollViewReader to scroll to a specific exercise within the stacked superset view.
    var scrollToExerciseIndex: Int?

    // MARK: - Group Navigation

    /// All exercise indices in the current superset group (or just the current index for solo exercises).
    var currentGroupIndices: [Int] {
        guard let group = exercises[safe: currentExerciseIndex]?.supersetGroup else {
            return [currentExerciseIndex]
        }
        return exercises.enumerated()
            .filter { $0.element.supersetGroup == group }
            .map(\.offset)
    }

    /// Clusters exercises into groups: superset members are grouped together, solo exercises are their own group.
    var allGroups: [[Int]] {
        var groups: [[Int]] = []
        var seen = Set<Int>()
        for (i, exercise) in exercises.enumerated() {
            guard !seen.contains(i) else { continue }
            if let group = exercise.supersetGroup {
                let members = exercises.enumerated()
                    .filter { $0.element.supersetGroup == group }
                    .map(\.offset)
                groups.append(members)
                seen.formUnion(members)
            } else {
                groups.append([i])
                seen.insert(i)
            }
        }
        return groups
    }

    /// The position of the current group in allGroups (for the counter badge).
    var currentGroupPosition: Int {
        allGroups.firstIndex(where: { $0.contains(currentExerciseIndex) }) ?? 0
    }

    /// Current round number for a superset group (1-based).
    func supersetCurrentRound(for groupIndices: [Int]) -> Int {
        let completedCounts = groupIndices.map { idx in
            exercises[safe: idx]?.sets.filter { $0.setType == .working && $0.isCompleted }.count ?? 0
        }
        return min(completedCounts.min() ?? 0, supersetTotalRounds(for: groupIndices) - 1) + 1
    }

    /// Total rounds for a superset group.
    func supersetTotalRounds(for groupIndices: [Int]) -> Int {
        guard let first = groupIndices.first else { return 1 }
        return exercises[safe: first]?.targetSets ?? 3
    }

    // MARK: - Per-Set Target Computation

    /// Computes a mode-aware per-set target by applying the progression decision
    /// to a specific previous set's data.
    ///
    /// Anchors to each set's individual previous weight/reps — this automatically
    /// preserves the user's training style (straight sets, ramping, etc.).
    ///
    /// RPE model differs by training mode:
    /// - **Hypertrophy**: gently ascending RPE across sets (+0.25 per set, capped at 9.0).
    ///   Acknowledges natural fatigue drift without over-prescribing near-failure effort.
    ///   Keeps all sets within the evidence-based RPE 7–9 range (Robinson 2024, Refalo 2023).
    /// - **Strength**: flat RPE across all sets (targetRPE 8.0 / 2 RIR).
    ///   Submaximal effort preserves technique and reduces fatigue (Nuckols, Robinson 2024).
    ///
    /// - Parameters:
    ///   - target: The exercise-level progression target (decision + rep ranges).
    ///   - prev: The previous session's set data for this specific set position.
    ///   - trainingMode: Hypertrophy or strength — drives RPE model.
    ///   - setPosition: 0-indexed position within working sets.
    ///   - equipment: Equipment type for weight increment calculation.
    /// - Returns: A named tuple of (weight, reps, rpe) for this set position.
    /// Re-clamps a loaded progression target's rep range against the current rep cap.
    /// Saved targets may have been computed when the cap was unset or different, so
    /// we never trust the stored bounds without re-applying the active cap.
    static func clampedTarget(
        _ target: ProgressionTarget?,
        trainingMode: TrainingMode,
        repCap: Int?
    ) -> ProgressionTarget? {
        guard let target else { return nil }
        let modeUpper = trainingMode.repRange.upperBound
        let effectiveUpper = min(repCap ?? modeUpper, modeUpper)

        var clampedLow = min(target.targetRepsLow, effectiveUpper)
        var clampedHigh = min(target.targetRepsHigh, effectiveUpper)
        // Guard against inverted rows written by the old rep-cap clamping bug.
        if clampedLow > clampedHigh {
            clampedLow = clampedHigh
        }

        // The engine prescribes a single rep goal, so a stored row that still
        // carries a spread predates the mode-split rewrite. Collapse it to the
        // bottom of the range — where the current engine resets to after a
        // weight increase — and drop the stored reasoning, which was written by
        // the e1RM-trend model the rewrite removed and would otherwise be
        // attributed to the live engine. Self-heals: completing the exercise
        // once writes a fresh row.
        let carriesLegacySpread = clampedLow != clampedHigh
        if carriesLegacySpread { clampedHigh = clampedLow }

        guard carriesLegacySpread
            || clampedLow != target.targetRepsLow
            || clampedHigh != target.targetRepsHigh
        else { return target }
        return ProgressionTarget(
            exerciseId: target.exerciseId,
            trainingMode: target.trainingMode,
            targetWeight: target.targetWeight,
            targetRepsLow: clampedLow,
            targetRepsHigh: clampedHigh,
            targetRPE: target.targetRPE,
            decision: target.decision,
            reasoning: carriesLegacySpread ? "" : target.reasoning,
            previousWeight: target.previousWeight,
            previousReps: target.previousReps,
            previousRPE: target.previousRPE,
            estimatedOneRM: target.estimatedOneRM,
            mesocycleRPEOffset: target.mesocycleRPEOffset,
            rpeFatigueDetected: target.rpeFatigueDetected,
            e1rmConfidence: target.e1rmConfidence,
            programWeek: target.programWeek
        )
    }

    static func perSetTarget(
        decision target: ProgressionTarget?,
        previousSet prev: WorkoutSet?,
        trainingMode: TrainingMode,
        setScheme: SetScheme = .ramped,
        setPosition: Int,
        totalSets: Int = 4,
        equipment: String = ""
    ) -> (weight: Double, reps: Int, rpe: Double) {
        // No progression target: use previous data or zeros
        guard let loadedTarget = target else {
            let rpe = expectedRPE(
                baseRPE: trainingMode.targetRPE,
                trainingMode: trainingMode,
                setPosition: setPosition,
                totalSets: totalSets
            )
            return (prev?.weight ?? 0, prev?.reps ?? 0, rpe)
        }

        // Snap to a weight the gym can load. Engine targets usually already
        // are, but not one converted by a unit switch (155 lb -> 70.31 kg) or
        // written before the user changed their plates or bar.
        let target = loadedTarget.onLoadGrid(WeightUnit.current.loadGrid(for: equipment))

        // Apply mesocycle RPE offset
        let mesocycleOffset = target.mesocycleRPEOffset

        switch trainingMode {
        case .hypertrophy:
            // Straight sets: same weight × the single session rep goal on every set.
            // RPE naturally drifts up with fatigue + mesocycle progression.
            let baseRPE = target.targetRPE + mesocycleOffset
            let rpe = expectedRPE(
                baseRPE: baseRPE,
                trainingMode: trainingMode,
                setPosition: setPosition,
                totalSets: totalSets
            )
            return (target.targetWeight, target.targetRepsLow, rpe)

        case .strength where setScheme == .straight:
            // One weight across every set; effort climbs with fatigue like hypertrophy.
            let rpe = min(target.targetRPE + mesocycleOffset + Double(setPosition) * 0.5, 9.0)
            return (target.targetWeight, target.targetRepsLow, rpe)

        case .strength:
            // Ascending weight model with autoregulation (Gap 4):
            // Weight ramps to a top set. The top set is RPE-guided — weight is a target
            // but users should adjust based on how the ramp feels.
            // RPE on the top set includes mesocycle progression.
            let topWeight = target.targetWeight
            let topReps = target.targetRepsLow
            let lastIndex = max(totalSets - 1, 0)

            if totalSets <= 1 {
                let topRPE = min(target.targetRPE + mesocycleOffset, 9.5)
                return (topWeight, topReps, (topRPE * 2).rounded() / 2)
            }

            let startPct: Double
            switch totalSets {
            case 2: startPct = 0.87
            case 3: startPct = 0.82
            case 4: startPct = 0.80
            case 5: startPct = 0.78
            default: startPct = 0.77
            }

            let progress = Double(setPosition) / Double(lastIndex)
            let weightPct = startPct + progress * (1.0 - startPct)
            let setWeight = WeightUnit.current.loadGrid(for: equipment).down(topWeight * weightPct)

            // RPE ramps from 6 to (target RPE + mesocycle offset), snapped to 0.5
            let topRPE = min(target.targetRPE + mesocycleOffset, 9.5)
            let rawRPE = 6.0 + progress * (topRPE - 6.0)
            let rpe = (rawRPE * 2).rounded() / 2

            return (setWeight, topReps, rpe)
        }
    }

    /// Computes the expected RPE for a given set position based on training mode.
    /// - Hypertrophy: ascending RPE in 0.5 increments per set, capped at 9.0
    /// - Strength: handled inline in perSetTarget for ramping pattern
    private static func expectedRPE(
        baseRPE: Double,
        trainingMode: TrainingMode,
        setPosition: Int,
        totalSets: Int = 4
    ) -> Double {
        switch trainingMode {
        case .hypertrophy:
            return min(baseRPE + Double(setPosition) * 0.5, 9.0)
        case .strength:
            return baseRPE
        }
    }



    // MARK: - Exercise Navigation

    /// Whether the current exercise group has incomplete working sets.
    private var currentGroupHasIncompleteWorkingSets: Bool {
        let indices = currentGroupIndices
        return indices.contains { i in
            guard let exercise = exercises[safe: i] else { return false }
            return !exercise.isAllWorkingSetsCompleted
        }
    }

    /// Attempts navigation; if the current exercise has incomplete working
    /// sets, shows a confirmation alert and defers the action.
    /// Skipping ahead is normal (busy equipment, a different order), so it
    /// isn't questioned here; unfinished sets are listed when finishing.
    private func navigateWithCheck(_ action: @escaping () -> Void) {
        action()
    }

    /// Called when the user confirms they want to leave despite incomplete sets.
    func confirmPendingNavigation() {
        pendingNavigationAction?()
        pendingNavigationAction = nil
    }

    func goToPreviousExercise() {
        guard canGoToPrevious else { return }
        navigateWithCheck {
            let prevGroup = self.allGroups[self.currentGroupPosition - 1]
            self.currentExerciseIndex = prevGroup.first ?? self.currentExerciseIndex
            self.pushActivityUpdate()
        }
    }

    func goToNextExercise() {
        guard canGoToNext else { return }
        navigateWithCheck {
            let nextGroup = self.allGroups[self.currentGroupPosition + 1]
            self.currentExerciseIndex = nextGroup.first ?? self.currentExerciseIndex
            self.pushActivityUpdate()
        }
    }

    func goToExercise(at index: Int) {
        guard exercises.indices.contains(index) else { return }
        // If already on this exercise/group, no need to check
        if currentGroupIndices.contains(index) { return }
        navigateWithCheck {
            if let group = self.exercises[index].supersetGroup {
                let groupStart = self.exercises.enumerated()
                    .filter { $0.element.supersetGroup == group }
                    .map(\.offset)
                    .first ?? index
                self.currentExerciseIndex = groupStart
                self.scrollToExerciseIndex = index
            } else {
                self.currentExerciseIndex = index
            }
            self.pushActivityUpdate()
        }
    }

    // MARK: - Live Activity

    /// Builds a fresh ContentState from current view-model state and pushes
    /// it to the running Live Activity. Cheap to call — Apple rate-limits.
    /// Per-second tick updates (rest countdown, elapsed timer) are handled
    /// by `Text(timerInterval:)` in the activity layout, so we only need to
    /// push on meaningful events: set logged, exercise changed, rest started/ended.
    func pushActivityUpdate() {
        guard currentExercise != nil, !hasEnded else { return }
        let state = buildContentState()
        LiveActivityService.shared.update(state)
        WatchSyncService.shared.send(watchState(from: state))
    }

    /// Set once the workout is finished or abandoned. Nothing reaches the
    /// Watch or the Lock Screen after that: cancelling the rest timer while
    /// finishing used to push one more "still going" state, which restarted
    /// the Watch's recording after it had been told the workout ended.
    private var hasEnded = false
    /// Set once the workout is running (`startLiveActivity`). Until then
    /// nothing goes to the Watch — a recovered workout the lifter then
    /// discards must not start a recording there.
    private var watchLinked = false
    private var watchSyncTask: Task<Void, Never>?

    /// Sends the Watch the current state shortly after any change — coalesced,
    /// so a burst of edits is one message. The Live Activity isn't touched
    /// here: its update budget is limited, and it already updates on events.
    private func scheduleWatchSync() {
        guard watchLinked, !hasEnded else { return }
        watchSyncTask?.cancel()
        watchSyncTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(250))
            guard let self, !Task.isCancelled, !self.hasEnded,
                  let exercise = self.currentExercise, self.sessionId != nil else { return }
            WatchSyncService.shared.send(self.watchState(from: self.buildContentState()))
            // A lift with no prescription offers its last working weight as a
            // starting point; the phone's logger loads it when shown, the
            // Watch can't wait for that.
            if !exercise.hasPrescription, self.lastUsedWeights[exercise.exerciseId] == nil {
                await self.loadLastUsedWeight(exerciseId: exercise.exerciseId)
            }
        }
    }

    /// Whether the upcoming set is a 5/3/1 "+" set.
    private func upcomingIsAMRAP(setIndex: Int) -> Bool {
        guard let exercise = currentExercise, let context = exercise.waveContext,
              let set = exercise.sets[safe: setIndex], set.setType == .working else { return false }
        let position = exercise.sets.filter { $0.setType == .working }.firstIndex { $0.id == set.id } ?? 0
        return WaveProgression.prescribe(
            trainingMax: context.prescribingMax, waveIndex: context.waveIndex, equipment: exercise.equipment
        )[safe: position]?.isAMRAP == true
    }

    /// The Watch shows the same upcoming set as the Lock Screen.
    private func watchState(from state: WorkoutActivityAttributes.ContentState) -> WatchWorkoutState {
        let nextGroup = allGroups[safe: currentGroupPosition + 1]
        let exercise = currentExercise
        let pr = prCelebration.map {
            WatchWorkoutState.WatchPR(
                id: $0.id, title: $0.prType == .weight ? "Weight PR" : "Rep PR",
                value: $0.newValue, delta: $0.delta
            )
        }
        let notice: String? = pendingReturn != nil ? "Welcome back: choose how to start on your iPhone."
            : pendingDeload != nil ? "Recovery suggested: choose on your iPhone." : nil
        // The phone's live set, as its logger shows it (warm-ups first).
        let liveIndex = watchLiveSetIndex
        let live = liveIndex.flatMap { exercise?.sets[safe: $0] }
        let kind: WatchWorkoutState.SetKind = switch live?.setType {
        case .working: .working
        case .warmup: .warmup
        case .drop: .drop
        case .failure: .failure
        case .cooldown: .cooldown
        case nil: .other
        }
        // "Last" is the working set at this position last time; the Lock
        // Screen's state already matched it by set number.
        let isLockScreenSet = live != nil && liveIndex == state.currentSetIndex && kind == .working
        let suggestion = liveIndex.flatMap { watchSuggestion(setIndex: $0) }
        let isBodyweight = exercise?.isBodyweightOnly == true
        let showsLast = isLockScreenSet && exercise?.waveContext == nil
        let progress: String = liveIndex.map { watchSetLabel(setIndex: $0) }
            ?? state.setProgress.replacingOccurrences(of: "/", with: " of ")
        let weight: Double? = isBodyweight ? nil : (live?.weight ?? 0)
        let goalWeight: Double? = kind == .working && !isBodyweight ? live?.targetWeight : nil
        let goalReps: Int = kind == .working ? (live?.targetReps ?? 0) : 0
        let isAMRAP: Bool = kind == .working && liveIndex.map(upcomingIsAMRAP(setIndex:)) == true
        let nextName: String? = nextGroup?.first.flatMap { exercises[safe: $0]?.exerciseName }
        let lastUsed: Double? = exercise.flatMap { $0.hasPrescription ? nil : lastUsedWeights[$0.exerciseId] }
        let setsLogged: Int = exercises.reduce(0) { $0 + $1.completedWorkingSetCount }
        let canUndo: Bool = watchUndoRef.flatMap { index(of: $0) } != nil
        return WatchWorkoutState(
            isActive: true,
            workoutName: dayName.isEmpty ? templateName : dayName,
            exerciseName: state.currentExerciseName,
            setProgress: progress,
            setKind: kind,
            weight: weight,
            reps: live?.reps ?? 0,
            goalWeight: goalWeight,
            goalReps: goalReps,
            // Last session was a different 5/3/1 week; its numbers mislead
            // (the phone's logger hides them for wave lifts too).
            lastWeight: showsLast ? state.previousSet?.weight : nil,
            lastReps: showsLast ? state.previousSet?.reps : nil,
            weightUnit: state.weightUnit,
            weightStep: state.weightStep,
            restEndDate: state.restEndDate,
            nextExerciseName: nextName,
            sessionId: sessionId,
            recordsHealth: recordsOnWatch,
            isAMRAP: isAMRAP,
            canGoNext: canGoToNext,
            awaitingRating: pendingRating != nil,
            pr: pr,
            lastUsedWeight: lastUsed,
            notice: notice,
            setsLogged: setsLogged,
            suggestedWeight: suggestion?.weight,
            suggestedReps: suggestion?.reps,
            needsTrainingMax: exercise?.needsTrainingMax == true,
            canUndo: canUndo,
            lastResult: watchLastResult
        )
    }

    /// The set the phone's logger shows as live: the first not yet logged on
    /// the current exercise. Warm-ups sort first, so they come up first.
    private var watchLiveSetIndex: Int? {
        currentExercise?.sets.firstIndex { !$0.isCompleted }
    }

    /// "Set 2 of 4", "Warm-up 1", "Drop set", "Cool-down" — as on the phone.
    private func watchSetLabel(setIndex: Int) -> String {
        guard let exercise = currentExercise, let set = exercise.sets[safe: setIndex] else { return "" }
        func position(_ type: SetType) -> Int {
            (exercise.sets.filter { $0.setType == type }.firstIndex { $0.id == set.id } ?? 0) + 1
        }
        switch set.setType {
        case .working:
            let total = max(exercise.targetSets, exercise.sets.filter { $0.setType == .working }.count)
            return "Set \(position(.working)) of \(total)"
        case .warmup: return "Warm-up \(position(.warmup))"
        case .drop: return "Drop set"
        case .failure: return "Failure set"
        case .cooldown: return "Cool-down"
        }
    }

    /// What the phone's logger offers as a tap-to-use starting point for the
    /// live set: a warm-up's ramp step, or the last weight used on a lift with
    /// no prescription. Offered only; warm-ups are never prefilled.
    private func watchSuggestion(setIndex: Int) -> (weight: Double, reps: Int?)? {
        guard let exercise = currentExercise, let set = exercise.sets[safe: setIndex],
              set.weight <= 0, !exercise.isBodyweightOnly else { return nil }
        switch set.setType {
        case .warmup:
            let position = exercise.sets.filter { $0.setType == .warmup }.firstIndex { $0.id == set.id } ?? 0
            if let ramp = waveWarmups(exerciseIndex: currentExerciseIndex), let step = ramp[safe: position] {
                return (step.weight, step.reps)
            }
            if let weights = suggestedWarmupWeights(exerciseIndex: currentExerciseIndex) {
                let step = [weights.warmup1, weights.warmup2][safe: position] ?? weights.warmup2
                return step > 0 ? (step, nil) : nil
            }
            return nil
        case .working where !exercise.hasPrescription:
            return lastUsedWeights[exercise.exerciseId].map { ($0, nil) }
        default:
            return nil
        }
    }

    /// Puts values on the live set (pending only; a working set's GOAL
    /// snapshot is untouched).
    private func setLiveSetValuesFromWatch(weight: Double?, reps: Int?) throws {
        if currentExercise?.needsTrainingMax == true { throw WorkoutIntentError.missingTarget }
        guard let setIndex = watchLiveSetIndex else { throw WorkoutIntentError.noUpcomingSet }
        if let weight, currentExercise?.isBodyweightOnly != true {
            exercises[currentExerciseIndex].sets[setIndex].weight = max(0, weight)
        }
        if let reps {
            exercises[currentExerciseIndex].sets[setIndex].reps = max(0, reps)
        }
        pushActivityUpdate()
    }

    /// Logs the live set with the values the Watch shows.
    private func logLiveSetFromWatch(weight: Double?, reps: Int?) async throws {
        try setLiveSetValuesFromWatch(weight: weight, reps: reps)
        guard let setIndex = watchLiveSetIndex,
              let set = currentExercise?.sets[safe: setIndex] else { throw WorkoutIntentError.noUpcomingSet }
        guard set.reps > 0, currentExercise?.isBodyweightOnly == true || set.weight > 0 else {
            throw WorkoutIntentError.missingTarget
        }
        await completeSet(exerciseIndex: currentExerciseIndex, setIndex: setIndex)
    }

    /// The Watch records a workout happening now, when it's saved to Health.
    /// A backdated one is logged after the fact; its heart rate isn't this.
    private var recordsOnWatch: Bool {
        HealthKitService.shared.savesWorkouts && Calendar.current.isDateInToday(workoutDate)
    }

    /// Starts the Live Activity once exercises are loaded. Called from
    /// `startWorkout()` and the recovery flow.
    ///
    /// Async because `LiveActivityService.start` ends any orphaned
    /// activities before requesting a new one — without awaiting that, we
    /// could end up with two activities visible on the Lock Screen at
    /// once and a corrupted render.
    private func startLiveActivity() async {
        guard currentExercise != nil else { return }
        let initialState = buildContentState()
        let workoutDisplayName = dayName.isEmpty ? templateName
            : (templateName.isEmpty ? dayName : "\(templateName) · \(dayName)")
        await LiveActivityService.shared.start(
            workoutName: workoutDisplayName,
            startedAt: startTime,
            initialState: initialState
        )
        registerIntentHandlers()
        watchLinked = true
        WatchSyncService.shared.send(watchState(from: initialState))
        if recordsOnWatch { HealthKitService.shared.launchWatchWorkout() }
    }

    /// Builds the current ContentState — used both for the initial state and
    /// for incremental updates. Centralizes the upcoming-set lookup so the
    /// Lock Screen steppers and the rest of the layout stay in sync.
    private func buildContentState() -> WorkoutActivityAttributes.ContentState {
        guard let exercise = currentExercise else {
            return WorkoutActivityAttributes.ContentState(
                currentExerciseName: "",
                setProgress: "",
                elapsedSeconds: elapsedSeconds,
                restEndDate: nil,
                isRestActive: false,
                pendingWeight: nil,
                pendingReps: 0,
                pendingRPE: nil,
                goalWeight: nil,
                goalReps: 0,
                goalRPE: nil,
                previousSet: nil,
                weightStep: 5,
                weightUnit: WeightUnit.current.symbol,
                currentExerciseIndex: currentExerciseIndex,
                currentSetIndex: 0,
                setKind: .other
            )
        }
        let completedWorking = exercise.sets.filter { $0.isCompleted && $0.setType == .working }.count
        let nextSetNumberForLabel = min(completedWorking + 1, exercise.targetSets)

        // Find the next un-completed set on the current exercise. Prefer
        // working sets; if none remain (e.g., user is at warmup), pick the
        // next un-completed set regardless of type.
        let upcoming = exercise.sets.firstIndex(where: { !$0.isCompleted && $0.setType == .working })
            ?? exercise.sets.firstIndex(where: { !$0.isCompleted })
        let upcomingSet = upcoming.flatMap { exercise.sets[safe: $0] }

        // Previous-session set at the same set position. Sourced from
        // `previousSets` which the workout-start fetch populates with the
        // most recent prior session's WorkoutSets (scoped by workout day).
        let previous: WorkoutActivityAttributes.PreviousSetSummary?
        if let upcomingSet,
           upcomingSet.setType == .working,
           let prevForExercise = exercise.previousSets.first {
            // Match on setNumber, not array index, since prior session may
            // have had warmup sets at lower positions.
            let match = prevForExercise.first(where: {
                $0.setNumber == upcomingSet.setNumber
            })
            previous = match.map {
                WorkoutActivityAttributes.PreviousSetSummary(
                    weight: exercise.isBodyweightOnly ? nil : $0.weight,
                    reps: $0.reps,
                    rpe: $0.rpe
                )
            }
        } else {
            previous = nil
        }

        let restEnd: Date? = (restTimerActive && restTimerRemaining > 0)
            ? Date().addingTimeInterval(TimeInterval(restTimerRemaining))
            : nil

        let kind: WorkoutActivityAttributes.SetKind
        switch upcomingSet?.setType {
        case .working: kind = .working
        case .warmup:  kind = .warmup
        default:       kind = .other
        }

        let weightStep = ProgressionService.weightIncrement(for: exercise.equipment)

        return WorkoutActivityAttributes.ContentState(
            currentExerciseName: exercise.exerciseName,
            setProgress: "Set \(nextSetNumberForLabel)/\(exercise.targetSets)",
            elapsedSeconds: elapsedSeconds,
            restEndDate: restEnd,
            isRestActive: restEnd != nil,
            pendingWeight: exercise.isBodyweightOnly ? nil : upcomingSet?.weight,
            pendingReps: upcomingSet?.reps ?? 0,
            pendingRPE: upcomingSet?.rpe,
            goalWeight: exercise.isBodyweightOnly ? nil : upcomingSet?.targetWeight,
            goalReps: upcomingSet?.targetReps ?? 0,
            goalRPE: upcomingSet?.targetRPE,
            previousSet: previous,
            weightStep: weightStep > 0 ? weightStep : 5,
            weightUnit: WeightUnit.current.symbol,
            currentExerciseIndex: currentExerciseIndex,
            currentSetIndex: upcoming ?? 0,
            setKind: kind
        )
    }

    // MARK: - Intent Bridge

    /// Wires the WorkoutIntentBridge to this VM so Lock Screen / Dynamic
    /// Island stepper + LOG buttons can call back in.
    private func registerIntentHandlers() {
        WorkoutIntentBridge.shared.logSetHandler = { [weak self] in
            guard let self else { throw WorkoutIntentError.noActiveWorkout }
            try await self.handleLogSetFromIntent()
        }
        WorkoutIntentBridge.shared.logSetWithValuesHandler = { [weak self] weight, reps, rpe in
            guard let self else { throw WorkoutIntentError.noActiveWorkout }
            try await self.handleLogSetWithValuesFromIntent(weight: weight, reps: reps, rpe: rpe)
        }
        WorkoutIntentBridge.shared.adjustSetHandler = { [weak self] field, direction in
            guard let self else { throw WorkoutIntentError.noActiveWorkout }
            try self.handleAdjustSetFromIntent(field: field, direction: direction)
        }
        WorkoutIntentBridge.shared.skipRestHandler = { [weak self] in
            guard let self else { throw WorkoutIntentError.noActiveWorkout }
            self.cancelRestTimer()
        }
        WorkoutIntentBridge.shared.setValuesHandler = { [weak self] weight, reps in
            guard let self else { throw WorkoutIntentError.noActiveWorkout }
            try self.handleSetValuesFromIntent(weight: weight, reps: reps)
        }
        WorkoutIntentBridge.shared.nextExerciseHandler = { [weak self] in
            guard let self, self.canGoToNext else { throw WorkoutIntentError.noUpcomingSet }
            self.goToNextExercise()
        }
        WorkoutIntentBridge.shared.finishHandler = { [weak self] in
            guard let self else { throw WorkoutIntentError.noActiveWorkout }
            // The summary is drawn by the workout screen; bring it up first
            // so a workout finished from the wrist ends the same way.
            WorkoutCoordinator.current?.expand()
            await self.completeWorkout()
        }
        WorkoutIntentBridge.shared.rateHandler = { [weak self] rpe in
            guard let self, let ref = self.pendingRating else { throw WorkoutIntentError.noUpcomingSet }
            self.rateLoggedSet(ref, rpe: rpe)
        }
        WorkoutIntentBridge.shared.addRestHandler = { [weak self] seconds in
            guard let self else { throw WorkoutIntentError.noActiveWorkout }
            self.adjustRunningTimer(by: seconds)
        }
        WorkoutIntentBridge.shared.undoHandler = { [weak self] in
            guard let self else { throw WorkoutIntentError.noActiveWorkout }
            try await self.undoFromWatch()
        }
        WorkoutIntentBridge.shared.liveSetValuesHandler = { [weak self] weight, reps in
            guard let self else { throw WorkoutIntentError.noActiveWorkout }
            try self.setLiveSetValuesFromWatch(weight: weight, reps: reps)
        }
        WorkoutIntentBridge.shared.logLiveSetHandler = { [weak self] weight, reps in
            guard let self else { throw WorkoutIntentError.noActiveWorkout }
            try await self.logLiveSetFromWatch(weight: weight, reps: reps)
        }
        WorkoutIntentBridge.shared.addSetHandler = { [weak self] raw in
            guard let self, let type = SetType(rawValue: raw) else { throw WorkoutIntentError.noActiveWorkout }
            self.addSet(exerciseIndex: self.currentExerciseIndex, setType: type)
            self.pushActivityUpdate()
        }
    }

    /// The Watch's Digital Crown: puts exact values on the upcoming working
    /// set (pending values only — the GOAL snapshot is untouched).
    private func handleSetValuesFromIntent(weight: Double?, reps: Int?) throws {
        // A 5/3/1 lift's sets come from its training max; until that's set
        // on the phone there's nothing to prescribe or log.
        if currentExercise?.needsTrainingMax == true { throw WorkoutIntentError.missingTarget }
        guard exercises.indices.contains(currentExerciseIndex),
              let upcomingIndex = exercises[currentExerciseIndex].sets.firstIndex(where: {
                  !$0.isCompleted && $0.setType == .working
              }) else {
            throw WorkoutIntentError.noUpcomingSet
        }
        if let weight, !exercises[currentExerciseIndex].isBodyweightOnly {
            exercises[currentExerciseIndex].sets[upcomingIndex].weight = max(0, weight)
        }
        if let reps {
            exercises[currentExerciseIndex].sets[upcomingIndex].reps = max(1, reps)
        }
        pushActivityUpdate()
    }

    /// Cleared in completeWorkout / abandonWorkout so the bridge stops routing
    /// taps to a workout that's already over.
    private func unregisterIntentHandlers() {
        WorkoutIntentBridge.shared.logSetHandler = nil
        WorkoutIntentBridge.shared.logSetWithValuesHandler = nil
        WorkoutIntentBridge.shared.adjustSetHandler = nil
        WorkoutIntentBridge.shared.skipRestHandler = nil
        WorkoutIntentBridge.shared.setValuesHandler = nil
        WorkoutIntentBridge.shared.nextExerciseHandler = nil
        WorkoutIntentBridge.shared.finishHandler = nil
        WorkoutIntentBridge.shared.rateHandler = nil
        WorkoutIntentBridge.shared.addRestHandler = nil
        WorkoutIntentBridge.shared.undoHandler = nil
        WorkoutIntentBridge.shared.liveSetValuesHandler = nil
        WorkoutIntentBridge.shared.logLiveSetHandler = nil
        WorkoutIntentBridge.shared.addSetHandler = nil
    }

    /// Called from `LogSetIntent.perform()` via `WorkoutIntentBridge`. Logs
    /// the next un-completed working set on the current exercise using the
    /// pending values (already on the SetEntry — adjusted by the steppers).
    /// Reuses the existing `completeSet` path for save / offline-queue / PR
    /// detection / rest timer / haptics / autosave.
    private func handleLogSetFromIntent() async throws {
        if currentExercise?.needsTrainingMax == true { throw WorkoutIntentError.missingTarget }
        guard exercises.indices.contains(currentExerciseIndex) else {
            throw WorkoutIntentError.noUpcomingSet
        }
        let exercise = exercises[currentExerciseIndex]
        guard let upcomingIndex = exercise.sets.firstIndex(where: {
            !$0.isCompleted && $0.setType == .working
        }) else {
            throw WorkoutIntentError.noUpcomingSet
        }
        let target = exercise.sets[upcomingIndex]
        if !exercise.isBodyweightOnly, target.weight <= 0 {
            throw WorkoutIntentError.missingTarget
        }
        if target.reps <= 0 {
            throw WorkoutIntentError.missingTarget
        }
        await completeSet(exerciseIndex: currentExerciseIndex, setIndex: upcomingIndex)
    }

    /// Called from `LogSetByVoiceIntent.perform()` via `WorkoutIntentBridge`.
    /// Mutates the next un-completed working set with the spoken values, then
    /// commits it through the same `completeSet` path so PR detection, rest
    /// timer, autosave, and Live Activity all stay coherent.
    private func handleLogSetWithValuesFromIntent(weight: Double, reps: Int, rpe: Double?) async throws {
        guard exercises.indices.contains(currentExerciseIndex) else {
            throw WorkoutIntentError.noUpcomingSet
        }
        guard let upcomingIndex = exercises[currentExerciseIndex].sets.firstIndex(where: {
            !$0.isCompleted && $0.setType == .working
        }) else {
            throw WorkoutIntentError.noUpcomingSet
        }
        guard reps > 0 else {
            throw WorkoutIntentError.missingTarget
        }

        // For bodyweight-only exercises, ignore any weight Siri parsed —
        // there's no field for it. For everything else, voice always supplies
        // an explicit number, so we don't reject zero (some people legitimately
        // bench just the bar at 0 added load on assistance work).
        let isBodyweight = exercises[currentExerciseIndex].isBodyweightOnly
        if !isBodyweight {
            exercises[currentExerciseIndex].sets[upcomingIndex].weight = max(0, weight)
        }
        exercises[currentExerciseIndex].sets[upcomingIndex].reps = reps
        if let rpe = Self.normalizedRPE(rpe) {
            exercises[currentExerciseIndex].sets[upcomingIndex].rpe = rpe
        }

        await completeSet(exerciseIndex: currentExerciseIndex, setIndex: upcomingIndex)
    }

    /// Called from `AdjustSetIntent.perform()`. Bumps the chosen field on
    /// the upcoming set up or down by one increment, then pushes a Live
    /// Activity update so the Lock Screen reflects the new value.
    private func handleAdjustSetFromIntent(field: SetField, direction: AdjustDirection) throws {
        guard exercises.indices.contains(currentExerciseIndex) else {
            throw WorkoutIntentError.noUpcomingSet
        }
        let exercise = exercises[currentExerciseIndex]
        guard let upcomingIndex = exercise.sets.firstIndex(where: {
            !$0.isCompleted && $0.setType == .working
        }) else {
            throw WorkoutIntentError.noUpcomingSet
        }

        let sign: Double = (direction == .up) ? 1 : -1

        switch field {
        case .weight:
            // No-op for bodyweight exercises — there's no weight to adjust.
            guard !exercise.isBodyweightOnly else { return }
            let step = ProgressionService.weightIncrement(for: exercise.equipment)
            let increment = step > 0 ? step : 5
            let current = exercises[currentExerciseIndex].sets[upcomingIndex].weight
            let next = max(0, current + sign * increment)
            exercises[currentExerciseIndex].sets[upcomingIndex].weight = next
        case .reps:
            let current = exercises[currentExerciseIndex].sets[upcomingIndex].reps
            // Clamp at 1 going down — a 0-rep set isn't loggable.
            let next = max(1, current + Int(sign))
            exercises[currentExerciseIndex].sets[upcomingIndex].reps = next
        case .rpe:
            let setEntry = exercises[currentExerciseIndex].sets[upcomingIndex]
            let next: Double?
            if let c = setEntry.rpe {
                let bumped = c + sign
                next = (bumped < 1) ? nil : Self.normalizedRPE(bumped)
            } else {
                // First tap from nil seeds at the program's target RPE so the
                // user lands on a sensible value matched to their training
                // mode (hypertrophy ~7-8, strength ~8-9). Falls back to 7.
                next = Self.normalizedRPE(setEntry.targetRPE ?? 7)
            }
            exercises[currentExerciseIndex].sets[upcomingIndex].rpe = next
        }

        pushActivityUpdate()
    }

    // MARK: - Lifecycle

    /// Set at the first call: a workout started from the Watch is begun by
    /// the coordinator, and the workout screen's own `.task` must not start
    /// it a second time when the app comes to the front.
    private(set) var startRequested = false

    func startWorkout(template: Template, day: WorkoutDay, date: Date = Date()) async {
        guard !startRequested else { return }
        startRequested = true
        isLoading = true
        errorMessage = nil
        templateName = template.name
        self.template = template
        dayName = day.name

        guard let userId = currentUserId else {
            errorMessage = "Not authenticated."
            isLoading = false
            return
        }

        // 1. The session id is minted on the device so sets can reference it
        //    before the server has the row. The insert goes out through the
        //    outbox, so a dead zone doesn't stop the workout from starting.
        let draft = SessionDraft(
            id: UUID(), userId: userId, templateId: template.id, workoutDayId: day.id, startedAt: date
        )
        SyncOutbox.shared.enqueue(.createSession(draft))
        Task { await SyncOutbox.shared.flush() }
        sessionId = draft.id
        currentWorkoutDayId = day.id
        startTime = date
        workoutDate = date

        // A cycle restart queued moments ago should land before the server is read.
        if SyncOutbox.shared.hasPendingProgramChange {
            await SyncOutbox.shared.flush(waitingAtMost: .seconds(5))
        }

        // 2–3. History, targets, training maxes and PR marks: from the server
        //      when it answers, otherwise the last copy saved on this phone.
        let dayExercises = day.exercises ?? []
        let context: WorkoutDayContext
        do {
            context = try await WorkoutDayContextLoader().load(userId: userId, day: day)
            if context.isComplete {
                OfflineCache.saveDayContext(context, userId: userId, dayId: day.id)
            }
        } catch {
            if let cached = OfflineCache.loadDayContext(userId: userId, dayId: day.id) {
                context = cached
                offlineStartNotice = "No signal — targets come from the last time this day was loaded on your phone. Everything you log is saved and uploads when you're back online."
            } else {
                context = .empty
                offlineStartNotice = "No signal, and this day hasn't been loaded on your phone yet, so there are no targets this time. Everything you log is saved and uploads when you're back online."
            }
        }
        let previousData = context.previousSets
        let targets = context.targets
        let trainingMaxes = context.trainingMaxes
        let waveContexts = context.waveContexts
        trainingMaxEstimates = context.trainingMaxEstimates
        prBaselines = context.prBaselines

        // 4. Build ExerciseLogEntry array
        exercises = dayExercises.sorted(by: { $0.sortOrder < $1.sortOrder }).map { dayExercise in
            // Filter prior-session sets to WORKING ONLY before storage + positional
            // indexing. Otherwise warmups at the front of the prior session's set
            // list shift the alignment — working set 1 (this session) ends up
            // matched to prev warmup #1, working set 2 to prev warmup #2, etc.
            // Downstream consumers (per-set "Last:" lines, deload retargets, set
            // feedback) all want working-only context anyway.
            let prevSets = (previousData[dayExercise.exerciseId] ?? []).filter {
                $0.setType == .working
            }
            // Defense-in-depth: re-clamp the loaded target's rep range against
            // the current rep cap. Saved targets may have been computed when the
            // cap was different (or unset), so we always re-apply the cap on load.
            let target = Self.clampedTarget(
                targets[dayExercise.exerciseId],
                trainingMode: dayExercise.trainingMode,
                repCap: dayExercise.repCap
            )
            let restSeconds = dayExercise.restSecondsOverride
                ?? dayExercise.exercise?.defaultRestSeconds
                ?? AppConstants.Defaults.restTimerSeconds

            // Pre-fill sets: compute per-set targets from progression decision + previous set data
            let equipmentType = dayExercise.exercise?.equipment ?? ""
            var sets: [SetEntry] = []
            let waveContext = waveContexts[dayExercise.exerciseId]
            if dayExercise.progressionRule == .wave531 {
                // The wave owns the layout: three sets from TM × percent.
                // With no TM yet the rows exist but stay empty until the
                // lifter sets one (needsTrainingMax).
                sets = Self.waveSetEntries(
                    context: waveContext,
                    waveIndex: waveContext?.waveIndex ?? target?.programWeek ?? 0,
                    equipment: equipmentType
                )
            } else {
                // Boring But Big: a hypertrophy lift with no history on this
                // day but a TM on record starts at 50% of it — the book's
                // starting point — and the engine takes over from there.
                let bbbSeed: (weight: Double, reps: Int)? = {
                    guard target == nil, prevSets.isEmpty, dayExercise.trainingMode == .hypertrophy else { return nil }
                    let tm = trainingMaxes[dayExercise.exerciseId]?.value
                        ?? trainingMaxEstimates[dayExercise.exerciseId].map {
                            WaveProgression.trainingMax(fromOneRepMax: $0.oneRepMax, equipment: equipmentType)
                        }
                    guard let tm else { return nil }
                    return (WaveProgression.round(tm * 0.5, equipment: equipmentType), min(10, dayExercise.effectiveRepMax))
                }()
                for i in 1...dayExercise.targetSets {
                    if let bbbSeed {
                        sets.append(SetEntry(
                            setNumber: i, setType: .working, weight: bbbSeed.weight, reps: bbbSeed.reps,
                            targetWeight: bbbSeed.weight, targetReps: bbbSeed.reps
                        ))
                        continue
                    }
                    let prev = prevSets[safe: i - 1]
                    let (w, r, expectedRPE) = Self.perSetTarget(
                        decision: target,
                        previousSet: prev,
                        trainingMode: dayExercise.trainingMode,
                        setScheme: dayExercise.setScheme,
                        setPosition: i - 1,
                        totalSets: dayExercise.targetSets,
                        equipment: equipmentType
                    )
                    sets.append(SetEntry(
                        setNumber: i,
                        setType: .working,
                        weight: w,
                        reps: r,
                        targetWeight: w,
                        targetReps: r,
                        targetRPE: expectedRPE
                    ))
                }
            }

            return ExerciseLogEntry(
                id: dayExercise.id,
                exerciseId: dayExercise.exerciseId,
                exerciseName: dayExercise.exercise?.name ?? "Unknown Exercise",
                muscleGroup: dayExercise.exercise?.muscleGroup ?? "",
                equipment: dayExercise.exercise?.equipment ?? "",
                trainingMode: dayExercise.trainingMode,
                setScheme: dayExercise.setScheme,
                progressionRule: dayExercise.progressionRule,
                waveContext: waveContext,
                targetSets: dayExercise.targetSets,
                restSeconds: restSeconds,
                sortOrder: dayExercise.sortOrder,
                sets: sets,
                previousSets: prevSets.isEmpty ? [] : [prevSets],
                progressionTarget: target,
                repCap: dayExercise.repCap,
                notes: dayExercise.notes,
                supersetGroup: dayExercise.supersetGroup
            )
        }

        // 5. Keep screen awake during workout
        UIApplication.shared.isIdleTimerDisabled = true

        // 6. Start periodic auto-save for crash recovery
        startAutoSave()

        // 7. Start Live Activity (Lock Screen + Dynamic Island)
        await startLiveActivity()

        // 8. Detect performance-based deload targets and offer a choice.
        //    These were baked in at the previous session's completion; rather
        //    than apply the lighter weights silently, prompt the user.
        //    A wave lift's `.deload` is a programmed TM reset, not the
        //    engine's opinion — it applies as written and is not offered.
        let deloadIndices = exercises.indices.filter { i in
            guard exercises[i].progressionRule == .autoregulated else { return false }
            switch exercises[i].progressionTarget?.decision {
            case .deload, .deloadVolume: return true
            default: return false
            }
        }
        if !deloadIndices.isEmpty {
            pendingDeload = PendingDeload(
                exerciseIndices: deloadIndices,
                exerciseNames: deloadIndices.map { exercises[$0].exerciseName }
            )
        }

        // 8b. Back after time off? Asked before anything else; a pending
        //     performance deload waits behind it (the view shows one prompt
        //     at a time) and is kept as the lighter option if they ease in.
        if let away = TimeAway.daysAway(sessionDates: context.recentSessionDates ?? [], startingAt: date) {
            // A lift whose cycle was just restarted program-wide is already at
            // the 5s week on the TM the lifter chose; easing it again would
            // double the cut.
            let fresh = { (i: Int) in self.exercises[i].waveContext?.restartedCycle != true }
            let restart = exercises.indices.filter { i in
                guard exercises[i].progressionRule == .wave531, fresh(i),
                      let index = exercises[i].waveContext?.waveIndex else { return false }
                return index == 1 || index == 2
            }
            // The deload week is already light; the 5s week gets 90%.
            let waveEase = exercises.indices.filter { i in
                exercises[i].progressionRule == .wave531 && fresh(i) && exercises[i].waveContext?.waveIndex == 0
            }
            let withTrainingMax = exercises.indices.filter { i in
                exercises[i].progressionRule == .wave531 && fresh(i) && exercises[i].waveContext != nil
            }
            let otherWaveDays = (template.workoutDays ?? []).contains { other in
                other.id != day.id && (other.exercises ?? []).contains { $0.progressionRule == .wave531 }
            }
            let flaggedForDeload = Set(pendingDeload?.exerciseIndices ?? [])
            let ease = exercises.indices.filter { i in
                exercises[i].progressionRule == .autoregulated
                    // Already lowered by a cycle restart: lowering again would double it.
                    && !CycleRestart.isEase(reasoning: exercises[i].progressionTarget?.reasoning)
                    && !exercises[i].previousSets.isEmpty
                    && !flaggedForDeload.contains(i)
                    && exercises[i].sets.contains { $0.setType == .working && $0.weight > 0 }
            }
            if !restart.isEmpty || !waveEase.isEmpty || !ease.isEmpty {
                pendingReturn = PendingReturn(
                    daysAway: away,
                    restartIndices: restart,
                    waveEaseIndices: waveEase,
                    easeIndices: ease,
                    trainingMaxIndices: withTrainingMax,
                    offersProgramRestart: otherWaveDays && !(restart.isEmpty && waveEase.isEmpty),
                    restartNames: restart.map { exercises[$0].exerciseName },
                    waveEaseNames: waveEase.map { exercises[$0].exerciseName },
                    easeNames: ease.map { exercises[$0].exerciseName }
                )
            }
        }

        // 9. Check if proactive (time-based) deload should be suggested. Skip
        //    when a performance deload prompt is already pending so the user
        //    isn't shown two deload prompts at once — and after time off,
        //    which is its own recovery.
        if pendingDeload == nil, pendingReturn == nil, let templateId = template.id as UUID? {
            deloadSuggestion = try? await progressionService.shouldSuggestDeload(
                userId: userId,
                templateId: templateId
            )
        }

        isLoading = false
    }

    // MARK: - Deload Suggestion Actions

    func dismissDeloadSuggestion() {
        deloadSuggestion = nil
    }

    func applyDeloadToAllExercises() {
        for i in exercises.indices {
            // A 5/3/1 lift has its own deload week; leave its wave alone.
            guard exercises[i].progressionRule == .autoregulated,
                  let target = exercises[i].progressionTarget else { continue }
            let deloadWeight = (target.targetWeight * 0.9).rounded()
            let roundedWeight = WeightUnit.current.loadGrid(for: exercises[i].equipment).down(deloadWeight)

            exercises[i].progressionTarget = ProgressionTarget(
                exerciseId: target.exerciseId,
                trainingMode: target.trainingMode,
                targetWeight: roundedWeight,
                targetRepsLow: target.targetRepsLow,
                targetRepsHigh: target.targetRepsHigh,
                targetRPE: target.targetRPE,
                decision: .deload,
                reasoning: "Proactive deload — reducing weight 10% for recovery.",
                previousWeight: target.previousWeight,
                previousReps: target.previousReps,
                previousRPE: target.previousRPE,
                estimatedOneRM: target.estimatedOneRM
            )

            // Update pre-filled working sets *and* their GOAL snapshots: the
            // snapshot is what's persisted as the target, and leaving it at
            // the pre-deload weight graded a lifter who did the deload as a miss.
            for j in exercises[i].sets.indices
            where !exercises[i].sets[j].isCompleted && exercises[i].sets[j].setType == .working {
                let old = exercises[i].sets[j]
                let prev = exercises[i].previousSets.first?[safe: j]
                let (w, r, rpe) = Self.perSetTarget(
                    decision: exercises[i].progressionTarget,
                    previousSet: prev,
                    trainingMode: exercises[i].trainingMode,
                    setScheme: exercises[i].setScheme,
                    setPosition: j,
                    totalSets: exercises[i].targetSets,
                    equipment: exercises[i].equipment
                )
                exercises[i].sets[j] = SetEntry(
                    setNumber: old.setNumber, setType: old.setType, weight: w, reps: r,
                    targetWeight: w, targetReps: r, targetRPE: rpe
                )
            }
        }
        deloadSuggestion = nil
    }

    // MARK: - Returning After Time Off Actions

    /// Restart mid-cycle 5/3/1 lifts at the 5s week and take 10% off every
    /// other lift's planned weight for this session. Lifts already flagged
    /// for a performance deload keep their (lighter) deload targets. Nothing
    /// persists: the engine judges what was actually lifted, and a restarted
    /// wave lift's journal row names the 3s week next, as after any 5s week.
    ///
    /// `cutTrainingMax` (offered after `trainingMaxCutDays`): every 5/3/1 TM
    /// on the day drops 10% and is saved (`.reset`, the book's own rule), so
    /// the whole next cycle runs lighter. A lift whose TM was cut isn't also
    /// eased to 90% for the session — that would take 19% off.
    func easeBackIn(cutTrainingMax: Bool = false) {
        guard let pending = pendingReturn else { return }
        let cut = cutTrainingMax && pending.offersTrainingMaxCut

        if cut, let userId = currentUserId {
            for i in pending.trainingMaxIndices where exercises.indices.contains(i) {
                guard var context = exercises[i].waveContext,
                      !exercises[i].sets.contains(where: \.isCompleted) else { continue }
                let lowered = WaveProgression.round(context.trainingMax * Self.returnLoadFactor, equipment: exercises[i].equipment)
                queueTrainingMax(userId: userId, exerciseId: exercises[i].exerciseId, value: lowered, source: .reset)
                context.trainingMax = lowered
                exercises[i].waveContext = context
            }
        }

        for i in pending.restartIndices where exercises.indices.contains(i) {
            guard var context = exercises[i].waveContext,
                  !exercises[i].sets.contains(where: \.isCompleted) else { continue }
            context.waveIndex = 0
            exercises[i].waveContext = context
            exercises[i].sets = Self.waveSetEntries(context: context, waveIndex: 0, equipment: exercises[i].equipment)
        }

        for i in pending.waveEaseIndices where exercises.indices.contains(i) {
            guard var context = exercises[i].waveContext,
                  !exercises[i].sets.contains(where: \.isCompleted) else { continue }
            if !cut { context.sessionLoadFactor = Self.returnLoadFactor }
            exercises[i].waveContext = context
            exercises[i].sets = Self.waveSetEntries(context: context, waveIndex: context.waveIndex, equipment: exercises[i].equipment)
        }

        easeEngineLifts(pending.easeIndices)

        pendingReturn = nil
        pendingDeload = nil
        saveWorkoutState()
        pushActivityUpdate()
    }

    /// Ease back in, restarting the cycle on every day of the program rather
    /// than only today's: each 5/3/1 lift's next session, whatever day it's
    /// on, runs the 5s week, from a TM lowered 10% when `cutTrainingMax`.
    /// Today's lifts restart now; other engine lifts today start at 90%, as
    /// with `easeBackIn`. Queued, so it works without signal.
    func restartCycleEverywhere(cutTrainingMax: Bool) async {
        guard let pending = pendingReturn, let template, let userId = currentUserId else { return }
        let plan = await CycleRestartService().plan(
            userId: userId, days: template.workoutDays ?? [], lowerTrainingMax: cutTrainingMax
        )
        applyCycleRestart(plan)
        easeEngineLifts(pending.easeIndices)
        pendingReturn = nil
        pendingDeload = nil
        saveWorkoutState()
        pushActivityUpdate()
    }

    // MARK: - Cycle restart mid-workout

    /// The program this workout belongs to, when it runs 5/3/1 anywhere — the
    /// workout menu then offers a cycle restart.
    var cycleRestartTemplate: Template? {
        guard let template, (template.workoutDays ?? []).contains(where: { day in
            (day.exercises ?? []).contains { $0.progressionRule == .wave531 }
        }) else { return nil }
        return template
    }

    /// What a restart does to today's 5/3/1 lifts: the untouched ones switch
    /// to the 5s week now; ones with sets logged keep them and restart when
    /// the workout finishes.
    var cycleRestartToday: (now: [String], afterFinish: [String]) {
        var now: [String] = [], later: [String] = []
        for exercise in exercises where exercise.progressionRule == .wave531 && exercise.waveContext != nil {
            if exercise.sets.contains(where: \.isCompleted) { later.append(exercise.exerciseName) }
            else { now.append(exercise.exerciseName) }
        }
        return (now, later)
    }

    /// Restart the program's cycle from inside a workout (the restart sheet,
    /// from the workout menu or the welcome-back prompt). Today's wave lifts
    /// follow `cycleRestartToday`; a lift already logged carries
    /// `restartTrainingMax` so its finalization writes the restart instead of
    /// advancing the wave — without that the session's own row, written after
    /// the restart, would put this day back mid-cycle (and a deload week would
    /// run the cycle-end verdict on top of the cut). Other lifts chosen for
    /// lowering on today's day drop 10% in place, on the sets not yet logged;
    /// their rows aren't queued, since this workout writes its own when it
    /// finishes. The sheet answers the welcome-back prompt, so it's cleared.
    func restartCycle(_ plan: CycleRestart.Plan) {
        applyCycleRestart(plan)
        let today = Set(plan.eases.filter { $0.dayId == currentWorkoutDayId }.map(\.exerciseId))
        easeEngineLifts(exercises.indices.filter {
            exercises[$0].progressionRule != .wave531 && today.contains(exercises[$0].exerciseId)
        })
        pendingReturn = nil
        saveWorkoutState()
        pushActivityUpdate()
    }

    /// Queues the program-wide restart and applies it to today's wave lifts.
    private func applyCycleRestart(_ plan: CycleRestart.Plan) {
        guard let userId = currentUserId else { return }
        CycleRestartService().apply(plan, userId: userId, skippingTargetsOn: currentWorkoutDayId)

        for i in exercises.indices where exercises[i].progressionRule == .wave531 {
            guard var context = exercises[i].waveContext,
                  let lift = plan.lifts.first(where: { $0.exerciseId == exercises[i].exerciseId }) else { continue }
            if exercises[i].sets.contains(where: \.isCompleted) {
                context.restartTrainingMax = lift.newTrainingMax
                exercises[i].waveContext = context
                continue
            }
            context.trainingMax = lift.newTrainingMax
            context.waveIndex = 0
            context.sessionLoadFactor = nil
            context.restartedCycle = true
            context.pendingReview = nil
            exercises[i].waveContext = context
            exercises[i].sets = Self.waveSetEntries(context: context, waveIndex: 0, equipment: exercises[i].equipment)
        }
    }

    /// Engine lifts' working sets at 90% of the plan, rounded down to the grid.
    private func easeEngineLifts(_ indices: [Int]) {
        for i in indices where exercises.indices.contains(i) {
            let grid = WeightUnit.current.loadGrid(for: exercises[i].equipment)
            for j in exercises[i].sets.indices
            where !exercises[i].sets[j].isCompleted && exercises[i].sets[j].setType == .working && exercises[i].sets[j].weight > 0 {
                let old = exercises[i].sets[j]
                let eased = grid.down(old.weight * Self.returnLoadFactor)
                // The GOAL snapshot moves with it: the eased weight is what
                // was asked today, so meeting it is a hit, not a miss.
                exercises[i].sets[j] = SetEntry(
                    setNumber: old.setNumber,
                    setType: old.setType,
                    weight: eased,
                    reps: old.reps,
                    targetWeight: eased,
                    targetReps: old.targetReps,
                    targetRPE: old.targetRPE
                )
            }
        }
    }

    /// Keep today's prescription. A performance deload waiting behind the
    /// prompt is offered next.
    func continueAsPlanned() {
        pendingReturn = nil
    }

    // MARK: - Performance Deload Prompt Actions

    /// User accepted the performance-based deload — keep the loaded deload targets.
    func takeDeload() {
        pendingDeload = nil
    }

    /// User declined the deload — recompute each flagged exercise's target with
    /// deload suppressed so they continue progressing normally, and rebuild the
    /// not-yet-completed pre-filled sets (and their GOAL snapshots) to match.
    func keepProgressing() async {
        guard let pending = pendingDeload else { return }
        guard let userId = currentUserId else {
            pendingDeload = nil
            return
        }

        for i in pending.exerciseIndices where exercises.indices.contains(i) {
            let exercise = exercises[i]
            let recentSessions = (try? await workoutService.fetchPreviousSetsForExercise(
                exerciseId: exercise.exerciseId,
                userId: userId,
                workoutDayId: currentWorkoutDayId,
                limit: 3
            )) ?? []

            guard let newTarget = progressionService.calculateTarget(
                exerciseId: exercise.exerciseId,
                trainingMode: exercise.trainingMode,
                setScheme: exercise.setScheme,
                equipment: exercise.equipment,
                recentSessions: recentSessions,
                repCap: exercise.repCap,
                allowDeload: false
            ) else { continue }

            exercises[i].progressionTarget = newTarget

            for j in exercises[i].sets.indices
            where !exercises[i].sets[j].isCompleted && exercises[i].sets[j].setType == .working {
                let old = exercises[i].sets[j]
                let prev = exercises[i].previousSets.first?[safe: j]
                let (w, r, rpe) = Self.perSetTarget(
                    decision: newTarget,
                    previousSet: prev,
                    trainingMode: exercises[i].trainingMode,
                    setScheme: exercises[i].setScheme,
                    setPosition: j,
                    totalSets: exercises[i].targetSets,
                    equipment: exercises[i].equipment
                )
                exercises[i].sets[j] = SetEntry(
                    setNumber: old.setNumber,
                    setType: old.setType,
                    weight: w,
                    reps: r,
                    targetWeight: w,
                    targetReps: r,
                    targetRPE: rpe
                )
            }
        }

        pendingDeload = nil
        pushActivityUpdate()
    }

    // MARK: - Wave (5/3/1) Lifts

    /// Three working rows from TM × wave percent. Without a context the rows
    /// carry the wave's reps and no weight, which is what the ledger shows
    /// while the TM card is up. The + set's target is its minimum; RPE is not
    /// prescribed (5/3/1 doesn't use it), so the target snapshot leaves it nil.
    static func waveSetEntries(context: WaveContext?, waveIndex: Int, equipment: String) -> [SetEntry] {
        if let context {
            return WaveProgression.prescribe(
                trainingMax: context.prescribingMax, waveIndex: context.waveIndex, equipment: equipment
            ).enumerated().map { i, p in
                SetEntry(setNumber: i + 1, setType: .working, weight: p.weight, reps: p.reps,
                         targetWeight: p.weight, targetReps: p.reps)
            }
        }
        return WaveProgression.wave(at: waveIndex).steps.enumerated().map { i, step in
            SetEntry(setNumber: i + 1, setType: .working, weight: 0, reps: step.reps)
        }
    }

    /// Replaces the not-yet-completed working rows with the current wave's
    /// prescription; warm-ups and logged sets are untouched.
    private func rebuildWaveSets(exerciseIndex: Int) {
        guard let context = exercises[exerciseIndex].waveContext else { return }
        let fresh = Self.waveSetEntries(context: context, waveIndex: context.waveIndex, equipment: exercises[exerciseIndex].equipment)
        var sets = exercises[exerciseIndex].sets
        let workingIndices = sets.indices.filter { sets[$0].setType == .working }
        for (position, index) in workingIndices.enumerated() where !sets[index].isCompleted {
            guard let p = fresh[safe: position] else { continue }
            sets[index] = SetEntry(
                setNumber: sets[index].setNumber, setType: .working,
                weight: p.weight, reps: p.reps, rpe: sets[index].rpe,
                targetWeight: p.targetWeight, targetReps: p.targetReps
            )
        }
        exercises[exerciseIndex].sets = sets
    }

    /// First time on a 5/3/1 lift: record the TM and fill in this session's sets.
    func setTrainingMax(exerciseIndex: Int, value: Double, source: TrainingMax.Source) async {
        guard exercises.indices.contains(exerciseIndex), value > 0,
              let userId = currentUserId else { return }
        let exercise = exercises[exerciseIndex]
        queueTrainingMax(userId: userId, exerciseId: exercise.exerciseId, value: value, source: source)
        let waveIndex = exercise.progressionTarget?.programWeek ?? 0
        exercises[exerciseIndex].waveContext = WaveContext(trainingMax: value, waveIndex: waveIndex, pendingReview: nil)
        trainingMaxEstimates[exercise.exerciseId] = nil
        rebuildWaveSets(exerciseIndex: exerciseIndex)
        saveWorkoutState()
        pushActivityUpdate()
    }

    /// Through the outbox like every other workout write, so a 5/3/1 lift can
    /// be started — and logged — without signal.
    private func queueTrainingMax(userId: UUID, exerciseId: UUID, value: Double, source: TrainingMax.Source) {
        SyncOutbox.shared.enqueue(.insertTrainingMax(TrainingMaxDraft(
            id: UUID(), userId: userId, exerciseId: exerciseId, value: value, source: source, createdAt: Date()
        )))
        Task { await SyncOutbox.shared.flush() }
    }

    /// Answer to the cycle-end review banner. Keeping the verdict just clears
    /// it; taking the book's alternative writes that TM and rebuilds the sets.
    func resolveTrainingMaxReview(exerciseIndex: Int, useBookAlternative: Bool) async {
        guard exercises.indices.contains(exerciseIndex),
              var context = exercises[exerciseIndex].waveContext,
              let review = context.pendingReview else { return }
        if useBookAlternative, let userId = currentUserId {
            queueTrainingMax(
                userId: userId, exerciseId: exercises[exerciseIndex].exerciseId,
                value: review.bookAlternative, source: .bump
            )
            context.trainingMax = review.bookAlternative
        }
        context.pendingReview = nil
        exercises[exerciseIndex].waveContext = context
        rebuildWaveSets(exerciseIndex: exerciseIndex)
        saveWorkoutState()
        pushActivityUpdate()
    }

    func completeWorkout() async {
        guard let sessionId else { return }
        // Checked before anything is torn down: a failure here used to return
        // after the crash-recovery file was already deleted, losing the
        // workout and leaving the completion overlay up for good.
        guard let userId = currentUserId else {
            errorMessage = "You've been signed out. Sign in again to finish — this workout is saved on your phone."
            return
        }

        hasEnded = true
        watchSyncTask?.cancel()

        // Immediately show completion overlay and freeze the timer
        completionSets = totalCompletedSets
        completionDuration = elapsedSeconds
        timerTask?.cancel()
        isLoading = true

        let finishedAt = Date()
        let duration = Int(finishedAt.timeIntervalSince(startTime))
        // A backdated workout completes on the day it was logged for.
        let isBackdated = !Calendar.current.isDateInToday(workoutDate)

        // Hand the finish to the outbox *before* the recovery snapshot is
        // cleared, so at every moment one of the two holds the workout. The
        // completion is queued behind this session's sets and the
        // finalization behind the completion: the engine reads this session
        // back as history, so it must not run until all of it is on the server.
        let snapshot = makeSavedState(sessionId: sessionId)
        SyncOutbox.shared.enqueue(.completeSession(
            sessionId: sessionId, durationSeconds: duration,
            completedAt: isBackdated ? workoutDate : finishedAt
        ))
        // Apple Health gets its copy straight away — it's on the phone, so no
        // signal is needed. A backdated workout keeps the day it was logged for.
        let healthStart = isBackdated ? workoutDate : startTime
        let healthEnd = healthStart.addingTimeInterval(TimeInterval(max(duration, 60)))
        Task { await HealthKitService.shared.saveWorkout(sessionId: sessionId, start: healthStart, end: healthEnd) }
        WatchSyncService.shared.endWorkout(sessionId: sessionId, finish: .save)

        SyncOutbox.shared.enqueue(.finalize(PendingFinalization(
            sessionId: sessionId, userId: userId, workout: snapshot
        )))

        // CRITICAL: Cancel the periodic auto-save BEFORE clearing the file.
        // Otherwise a sleeping auto-save tick can wake up mid-completion and
        // write the state back to disk after we've cleared it, causing the
        // "Resume workout?" prompt to appear for an already-finished workout.
        isCompleting = true
        autoSaveTask?.cancel()
        autoSaveTask = nil
        WorkoutAutoSave.clear()

        // End the Live Activity immediately so the Lock Screen / Dynamic Island
        // don't keep showing a stale workout while post-processing runs.
        LiveActivityService.shared.endNow()
        unregisterIntentHandlers()

        // Refresh the home screen widget's last-workout date. The rest of
        // the snapshot fills in on the next dashboard load.
        WidgetService.updateAfterWorkoutCompletion(lastWorkoutDate: finishedAt)

        // With signal this finishes in a second or two and the summary shows
        // PRs and next targets as before. Without it, stop waiting: the
        // summary says they'll follow, and the outbox carries on alone.
        await SyncOutbox.shared.flush(waitingAtMost: .seconds(12))
        let result = SyncOutbox.shared.finalizationResults[sessionId]

        let exerciseSummaries: [WorkoutSummaryData.ExerciseSummary] = exercises.compactMap { exercise in
            let completed = exercise.sets.filter(\.isCompleted)
            guard !completed.isEmpty else { return nil }
            let topSet = completed.max(by: { $0.weight < $1.weight })
            return WorkoutSummaryData.ExerciseSummary(
                id: exercise.exerciseId,
                name: exercise.exerciseName,
                muscleGroup: exercise.muscleGroup,
                trainingMode: exercise.trainingMode,
                setsCompleted: completed.count,
                totalVolume: exercise.totalVolume,
                topWeight: topSet?.weight ?? 0,
                topReps: topSet?.reps ?? 0
            )
        }

        var summary = WorkoutSummaryData(
            duration: duration,
            totalSets: totalCompletedSets,
            totalVolume: totalVolume,
            exerciseSummaries: exerciseSummaries,
            newPRs: result?.newPRs ?? [],
            progressionDecisions: result?.decisions ?? [],
            iqPointsEarned: 0,
            newBadges: []
        )
        summary.progressionPending = result == nil
        summary.completedGoals = result?.completedGoals ?? []
        summary.workoutName = dayName.isEmpty ? templateName : "\(templateName) — \(dayName)"
        summary.dayName = dayName
        summary.workoutDate = workoutDate

        // Compute performance grades from set feedback
        let allFeedbacks = Array(setFeedback.values)
        summary.performanceGrade = SetFeedbackEngine.computeSessionGrade(feedbacks: allFeedbacks)
        summary.exercisePerformanceGrades = SetFeedbackEngine.computeExerciseGrades(
            exercises: exercises, feedbacks: setFeedback
        )

        // Count baseline exercises (no progression target = first time logging)
        // A wave lift's first session is fully prescribed from its TM, not a baseline.
        let baselineExercises = exercises.filter {
            $0.progressionTarget == nil && $0.waveContext == nil
                && $0.sets.contains(where: { $0.isCompleted && $0.setType == .working })
        }
        summary.baselineHypertrophyCount = baselineExercises.filter { $0.trainingMode == .hypertrophy }.count
        summary.baselineStrengthCount = baselineExercises.filter { $0.trainingMode == .strength }.count

        workoutSummary = summary

        cancelRestTimer()
        UIApplication.shared.isIdleTimerDisabled = false
        isLoading = false
    }

    func abandonWorkout() async {
        guard let sessionId else { return }
        hasEnded = true
        watchSyncTask?.cancel()

        // Cancel auto-save and clear state so a sleeping auto-save tick can't
        // fire and re-save the file.
        autoSaveTask?.cancel()
        autoSaveTask = nil
        WorkoutAutoSave.clear()

        // End the Live Activity so the Lock Screen / Dynamic Island clear
        LiveActivityService.shared.endNow()
        unregisterIntentHandlers()
        WatchSyncService.shared.endWorkout(sessionId: sessionId, finish: .discard)

        // A session the server never saw (started in a dead zone) is simply
        // dropped from the queue; otherwise the abandon is queued behind it.
        if !SyncOutbox.shared.discardUnsentSession(sessionId) {
            SyncOutbox.shared.enqueue(.abandonSession(sessionId: sessionId))
            Task { await SyncOutbox.shared.flush() }
        }

        timerTask?.cancel()
        cancelRestTimer()
        UIApplication.shared.isIdleTimerDisabled = false
    }

    // MARK: - Set Management

    func completeSet(exerciseIndex: Int, setIndex: Int) async {
        guard let sessionId,
              exercises.indices.contains(exerciseIndex),
              exercises[exerciseIndex].sets.indices.contains(setIndex) else { return }

        let set = exercises[exerciseIndex].sets[setIndex]
        guard !set.isCompleted, !set.isSaving else { return }
        let isBodyweight = exercises[exerciseIndex].isBodyweightOnly
        let needsWeight = !isBodyweight && set.weight <= 0
        guard !needsWeight, set.reps > 0 else {
            errorMessage = isBodyweight ? "Enter reps before completing." : "Enter weight and reps before completing."
            return
        }

        errorMessage = nil

        // Only persist a target when the engine actually prescribed one.
        // `SetEntry` falls back to the pending values when no target was
        // snapshotted, so warm-ups (never pre-filled by design) and the first
        // session of a new exercise would otherwise store a 0×0 "target" that
        // every set trivially meets. Reps are the discriminator rather than
        // weight, because bodyweight work legitimately prescribes zero load.
        let hasPrescription = set.setType == .working && set.targetReps > 0
        let targetWeight = hasPrescription ? set.targetWeight : nil
        let targetReps = hasPrescription ? set.targetReps : nil
        let targetRPE = hasPrescription ? set.targetRPE : nil

        // The set is logged the moment it's tapped; the upload happens in
        // order behind it. Waiting on the network here used to freeze the
        // Log button for up to a minute on a weak signal.
        let setId = UUID()
        SyncOutbox.shared.enqueue(.saveSet(SetDraft(
            id: setId,
            sessionId: sessionId,
            exerciseId: exercises[exerciseIndex].exerciseId,
            setNumber: set.setNumber,
            setType: set.setType,
            weight: set.weight,
            reps: set.reps,
            rpe: set.rpe,
            notes: set.notes,
            targetWeight: targetWeight,
            targetReps: targetReps,
            targetRPE: targetRPE,
            completedAt: Date()
        )))
        exercises[exerciseIndex].sets[setIndex].savedSetId = setId
        exercises[exerciseIndex].sets[setIndex].isCompleted = true
        Task { await SyncOutbox.shared.flush() }

        // Check for inline PRs (weight PR and rep PR)
        let completedSet = exercises[exerciseIndex].sets[setIndex]
        carryForwardIfBlank(exerciseIndex: exerciseIndex, from: completedSet)
        if completedSet.isCompleted && completedSet.setType == .working
            && completedSet.weight > 0 && completedSet.reps > 0 {
            let exerciseId = exercises[exerciseIndex].exerciseId
            let exerciseName = exercises[exerciseIndex].exerciseName
            var baseline = prBaselines[exerciseId] ?? .empty
            let newMark = PRBaseline.Mark(weight: completedSet.weight, reps: completedSet.reps, achievedAt: Date())

            // Weight PR: heaviest weight ever lifted
            let heaviest = baseline.heaviest
            // Rep PR: most reps ever at this exact weight. Needs a prior mark at
            // this weight — a lighter weight lifted for the first time is not a
            // record over anything, and would fire on every new ramp step.
            let previous = baseline.bestRepsAtWeight[completedSet.weight]

            if completedSet.weight > (heaviest?.weight ?? 0) {
                // Clear previous weight PR badge from earlier sets of the same exercise
                for i in 0..<exercises[exerciseIndex].sets.count where i != setIndex {
                    if exercises[exerciseIndex].sets[i].prType == .weight {
                        exercises[exerciseIndex].sets[i].prType = nil
                    }
                }
                exercises[exerciseIndex].sets[setIndex].prType = .weight
                let weightDelta = completedSet.weight - (heaviest?.weight ?? 0)
                // Epley formula: 1RM = weight × (1 + reps / 30)
                let est1RM = completedSet.reps > 1
                    ? completedSet.weight * (1.0 + Double(completedSet.reps) / 30.0)
                    : completedSet.weight
                prCelebration = PRCelebration(
                    exerciseName: exerciseName,
                    prType: .weight,
                    newValue: "\(formatWeightForPR(completedSet.weight)) \(WeightUnit.current.displayName) × \(completedSet.reps)",
                    previousValue: heaviest.map { "\(formatWeightForPR($0.weight)) \(WeightUnit.current.displayName) × \($0.reps)" } ?? "None",
                    previousDate: heaviest?.achievedAt,
                    delta: heaviest.map { _ in "+\(formatWeightForPR(weightDelta)) \(WeightUnit.current.displayName)" },
                    percentImprovement: heaviest.map { (weightDelta / $0.weight) * 100 },
                    estimated1RM: est1RM,
                    asOf: workoutDate
                )
                baseline.heaviest = newMark
                // A new heaviest weight is also, trivially, the most reps ever at
                // that weight — record it so the next set at the same weight is
                // judged against this one instead of celebrating a "Rep PR" over
                // nothing.
                baseline.bestRepsAtWeight[completedSet.weight] = newMark
            } else if let previous, completedSet.reps > previous.reps {
                // Clear previous rep PR badge at this weight from earlier sets
                for i in 0..<exercises[exerciseIndex].sets.count where i != setIndex {
                    if exercises[exerciseIndex].sets[i].prType == .reps
                        && exercises[exerciseIndex].sets[i].weight == completedSet.weight {
                        exercises[exerciseIndex].sets[i].prType = nil
                    }
                }
                exercises[exerciseIndex].sets[setIndex].prType = .reps
                let repDelta = completedSet.reps - previous.reps
                prCelebration = PRCelebration(
                    exerciseName: exerciseName,
                    prType: .reps,
                    newValue: "\(formatWeightForPR(completedSet.weight)) \(WeightUnit.current.displayName) × \(completedSet.reps)",
                    previousValue: "\(formatWeightForPR(previous.weight)) \(WeightUnit.current.displayName) × \(previous.reps)",
                    previousDate: previous.achievedAt,
                    delta: "+\(repDelta) reps",
                    percentImprovement: (Double(repDelta) / Double(previous.reps)) * 100,
                    estimated1RM: nil,
                    asOf: workoutDate
                )
                baseline.bestRepsAtWeight[completedSet.weight] = newMark
            }
            prBaselines[exerciseId] = baseline
        }

        // Compute coaching feedback for working sets
        refreshFeedback(exerciseIndex: exerciseIndex, setIndex: setIndex)

        // Start elapsed timer on first confirmed set
        if !timerStarted {
            startTime = Date()
            startElapsedTimer()
            timerStarted = true
        }

        // Superset auto-advance: if in a superset and not the last exercise,
        // skip rest timer and scroll to next exercise in the stacked view.
        if isInSuperset(exerciseIndex),
           let nextIndex = nextSupersetExercise(after: exerciseIndex) {
            // Auto-scroll to next superset exercise within stacked view (no rest)
            scrollToExerciseIndex = nextIndex
        } else if isInSuperset(exerciseIndex) && isLastInSuperset(exerciseIndex) {
            // Last exercise in superset round: scroll back to first exercise for next round
            if let firstInGroup = currentGroupIndices.first {
                scrollToExerciseIndex = firstInGroup
            }
            // Start rest timer after completing the full superset round.
            // Use the trailing set's RPE so a hard finisher earns more rest.
            if restTimerEnabled {
                startRestTimer(seconds: Self.smartRestSeconds(base: exercises[exerciseIndex].restSeconds, rpe: completedSet.rpe))
            }
        } else if restTimerEnabled {
            // Normal flow: start rest timer, scaled by the just-completed set's RPE.
            startRestTimer(seconds: Self.smartRestSeconds(base: exercises[exerciseIndex].restSeconds, rpe: completedSet.rpe))
        }

        // Haptic feedback — always strong for PR, medium for normal sets
        if exercises[exerciseIndex].sets[setIndex].isPR {
            let generator = UIImpactFeedbackGenerator(style: .heavy)
            generator.impactOccurred()
        } else {
            let generator = UIImpactFeedbackGenerator(style: .medium)
            generator.impactOccurred()
        }

        // Undo banner, and — for a working set logged without an RPE — the
        // "how hard was that?" prompt shown while resting.
        let ref = LoggedSetRef(exerciseIndex: exerciseIndex, setId: completedSet.id)
        lastLogged = ref
        if completedSet.setType == .working { watchUndoRef = ref }
        pendingRating = completedSet.setType == .working && completedSet.rpe == nil ? ref : nil

        // Auto-save workout state
        saveWorkoutState()

        // Update Live Activity with the new set progress (and rest timer if it
        // was just started above). Slight redundancy with startRestTimer's own
        // push is fine — Apple rate-limits internally.
        pushActivityUpdate()
    }

    // MARK: - After logging: rate, undo, edit

    /// A logged set, by id: indices shift when sets are added or removed.
    struct LoggedSetRef: Equatable {
        let exerciseIndex: Int
        let setId: UUID
    }

    /// The set just logged, for the Undo banner.
    var lastLogged: LoggedSetRef?
    /// A working set logged without an RPE: rated while resting instead of
    /// before logging, so logging an as-planned set stays one tap.
    var pendingRating: LoggedSetRef? { didSet { scheduleWatchSync() } }

    private func index(of ref: LoggedSetRef) -> Int? {
        exercises[safe: ref.exerciseIndex]?.sets.firstIndex { $0.id == ref.setId }
    }

    /// Rates the set just logged. The engine reads RPE from the finished
    /// workout's snapshot, so setting it here is enough for progression;
    /// the server copy is updated through the outbox. Rest is re-sized the
    /// way it would have been had the RPE been entered before logging.
    func rateLoggedSet(_ ref: LoggedSetRef, rpe: Double) {
        guard let setIndex = index(of: ref) else { return }
        let value = Self.normalizedRPE(rpe)
        exercises[ref.exerciseIndex].sets[setIndex].rpe = value
        queueSetUpdate(exercises[ref.exerciseIndex].sets[setIndex])
        refreshFeedback(exerciseIndex: ref.exerciseIndex, setIndex: setIndex)
        if restTimerActive {
            let base = exercises[safe: ref.exerciseIndex]?.restSeconds ?? restTimerDuration
            let sized = Self.smartRestSeconds(base: base, rpe: value)
            let delta = sized - restTimerTarget
            if delta != 0 { adjustRunningTimer(by: delta) }
        }
        pendingRating = nil
        saveWorkoutState()
        pushActivityUpdate()
    }

    func skipRating() {
        pendingRating = nil
    }

    /// Takes back the set just logged: it becomes the live set again with
    /// its values intact, and the rest it started is cancelled.
    /// The working set the Watch can take back. Kept apart from `lastLogged`,
    /// which the phone's Undo banner clears after a few seconds — the wrist
    /// is usually looked at later than that.
    var watchUndoRef: LoggedSetRef? { didSet { scheduleWatchSync() } }

    /// "185 × 8 · hit target" for the working set just logged.
    private var watchLastResult: String? {
        guard let ref = watchUndoRef, let i = index(of: ref),
              let exercise = exercises[safe: ref.exerciseIndex] else { return nil }
        let set = exercise.sets[i]
        let logged = exercise.isBodyweightOnly
            ? "\(set.reps) reps" : "\(formatWeightForPR(set.weight)) × \(set.reps)"
        guard set.targetReps > 0 else { return logged }
        if !exercise.isBodyweightOnly, set.targetWeight > 0, set.weight < set.targetWeight {
            return "\(logged) · lighter than target"
        }
        let delta = set.reps - set.targetReps
        if delta > 0 { return "\(logged) · +\(delta) rep\(delta == 1 ? "" : "s")" }
        if delta < 0 { return "\(logged) · \(-delta) short" }
        return "\(logged) · hit target"
    }

    /// Takes back the working set the Watch shows as just logged.
    func undoFromWatch() async throws {
        guard let ref = watchUndoRef, index(of: ref) != nil else { throw WorkoutIntentError.noUpcomingSet }
        lastLogged = ref
        await undoLastLog()
        watchUndoRef = nil
    }

    func undoLastLog() async {
        guard let ref = lastLogged, let setIndex = index(of: ref) else {
            lastLogged = nil
            return
        }
        exercises[ref.exerciseIndex].sets[setIndex].prType = nil
        await uncompleteSet(exerciseIndex: ref.exerciseIndex, setIndex: setIndex)
        cancelRestTimer()
        currentExerciseIndex = ref.exerciseIndex
        lastLogged = nil
        pendingRating = nil
        pushActivityUpdate()
    }

    func dismissLastLogged() {
        lastLogged = nil
    }

    /// Corrects a logged set in place — values, RPE — without un-logging it,
    /// which used to restart rest and lose its place. Its GOAL snapshot is
    /// untouched, so adherence still grades it against what was asked.
    func editLoggedSet(exerciseIndex: Int, setIndex: Int, weight: Double, reps: Int, rpe: Double?) {
        guard exercises.indices.contains(exerciseIndex),
              exercises[exerciseIndex].sets.indices.contains(setIndex),
              exercises[exerciseIndex].sets[setIndex].isCompleted else { return }
        exercises[exerciseIndex].sets[setIndex].weight = max(0, weight)
        exercises[exerciseIndex].sets[setIndex].reps = max(0, reps)
        exercises[exerciseIndex].sets[setIndex].rpe = Self.normalizedRPE(rpe)
        queueSetUpdate(exercises[exerciseIndex].sets[setIndex])
        refreshFeedback(exerciseIndex: exerciseIndex, setIndex: setIndex)
        if pendingRating?.setId == exercises[exerciseIndex].sets[setIndex].id, rpe != nil {
            pendingRating = nil
        }
        saveWorkoutState()
        pushActivityUpdate()
    }

    /// Queued behind the set's own insert, so it can't land first.
    private func queueSetUpdate(_ set: SetEntry) {
        guard let id = set.savedSetId else { return }
        SyncOutbox.shared.enqueue(.updateSet(SetUpdateDraft(id: id, weight: set.weight, reps: set.reps, rpe: set.rpe)))
        Task { await SyncOutbox.shared.flush() }
    }

    // MARK: - Moving through the workout

    /// The first exercise of the next group, for the "Next: …" button.
    var nextExercise: ExerciseLogEntry? {
        guard canGoToNext, let index = allGroups[safe: currentGroupPosition + 1]?.first else { return nil }
        return exercises[safe: index]
    }

    /// Exercises with working sets not logged, for the Finish confirmation.
    var unfinishedExercises: [(name: String, missing: Int)] {
        exercises.compactMap { exercise in
            let missing = exercise.targetSets - exercise.completedWorkingSetCount
            return missing > 0 ? (exercise.exerciseName, missing) : nil
        }
    }

    // MARK: - Adding an exercise

    /// Adds an exercise to this session only (the template is unchanged):
    /// three working sets, no prescription — the lifter picks the load, and
    /// the engine writes a target for it on this day once the workout ends.
    func addExercise(_ exercise: Exercise) async {
        var previous: [WorkoutSet] = []
        if let userId = currentUserId {
            let history = (try? await workoutService.fetchPreviousSetsForExercise(
                exerciseId: exercise.id, userId: userId, workoutDayId: currentWorkoutDayId, limit: 1
            )) ?? []
            previous = (history.first ?? []).filter { $0.setType == .working }
            if let baseline = try? await progressionService.fetchPRBaseline(userId: userId, exerciseId: exercise.id) {
                prBaselines[exercise.id] = baseline
            }
        }
        let sets = (1...3).map { i in
            SetEntry(setNumber: i, setType: .working, weight: previous[safe: i - 1]?.weight ?? 0, reps: previous[safe: i - 1]?.reps ?? 0)
        }
        exercises.append(ExerciseLogEntry(
            id: UUID(),
            exerciseId: exercise.id,
            exerciseName: exercise.name,
            muscleGroup: exercise.muscleGroup,
            equipment: exercise.equipment,
            trainingMode: .hypertrophy,
            targetSets: 3,
            restSeconds: restTimerDuration,
            sortOrder: (exercises.map(\.sortOrder).max() ?? 0) + 1,
            sets: sets,
            previousSets: previous.isEmpty ? [] : [previous],
            progressionTarget: nil
        ))
        currentExerciseIndex = exercises.count - 1
        saveWorkoutState()
        pushActivityUpdate()
    }

    // MARK: - Starting weights the lifter can pick

    /// The last working weight logged for a lift on any day — offered as a
    /// starting point on a lift with no prescription here. Never applied
    /// unless tapped.
    var lastUsedWeights: [UUID: Double] = [:]

    func loadLastUsedWeight(exerciseId: UUID) async {
        guard lastUsedWeights[exerciseId] == nil, let userId = currentUserId,
              let weight = try? await workoutService.fetchLastWorkingWeight(exerciseId: exerciseId, userId: userId),
              weight > 0 else { return }
        lastUsedWeights[exerciseId] = weight
    }

    /// Coaching for a logged working set, from its GOAL snapshot and what
    /// was logged. Re-run when the set's RPE or values change after logging.
    private func refreshFeedback(exerciseIndex: Int, setIndex: Int) {
        guard exercises.indices.contains(exerciseIndex),
              exercises[exerciseIndex].sets.indices.contains(setIndex) else { return }
        let completedSet = exercises[exerciseIndex].sets[setIndex]
        if completedSet.setType == .working {
            let exercise = exercises[exerciseIndex]
            let workingSets = exercise.sets.filter { $0.setType == .working }
            let setPosition = workingSets.firstIndex(where: { $0.id == completedSet.id }) ?? 0
            let prevSet = exercise.previousSets.first?.first(where: { $0.setNumber == completedSet.setNumber })
            let (_, _, prescribedRPE) = Self.perSetTarget(
                decision: exercise.progressionTarget,
                previousSet: prevSet,
                trainingMode: exercise.trainingMode,
                setScheme: exercise.setScheme,
                setPosition: setPosition,
                totalSets: exercise.targetSets,
                equipment: exercise.equipment
            )
            // Grade against the set's own GOAL snapshot — what it was actually
            // asked for, and what's persisted for adherence. Re-deriving it from
            // the stored target graded a 5/3/1 wave, an eased-back return and
            // an applied deload against numbers the lifter was never given.
            let tgtW = completedSet.targetWeight
            let tgtR = completedSet.targetReps
            let tgtRPE = completedSet.targetRPE ?? prescribedRPE
            let fb = SetFeedbackEngine.computeFeedback(
                setId: completedSet.id,
                actualWeight: completedSet.weight,
                actualReps: completedSet.reps,
                actualRPE: completedSet.rpe,
                targetWeight: tgtW,
                targetReps: tgtR,
                targetRPE: tgtRPE,
                decision: exercise.progressionTarget?.decision,
                trainingMode: exercise.trainingMode,
                setScheme: exercise.setScheme,
                isBodyweightOnly: exercise.isBodyweightOnly,
                hasTarget: exercise.progressionTarget != nil
            )
            setFeedback[completedSet.id] = fb
        }

    }

    func uncompleteSet(exerciseIndex: Int, setIndex: Int) async {
        guard exercises.indices.contains(exerciseIndex),
              exercises[exerciseIndex].sets.indices.contains(setIndex) else { return }

        let set = exercises[exerciseIndex].sets[setIndex]
        guard set.isCompleted, let savedId = set.savedSetId else { return }

        discardSavedSet(id: savedId)
        exercises[exerciseIndex].sets[setIndex].isCompleted = false
        exercises[exerciseIndex].sets[setIndex].savedSetId = nil
        setFeedback.removeValue(forKey: set.id)
        saveWorkoutState()
    }

    /// Undoes a logged set on the server. A set whose insert is still queued
    /// is simply taken out of the queue; otherwise the delete is queued behind
    /// everything else, so an undo works without signal too. (Before, a set
    /// logged offline had no id and could never be undone, and removing one
    /// left its insert queued to reappear later.)
    private func discardSavedSet(id: UUID) {
        if !SyncOutbox.shared.cancelQueuedSet(id: id) {
            SyncOutbox.shared.enqueue(.deleteSet(id: id))
            Task { await SyncOutbox.shared.flush() }
        }
    }

    /// Inserts 2 pre-filled warmup sets for compound barbell exercises:
    /// Warmup 1: ~50% of working weight × 10 reps
    /// Warmup 2: ~75% of working weight × 5 reps
    func addSuggestedWarmups(exerciseIndex: Int) {
        guard exercises.indices.contains(exerciseIndex) else { return }
        let exercise = exercises[exerciseIndex]

        // Use the first working set's weight as the reference
        let workingWeight = exercise.sets.first(where: { $0.setType == .working })?.weight
            ?? exercise.progressionTarget?.targetWeight ?? 0
        guard workingWeight > 0 else { return }

        let warmup1Weight = WeightUnit.current.loadGrid(for: exercise.equipment).down(workingWeight * 0.50)
        let warmup2Weight = WeightUnit.current.loadGrid(for: exercise.equipment).down(workingWeight * 0.75)

        let warmup1 = SetEntry(setNumber: 1, setType: .warmup, weight: warmup1Weight, reps: 10)
        let warmup2 = SetEntry(setNumber: 2, setType: .warmup, weight: warmup2Weight, reps: 5)

        // Insert at the beginning (before working sets)
        exercises[exerciseIndex].sets.insert(warmup2, at: 0)
        exercises[exerciseIndex].sets.insert(warmup1, at: 0)

        renumberSets(exerciseIndex: exerciseIndex)
    }

    /// Whether an exercise should show the warmup suggestion card.
    /// Only for barbell/smith machine hypertrophy exercises with no existing warmup sets.
    func shouldSuggestWarmup(exerciseIndex: Int) -> Bool {
        guard !dismissedWarmupSuggestions.contains(exerciseIndex) else { return false }
        guard let exercise = exercises[safe: exerciseIndex] else { return false }
        let isCompound = exercise.equipment == "barbell" || exercise.equipment == "smith_machine"
        // Ramped strength warms up on its own ascent; hypertrophy and a 5/3/1
        // wave (which starts at 65% of TM) both start cold.
        let startsCold = exercise.trainingMode == .hypertrophy || exercise.waveContext != nil
        let hasNoWarmups = !exercise.sets.contains(where: { $0.setType == .warmup })
        let hasWorkingWeight = exercise.sets.first(where: { $0.setType == .working })?.weight ?? 0 > 0
            || exercise.progressionTarget?.targetWeight ?? 0 > 0
        return isCompound && startsCold && hasNoWarmups && hasWorkingWeight
    }

    /// The book's 40/50/60% ramp for a wave lift. Guidance only.
    func waveWarmups(exerciseIndex: Int) -> [WaveProgression.SetPrescription]? {
        guard let exercise = exercises[safe: exerciseIndex], let context = exercise.waveContext else { return nil }
        return WaveProgression.warmups(trainingMax: context.prescribingMax, equipment: exercise.equipment)
    }

    func dismissWarmupSuggestion(exerciseIndex: Int) {
        dismissedWarmupSuggestions.insert(exerciseIndex)
    }

    /// Returns the suggested warmup weights for display in the suggestion card.
    func suggestedWarmupWeights(exerciseIndex: Int) -> (warmup1: Double, warmup2: Double)? {
        guard let exercise = exercises[safe: exerciseIndex] else { return nil }
        let workingWeight = exercise.sets.first(where: { $0.setType == .working })?.weight
            ?? exercise.progressionTarget?.targetWeight ?? 0
        guard workingWeight > 0 else { return nil }
        return (
            warmup1: WeightUnit.current.loadGrid(for: exercise.equipment).down(workingWeight * 0.50),
            warmup2: WeightUnit.current.loadGrid(for: exercise.equipment).down(workingWeight * 0.75)
        )
    }

    func addSet(exerciseIndex: Int, setType: SetType = .working) {
        guard exercises.indices.contains(exerciseIndex) else { return }

        let currentSets = exercises[exerciseIndex].sets
        // Find the last set of the same type for pre-filling weight
        let lastSameType = currentSets.last(where: { $0.setType == setType })
        let lastAny = currentSets.last
        let newSetNumber = (currentSets.last?.setNumber ?? 0) + 1

        let prefillWeight: Double
        switch setType {
        case .warmup, .cooldown:
            // Never pre-fill warmup or cooldown sets
            prefillWeight = 0
        default:
            prefillWeight = lastSameType?.weight ?? lastAny?.weight ?? 0
        }

        let newSet = SetEntry(
            setNumber: newSetNumber,
            setType: setType,
            weight: prefillWeight,
            reps: 0
        )

        // Insert in the right position: group by type sort order
        let insertIndex = findInsertIndex(for: setType, in: currentSets)
        exercises[exerciseIndex].sets.insert(newSet, at: insertIndex)

        // Renumber all sets
        renumberSets(exerciseIndex: exerciseIndex)
    }

    /// Find the correct insertion index to keep sets grouped by type.
    private func findInsertIndex(for setType: SetType, in sets: [SetEntry]) -> Int {
        // Find the last set with the same or lower sort order
        var insertAt = sets.count
        for (index, existingSet) in sets.enumerated().reversed() {
            if existingSet.setType.sortOrder <= setType.sortOrder {
                insertAt = index + 1
                break
            }
        }
        // If no set with lower/equal sort order found, insert at beginning
        if insertAt == sets.count && !sets.isEmpty {
            if let first = sets.first, first.setType.sortOrder > setType.sortOrder {
                insertAt = 0
            }
        }
        return insertAt
    }

    private func renumberSets(exerciseIndex: Int) {
        guard exercises.indices.contains(exerciseIndex) else { return }
        for i in exercises[exerciseIndex].sets.indices {
            exercises[exerciseIndex].sets[i].setNumber = i + 1
        }
    }

    func removeSet(exerciseIndex: Int, setIndex: Int) async {
        guard exercises.indices.contains(exerciseIndex),
              exercises[exerciseIndex].sets.indices.contains(setIndex) else { return }

        let set = exercises[exerciseIndex].sets[setIndex]

        if let savedId = set.savedSetId {
            discardSavedSet(id: savedId)
        }
        // Nothing left to rate or undo for a set that's gone.
        if pendingRating?.setId == set.id { pendingRating = nil }
        if lastLogged?.setId == set.id { lastLogged = nil }
        if watchUndoRef?.setId == set.id { watchUndoRef = nil }

        exercises[exerciseIndex].sets.remove(at: setIndex)
        renumberSets(exerciseIndex: exerciseIndex)
    }

    func updateWeight(exerciseIndex: Int, setIndex: Int, weight: Double) {
        guard exercises.indices.contains(exerciseIndex),
              exercises[exerciseIndex].sets.indices.contains(setIndex),
              !exercises[exerciseIndex].sets[setIndex].isCompleted else { return }
        exercises[exerciseIndex].sets[setIndex].weight = weight
    }

    func updateReps(exerciseIndex: Int, setIndex: Int, reps: Int) {
        guard exercises.indices.contains(exerciseIndex),
              exercises[exerciseIndex].sets.indices.contains(setIndex),
              !exercises[exerciseIndex].sets[setIndex].isCompleted else { return }
        exercises[exerciseIndex].sets[setIndex].reps = reps
    }

    func updateRPE(exerciseIndex: Int, setIndex: Int, rpe: Double?) {
        guard exercises.indices.contains(exerciseIndex),
              exercises[exerciseIndex].sets.indices.contains(setIndex),
              !exercises[exerciseIndex].sets[setIndex].isCompleted else { return }
        exercises[exerciseIndex].sets[setIndex].rpe = Self.normalizedRPE(rpe)
    }

    /// A *logged* RPE is always a whole number 1-10. The engine's prescribed
    /// RPE is not: the hypertrophy per-set ramp adds 0.5 per set and the
    /// mesocycle offset adds 0.5/1.0, so any path that seeds a logged value
    /// from a target (fill-from-target, the Live Activity stepper) would
    /// otherwise store a half step that `%.0f` then displays as whole.
    static func normalizedRPE(_ rpe: Double?) -> Double? {
        guard let rpe else { return nil }
        return min(max(rpe.rounded(), 1), 10)
    }

    func updateNote(exerciseIndex: Int, setIndex: Int, notes: String?) {
        guard exercises.indices.contains(exerciseIndex),
              exercises[exerciseIndex].sets.indices.contains(setIndex) else { return }
        let trimmed = notes?.trimmingCharacters(in: .whitespacesAndNewlines)
        exercises[exerciseIndex].sets[setIndex].notes = trimmed?.isEmpty == true ? nil : trimmed
    }

    func updateSetType(exerciseIndex: Int, setIndex: Int, setType: SetType) {
        guard exercises.indices.contains(exerciseIndex),
              exercises[exerciseIndex].sets.indices.contains(setIndex),
              !exercises[exerciseIndex].sets[setIndex].isCompleted else { return }
        exercises[exerciseIndex].sets[setIndex].setType = setType
    }

    // MARK: - Auto-Save & Recovery

    /// Saves current workout state to disk for crash recovery.
    func saveWorkoutState() {
        // Don't save state during or after completion — prevents a race
        // where a sleeping auto-save tick re-creates the file after we
        // cleared it in completeWorkout/abandonWorkout.
        guard !isCompleting else { return }
        guard let sessionId else { return }
        WorkoutAutoSave.save(makeSavedState(sessionId: sessionId))
    }

    /// The serializable workout: the crash-recovery snapshot, and what a
    /// queued finalization runs from.
    private func makeSavedState(sessionId: UUID) -> SavedWorkoutState {
        let savedExercises = exercises.map { exercise in
            SavedExerciseState(
                exerciseId: exercise.exerciseId,
                exerciseName: exercise.exerciseName,
                muscleGroup: exercise.muscleGroup,
                equipment: exercise.equipment,
                trainingMode: exercise.trainingMode,
                targetSets: exercise.targetSets,
                sortOrder: exercise.sortOrder,
                sets: exercise.sets.map { set in
                    SavedSetState(
                        setNumber: set.setNumber,
                        setType: set.setType,
                        weight: set.weight,
                        reps: set.reps,
                        rpe: set.rpe,
                        isCompleted: set.isCompleted,
                        savedSetId: set.savedSetId,
                        targetWeight: set.targetWeight,
                        targetReps: set.targetReps,
                        targetRPE: set.targetRPE,
                        prKind: set.prType?.storageKey
                    )
                },
                originalExerciseId: exercise.originalExerciseId,
                supersetGroup: exercise.supersetGroup,
                setScheme: exercise.setScheme,
                repCap: exercise.repCap,
                restSeconds: exercise.restSeconds,
                notes: exercise.notes,
                useAddedWeight: exercise.useAddedWeight,
                progressionRule: exercise.progressionRule,
                waveContext: exercise.waveContext
            )
        }

        return SavedWorkoutState(
            sessionId: sessionId,
            workoutDayId: currentWorkoutDayId,
            templateName: templateName,
            dayName: dayName,
            startTime: startTime,
            workoutDate: workoutDate,
            exercises: savedExercises
        )
    }

    /// Restores workout state from a saved snapshot (crash recovery).
    func restoreFromSavedState(_ state: SavedWorkoutState) {
        sessionId = state.sessionId
        currentWorkoutDayId = state.workoutDayId
        templateName = state.templateName
        dayName = state.dayName
        startTime = state.startTime
        workoutDate = state.workoutDate ?? state.startTime
        elapsedSeconds = Int(Date().timeIntervalSince(state.startTime))

        exercises = state.exercises.map { saved in
            var entry = ExerciseLogEntry(
                id: UUID(),
                exerciseId: saved.exerciseId,
                exerciseName: saved.exerciseName,
                muscleGroup: saved.muscleGroup,
                equipment: saved.equipment,
                trainingMode: saved.trainingMode,
                setScheme: saved.setScheme ?? .ramped,
                progressionRule: saved.progressionRule ?? .autoregulated,
                waveContext: saved.waveContext,
                targetSets: saved.targetSets,
                restSeconds: saved.restSeconds ?? AppConstants.Defaults.restTimerSeconds,
                sortOrder: saved.sortOrder,
                sets: saved.sets.map { savedSet in
                    var entry = SetEntry(
                        setNumber: savedSet.setNumber,
                        setType: savedSet.setType,
                        weight: savedSet.weight,
                        reps: savedSet.reps,
                        rpe: savedSet.rpe,
                        targetWeight: savedSet.targetWeight,
                        targetReps: savedSet.targetReps,
                        targetRPE: savedSet.targetRPE
                    )
                    entry.isCompleted = savedSet.isCompleted
                    entry.savedSetId = savedSet.savedSetId
                    entry.prType = PRType(storageKey: savedSet.prKind)
                    return entry
                },
                previousSets: [],
                originalExerciseId: saved.originalExerciseId,
                repCap: saved.repCap,
                notes: saved.notes,
                supersetGroup: saved.supersetGroup
            )
            entry.useAddedWeight = saved.useAddedWeight ?? false
            return entry
        }

        // Start timers
        startElapsedTimer()
        timerStarted = true
        UIApplication.shared.isIdleTimerDisabled = true
    }

    /// Re-attaches the history a recovered workout lost with the process: last
    /// session's sets, the prescribed targets, and the PR baseline. The snapshot
    /// deliberately doesn't carry these — they live in the DB and the previous
    /// session is still the last *completed* one, so the same fetches
    /// `startWorkout` makes resolve identically. Sets are left untouched; only
    /// exercise-level context is filled in.
    func hydrateRecoveredContext() async {
        guard let userId = currentUserId else { return }
        let exerciseIds = exercises.map(\.exerciseId)

        async let previousDataTask = workoutService.fetchPreviousSetsForExercises(
            exerciseIds: exerciseIds,
            userId: userId,
            workoutDayId: currentWorkoutDayId
        )
        async let targetsTask = progressionService.fetchLatestTargets(
            userId: userId,
            exerciseIds: exerciseIds,
            workoutDayId: currentWorkoutDayId
        )
        let previousData: [UUID: [WorkoutSet]]
        let targets: [UUID: ProgressionTarget]
        if let fetched = try? await previousDataTask {
            previousData = fetched
            targets = (try? await targetsTask) ?? [:]
            for exerciseId in exerciseIds {
                if let baseline = try? await progressionService.fetchPRBaseline(userId: userId, exerciseId: exerciseId) {
                    prBaselines[exerciseId] = baseline
                }
            }
        } else if let dayId = currentWorkoutDayId,
                  let cached = OfflineCache.loadDayContext(userId: userId, dayId: dayId) {
            // Resumed in a dead zone: the same copy an offline start uses.
            previousData = cached.previousSets
            targets = cached.targets
            prBaselines.merge(cached.prBaselines) { current, _ in current }
        } else {
            previousData = [:]
            targets = [:]
        }

        for i in exercises.indices {
            let exerciseId = exercises[i].exerciseId
            let prevSets = (previousData[exerciseId] ?? []).filter { $0.setType == .working }
            exercises[i].previousSets = prevSets.isEmpty ? [] : [prevSets]
            // A substituted exercise never carries a target (see substituteExercise).
            if exercises[i].originalExerciseId == nil {
                exercises[i].progressionTarget = Self.clampedTarget(
                    targets[exerciseId],
                    trainingMode: exercises[i].trainingMode,
                    repCap: exercises[i].repCap
                )
            }
            // A wave lift recovered before its TM was set still needs the
            // estimate the TM card opens with.
            if exercises[i].needsTrainingMax,
               let estimate = try? await trainingMaxService.estimateOneRepMax(userId: userId, exerciseId: exerciseId) {
                trainingMaxEstimates[exerciseId] = estimate
            }
        }
    }

    /// A first-session working set has no prescription, so the rows after it
    /// start at 0 × 0. Once the lifter has picked a weight, the next blank
    /// working set takes the same values as its pending numbers — pending
    /// only, never the GOAL snapshot, so nothing is persisted as a target the
    /// set trivially meets. Warm-ups stay blank by design.
    private func carryForwardIfBlank(exerciseIndex: Int, from completed: SetEntry) {
        // A bodyweight set has no weight; its reps still carry forward.
        let isBodyweight = exercises[safe: exerciseIndex]?.isBodyweightOnly == true
        guard completed.setType == .working, completed.reps > 0,
              completed.weight > 0 || isBodyweight else { return }
        guard let next = exercises[exerciseIndex].sets.firstIndex(where: {
            !$0.isCompleted && $0.setType == .working && $0.weight <= 0 && $0.reps <= 0 && $0.targetReps <= 0
        }) else { return }
        exercises[exerciseIndex].sets[next].weight = completed.weight
        exercises[exerciseIndex].sets[next].reps = completed.reps
    }

    /// Public entry point for starting auto-save (used by recovery flow).
    /// Also re-starts the Live Activity so a recovered workout shows on the
    /// Lock Screen / Dynamic Island just like a freshly started one.
    func startAutoSavePublic() {
        startAutoSave()
        // The recovery callsite is synchronous (alert button handler),
        // so kick off the Live Activity start in a Task. The cleanup of
        // any stale orphan from a prior crash happens inside `start()`
        // before the new activity is requested.
        Task { await startLiveActivity() }
    }

    /// Starts periodic auto-save (every 30 seconds).
    private func startAutoSave() {
        autoSaveTask?.cancel()
        autoSaveTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(30))
                guard let self, !Task.isCancelled else { break }
                self.saveWorkoutState()
            }
        }
    }


    // MARK: - Exercise Substitution

    /// Substitutes the exercise at the given index with a new exercise.
    /// Per user requirement: no target carryover from original exercise.
    /// If the user has logged the substitute exercise before, pre-fill from that data.
    func substituteExercise(at exerciseIndex: Int, with newExercise: Exercise) async {
        guard exercises.indices.contains(exerciseIndex) else { return }

        let original = exercises[exerciseIndex]

        // Fetch previous session data for the NEW exercise (if user has logged it before
        // on this same workout day). Filter to working-only so the warmup-bleed-into-
        // working-set bug doesn't reappear via the substitution path.
        var previousSets: [WorkoutSet] = []
        if let userId = currentUserId {
            let history = (try? await workoutService.fetchPreviousSetsForExercise(
                exerciseId: newExercise.id,
                userId: userId,
                workoutDayId: currentWorkoutDayId,
                limit: 1
            )) ?? []
            previousSets = (history.first ?? []).filter { $0.setType == .working }
            if let baseline = try? await progressionService.fetchPRBaseline(userId: userId, exerciseId: newExercise.id) {
                prBaselines[newExercise.id] = baseline
            }
        }

        // Build new sets: pre-fill from substitute's history or leave blank
        var newSets: [SetEntry] = []
        for i in 1...original.targetSets {
            let prev = previousSets[safe: i - 1]
            newSets.append(SetEntry(
                setNumber: i,
                setType: .working,
                weight: prev?.weight ?? 0,
                reps: prev?.reps ?? 0
            ))
        }

        // Replace exercise data — NO progression target carryover
        exercises[exerciseIndex].originalExerciseId = original.exerciseId
        exercises[exerciseIndex].exerciseId = newExercise.id
        exercises[exerciseIndex].exerciseName = newExercise.name
        exercises[exerciseIndex].muscleGroup = newExercise.muscleGroup
        exercises[exerciseIndex].equipment = newExercise.equipment
        exercises[exerciseIndex].previousSets = previousSets.isEmpty ? [] : [previousSets]
        exercises[exerciseIndex].progressionTarget = nil // No carryover
        // The wave belongs to the lift, not the slot: a stand-in has no TM
        // and runs autoregulated for the session.
        exercises[exerciseIndex].progressionRule = .autoregulated
        exercises[exerciseIndex].waveContext = nil

        // Remove uncompleted sets and add new ones
        let completedSets = original.sets.filter(\.isCompleted)
        exercises[exerciseIndex].sets = completedSets + newSets

        // Renumber
        renumberSets(exerciseIndex: exerciseIndex)

        // Haptic
        let generator = UINotificationFeedbackGenerator()
        generator.notificationOccurred(.success)
    }

    // MARK: - Superset Support

    /// Returns the exercises in the same superset group as the given exercise index.
    /// Returns an empty array if the exercise is not in a superset.
    func supersetExercises(for exerciseIndex: Int) -> [(index: Int, entry: ExerciseLogEntry)] {
        guard let group = exercises[safe: exerciseIndex]?.supersetGroup else { return [] }
        return exercises.enumerated()
            .filter { $0.element.supersetGroup == group }
            .map { (index: $0.offset, entry: $0.element) }
    }

    /// Returns true if the exercise at the given index is part of a superset.
    func isInSuperset(_ exerciseIndex: Int) -> Bool {
        exercises[safe: exerciseIndex]?.supersetGroup != nil
    }

    /// Returns the next exercise in the superset after the given index, or nil.
    func nextSupersetExercise(after exerciseIndex: Int) -> Int? {
        guard let group = exercises[safe: exerciseIndex]?.supersetGroup else { return nil }
        let supersetMembers = exercises.enumerated()
            .filter { $0.element.supersetGroup == group }
            .map(\.offset)
        guard let currentPos = supersetMembers.firstIndex(of: exerciseIndex) else { return nil }
        let nextPos = currentPos + 1
        if nextPos < supersetMembers.count {
            return supersetMembers[nextPos]
        }
        return nil // End of superset round
    }

    /// Returns true if this exercise is the last in its superset group.
    func isLastInSuperset(_ exerciseIndex: Int) -> Bool {
        return nextSupersetExercise(after: exerciseIndex) == nil
    }

    // MARK: - Ad-Hoc Supersets (session-only, not persisted to template)

    /// Returns exercises available to superset with the given exercise.
    func availableExercisesForSuperset(excluding exerciseIndex: Int) -> [(index: Int, name: String)] {
        let currentGroup = exercises[safe: exerciseIndex]?.supersetGroup
        return exercises.enumerated()
            .filter { idx, ex in
                guard idx != exerciseIndex else { return false }
                // If the source exercise isn't in a superset, show all other exercises
                guard let currentGroup else { return true }
                // If the source is in a superset, exclude exercises already in the same group
                return ex.supersetGroup != currentGroup
            }
            .map { (index: $0.offset, name: $0.element.exerciseName) }
    }

    /// Creates a session-only superset between two exercises.
    func createAdHocSuperset(exerciseIndex: Int, withExerciseIndex: Int) {
        let newGroup = (exercises.compactMap(\.supersetGroup).max() ?? -1) + 1
        exercises[exerciseIndex].supersetGroup = newGroup
        exercises[withExerciseIndex].supersetGroup = newGroup

        // Reorder so they're adjacent
        let targetIdx = withExerciseIndex
        let destIdx = exerciseIndex + 1

        if targetIdx != destIdx {
            let exercise = exercises.remove(at: targetIdx)
            let insertAt = targetIdx < destIdx ? destIdx - 1 : destIdx
            exercises.insert(exercise, at: insertAt)
        }

        // Navigate to the group start
        let groupStart = exercises.enumerated()
            .filter { $0.element.supersetGroup == newGroup }
            .map(\.offset)
            .first ?? exerciseIndex
        currentExerciseIndex = groupStart
    }

    /// Removes an exercise from its ad-hoc superset group.
    func removeFromAdHocSuperset(exerciseIndex: Int) {
        guard let group = exercises[safe: exerciseIndex]?.supersetGroup else { return }
        exercises[exerciseIndex].supersetGroup = nil

        // If only 1 exercise remains in the group, remove it too
        let remaining = exercises.enumerated().filter { $0.element.supersetGroup == group }
        if remaining.count == 1, let orphan = remaining.first {
            exercises[orphan.offset].supersetGroup = nil
        }
    }

    // MARK: - Bodyweight Weight Toggle

    func toggleAddedWeight(exerciseIndex: Int) {
        guard exercises[safe: exerciseIndex] != nil else { return }
        exercises[exerciseIndex].useAddedWeight.toggle()
    }

    // MARK: - Timers

    private func startElapsedTimer() {
        timerTask?.cancel()
        timerTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard let self, !Task.isCancelled else { break }
                self.elapsedSeconds = Int(Date().timeIntervalSince(self.startTime))
            }
        }
    }

    func adjustRestTimerDuration(by delta: Int) {
        let newDuration = restTimerDuration + delta
        restTimerDuration = max(15, min(600, newDuration)) // 15s – 10min
    }

    /// Returns the rest duration to actually use for the *next* rest period,
    /// adjusting the user's chosen base by RPE when smart rest is enabled.
    /// Hard sets (RPE ≥ 8.5) get a bump; easy sets (RPE ≤ 6) get a trim.
    /// Sets with no RPE logged use the base unchanged.
    static func smartRestSeconds(base: Int, rpe: Double?) -> Int {
        let smartEnabled = UserDefaults.standard.object(forKey: AppConstants.UserDefaultsKeys.smartRestTimerEnabled) as? Bool
            ?? AppConstants.Defaults.smartRestTimerEnabled
        guard smartEnabled, let rpe else { return base }

        let adjustment: Int
        if rpe >= AppConstants.SmartRest.highRPEThreshold {
            adjustment = AppConstants.SmartRest.highRPEBonusSeconds
        } else if rpe <= AppConstants.SmartRest.lowRPEThreshold {
            adjustment = AppConstants.SmartRest.lowRPEReductionSeconds
        } else {
            return base
        }
        return max(AppConstants.SmartRest.minSeconds,
                   min(AppConstants.SmartRest.maxSeconds, base + adjustment))
    }

    /// Add time to the currently running rest timer.
    func adjustRunningTimer(by delta: Int) {
        guard restTimerActive else { return }
        let newRemaining = restTimerRemaining + delta
        let newTarget = restTimerTarget + delta
        restTimerRemaining = max(0, newRemaining)
        restTimerTarget = max(1, newTarget)
        if restTimerRemaining == 0 {
            cancelRestTimer()
        } else {
            NotificationService.shared.scheduleRestEndNotification(after: TimeInterval(restTimerRemaining))
            pushActivityUpdate()
        }
    }

    func startRestTimer(seconds: Int) {
        cancelRestTimer()
        restTimerTarget = seconds
        restTimerRemaining = seconds
        restTimerActive = true
        // Local notification so the user is alerted when rest ends even if the
        // app is backgrounded (the in-process tick is suspended off-screen).
        NotificationService.shared.scheduleRestEndNotification(after: TimeInterval(seconds))
        // Push to Live Activity so the Lock Screen / Dynamic Island show the
        // countdown immediately. The activity layout uses Text(timerInterval:)
        // to tick down without further updates from us.
        pushActivityUpdate()

        restTimerTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard let self, !Task.isCancelled else { break }
                if self.restTimerRemaining > 0 {
                    self.restTimerRemaining -= 1
                } else {
                    self.restTimerActive = false
                    // Foreground tick reached zero — the scheduled alert is now
                    // redundant; cancel it so it doesn't also fire as a banner.
                    NotificationService.shared.cancelRestEndNotification()
                    // Haptic when timer completes
                    let generator = UINotificationFeedbackGenerator()
                    generator.notificationOccurred(.success)
                    // Push to clear restEndDate on the activity
                    self.pushActivityUpdate()
                    break
                }
            }
        }
    }

    func cancelRestTimer() {
        let wasActive = restTimerActive
        restTimerTask?.cancel()
        restTimerActive = false
        restTimerRemaining = 0
        restTimerTarget = 0
        NotificationService.shared.cancelRestEndNotification()
        if wasActive {
            pushActivityUpdate()
        }
    }

    private func formatWeightForPR(_ weight: Double) -> String {
        weight.truncatingRemainder(dividingBy: 1) == 0
            ? String(format: "%.0f", weight)
            : String(format: "%.1f", weight)
    }
}
