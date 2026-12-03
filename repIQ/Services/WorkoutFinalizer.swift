import Foundation

/// What the server still has to do after a workout ends: PRs, the next
/// progression target per lift, the 5/3/1 journal and cycle verdict, goals.
/// Captured as data so it can run whenever the server is reachable — right
/// away on a normal finish, or after the gym's dead zone.
struct PendingFinalization: Codable, Sendable {
    let sessionId: UUID
    let userId: UUID
    let workout: SavedWorkoutState
    /// Positions in `workout.exercises` already handled. Positions rather than
    /// exercise ids because the same lift can appear twice on a day.
    var finishedExerciseIndices: [Int] = []
}

struct FinalizationResult: Sendable {
    var newPRs: [PRSummary] = []
    var decisions: [ProgressionSummary] = []
    var completedGoals: [Goal] = []
}

/// Runs a `PendingFinalization`. Network failures throw instead of being
/// swallowed: a target computed from a history fetch that silently failed is
/// a wrong target (a "baseline" for a lift with months of history, or a 5/3/1
/// cycle reset because no AMRAP sets came back), and it would be persisted as
/// if it were right. Throwing leaves the work queued to retry.
///
/// Must only run once the session's sets and completion are on the server —
/// the engine reads this session back as part of its history. `SyncOutbox`
/// guarantees that by ordering.
struct WorkoutFinalizer {
    private let progressionService = ProgressionService()
    private let workoutService = WorkoutService()
    private let trainingMaxService = TrainingMaxService()
    private let goalService = GoalService()

    func run(
        _ pending: inout PendingFinalization,
        checkpoint: (PendingFinalization) -> Void
    ) async throws -> FinalizationResult {
        var result = FinalizationResult()
        let workout = pending.workout

        for (index, exercise) in workout.exercises.enumerated()
        where !pending.finishedExerciseIndices.contains(index) {
            let completedWorking = exercise.sets.filter { $0.isCompleted && $0.setType == .working }
            if !completedWorking.isEmpty {
                try await finalize(
                    exercise, completedWorking: completedWorking,
                    pending: pending, result: &result
                )
            }
            pending.finishedExerciseIndices.append(index)
            checkpoint(pending)
        }

        // The day's offline copy still describes the session before this one.
        // Refresh it now that the server has the new targets, so the next
        // dead-zone start on this day prescribes from them. Off the summary's
        // critical path.
        if let dayId = workout.workoutDayId,
           let day = OfflineCache.loadTemplates(userId: pending.userId)?
               .flatMap({ $0.workoutDays ?? [] })
               .first(where: { $0.id == dayId }) {
            let userId = pending.userId
            Task { try? await WorkoutDayContextLoader().refresh(userId: userId, day: day) }
        }

        // Best-effort: a goal check that fails changes nothing that a later
        // workout's evaluation won't pick up.
        result.completedGoals = (try? await goalService.evaluateActiveGoals(userId: pending.userId)) ?? []
        return result
    }

    private func finalize(
        _ exercise: SavedExerciseState,
        completedWorking: [SavedSetState],
        pending: PendingFinalization,
        result: inout FinalizationResult
    ) async throws {
        let workoutDayId = pending.workout.workoutDayId
        let workoutSets = completedWorking.map { set in
            WorkoutSet(
                id: set.savedSetId ?? UUID(),
                sessionId: pending.sessionId,
                exerciseId: exercise.exerciseId,
                setNumber: set.setNumber,
                setType: set.setType,
                weight: set.weight,
                reps: set.reps,
                rpe: set.rpe,
                isPR: false,
                notes: nil,
                completedAt: pending.workout.workoutDate ?? pending.workout.startTime,
                createdAt: pending.workout.workoutDate ?? pending.workout.startTime
            )
        }

        try await workoutService.markPRSets(
            ids: completedWorking.filter { $0.prKind != nil }.compactMap(\.savedSetId)
        )

        let newPRs = try await progressionService.detectPRs(
            exerciseId: exercise.exerciseId,
            userId: pending.userId,
            sessionId: pending.sessionId,
            completedSets: workoutSets
        )
        result.newPRs += newPRs.map {
            PRSummary(exerciseName: exercise.exerciseName, recordType: $0.recordType, value: $0.value, previousValue: nil)
        }

        let target: ProgressionTarget?
        // A wave lift's next prescription is its next wave, not the engine's
        // read of recent sessions.
        if exercise.progressionRule == .wave531, let context = exercise.waveContext {
            target = try await recordWaveSession(
                exercise, context: context, completedWorking: completedWorking,
                userId: pending.userId, workoutDayId: workoutDayId, sessionId: pending.sessionId
            )
        } else {
            // Scoped to the workout day so the same lift on different days
            // keeps independent progression. This session is already
            // completed on the server, so the fetch includes it.
            let recentSessions = try await workoutService.fetchPreviousSetsForExercise(
                exerciseId: exercise.exerciseId,
                userId: pending.userId,
                workoutDayId: workoutDayId,
                limit: 3
            )
            target = progressionService.calculateTarget(
                exerciseId: exercise.exerciseId,
                trainingMode: exercise.trainingMode,
                setScheme: exercise.setScheme ?? .ramped,
                equipment: exercise.equipment,
                recentSessions: recentSessions,
                repCap: exercise.repCap
            )
            if let target {
                try await progressionService.saveTarget(
                    target, userId: pending.userId, workoutDayId: workoutDayId, sessionId: pending.sessionId
                )
            }
        }

        if let target {
            result.decisions.append(ProgressionSummary(
                exerciseName: exercise.exerciseName,
                decision: target.decision,
                targetWeight: target.targetWeight,
                targetReps: target.targetRepRangeDisplay,
                reasoning: target.reasoning
            ))
        }
    }

    /// Writes the journal row for a completed wave session and, when the
    /// deload week just finished, the cycle-end verdict and its TM row. The
    /// AMRAP results of the cycle's first three waves are read back from the
    /// journal rows written after each of them.
    private func recordWaveSession(
        _ exercise: SavedExerciseState,
        context: WaveContext,
        completedWorking: [SavedSetState],
        userId: UUID,
        workoutDayId: UUID?,
        sessionId: UUID
    ) async throws -> ProgressionTarget {
        if let restartTM = context.restartTrainingMax {
            let target = CycleRestart.target(
                exerciseId: exercise.exerciseId, trainingMax: restartTM,
                equipment: exercise.equipment, lowered: restartTM < context.trainingMax
            )
            try await progressionService.saveTarget(target, userId: userId, workoutDayId: workoutDayId, sessionId: sessionId)
            return target
        }

        let topSet = completedWorking.max(by: { $0.weight < $1.weight })
        let amrap = topSet.map {
            WaveProgression.AMRAPResult(waveIndex: context.waveIndex, weight: $0.weight, reps: $0.reps)
        }

        var verdict: WaveProgression.Verdict?
        var nextTrainingMax = context.trainingMax
        if context.wave.isDeload {
            let rows = try await progressionService.fetchRecentTargets(
                userId: userId, exerciseId: exercise.exerciseId,
                workoutDayId: workoutDayId, limit: 3
            )
            // Each row names the wave that followed it, so the wave it graded
            // is one earlier. Only this cycle's three + sets count.
            let amrapSets: [WaveProgression.AMRAPResult] = rows.compactMap { row in
                guard row.decision == .wave, let next = row.programWeek, (1...3).contains(next),
                      let w = row.previousWeight, let r = row.previousReps else { return nil }
                return WaveProgression.AMRAPResult(waveIndex: next - 1, weight: w, reps: r)
            }
            let bump = WaveProgression.cycleBump(
                exerciseName: exercise.exerciseName, muscleGroup: exercise.muscleGroup, equipment: exercise.equipment
            )
            let v = WaveProgression.cycleVerdict(
                trainingMax: context.trainingMax, amrapSets: amrapSets, bump: bump, equipment: exercise.equipment
            )
            verdict = v
            nextTrainingMax = v.newTrainingMax
            _ = try await trainingMaxService.insert(
                userId: userId, exerciseId: exercise.exerciseId, value: v.newTrainingMax, source: v.source
            )
        }

        let target = WaveProgression.nextTarget(
            exerciseId: exercise.exerciseId,
            completedWaveIndex: context.waveIndex,
            trainingMax: context.trainingMax,
            nextTrainingMax: nextTrainingMax,
            amrap: amrap,
            verdict: verdict,
            equipment: exercise.equipment
        )
        try await progressionService.saveTarget(target, userId: userId, workoutDayId: workoutDayId, sessionId: sessionId)
        return target
    }
}
