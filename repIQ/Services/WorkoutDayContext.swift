import Foundation

/// Everything a workout day needs from the server to prescribe a session:
/// last session's sets, the stored targets, 5/3/1 training maxes and waves,
/// and the PR marks inline detection compares against. Fetched together so it
/// can be cached as one unit and a workout can start without signal.
struct WorkoutDayContext: Codable {
    var previousSets: [UUID: [WorkoutSet]] = [:]
    var targets: [UUID: ProgressionTarget] = [:]
    var trainingMaxes: [UUID: TrainingMax] = [:]
    var trainingMaxEstimates: [UUID: TrainingMaxService.OneRepMaxEstimate] = [:]
    var waveContexts: [UUID: WaveContext] = [:]
    var prBaselines: [UUID: PRBaseline] = [:]
    var fetchedAt = Date()
    /// False when a read that shapes the prescription (targets, training
    /// maxes) failed — e.g. signal dropped mid-load. Such a context is still
    /// used for this session, but never cached over a complete one.
    var isComplete = true
    /// Weights in a cached context are in the unit they were fetched in. A
    /// unit switch converts the server copy, not this one, so a context from
    /// before a switch is discarded rather than prescribing 100 "kg" that
    /// were pounds.
    var weightUnit: WeightUnit? = .current
    /// This day's recent completed sessions, newest first, for `TimeAway`.
    /// Optional so contexts cached before it existed still decode.
    var recentSessionDates: [Date]?

    static let empty = WorkoutDayContext()
}

struct WorkoutDayContextLoader {
    private let workoutService = WorkoutService()
    private let progressionService = ProgressionService()
    private let trainingMaxService = TrainingMaxService()

    /// Throws when the core history can't be read, so callers can tell
    /// "offline" from "this day has no history". The secondary reads (TMs,
    /// estimates, PR marks) stay best-effort as they were in `startWorkout`.
    func load(userId: UUID, day: WorkoutDay) async throws -> WorkoutDayContext {
        let dayExercises = day.exercises ?? []
        let exerciseIds = dayExercises.map(\.exerciseId)
        var context = WorkoutDayContext()

        // Scoped by workout day so the same exercise on different days
        // (e.g. bench on Push A vs Push B) gets independent histories.
        async let previousTask = workoutService.fetchPreviousSetsForExercises(
            exerciseIds: exerciseIds, userId: userId, workoutDayId: day.id
        )
        async let targetsTask = progressionService.fetchLatestTargets(
            userId: userId, exerciseIds: exerciseIds, workoutDayId: day.id
        )
        async let datesTask = workoutService.fetchRecentSessionDates(userId: userId, workoutDayId: day.id)
        context.previousSets = try await previousTask
        context.recentSessionDates = try? await datesTask
        if let targets = try? await targetsTask {
            context.targets = targets
        } else {
            context.isComplete = false
        }

        // 5/3/1 lifts prescribe from a training max, not the stored target.
        // TMs are loaded for every lift on the day: a supplemental lift with
        // no history (BBB's 5×10) seeds from 50% of its TM.
        let waveExerciseIds = dayExercises.filter { $0.progressionRule == .wave531 }.map(\.exerciseId)
        if let trainingMaxes = try? await trainingMaxService.fetchLatest(userId: userId, exerciseIds: exerciseIds) {
            context.trainingMaxes = trainingMaxes
        } else {
            context.isComplete = false
        }
        // BBB's opposite lift can come before its own main day (press day
        // carries bench), so a barbell lift on a 5/3/1 day with no TM and no
        // history estimates one the same way the TM card does.
        let bbbCandidateIds = waveExerciseIds.isEmpty ? [] : dayExercises.filter {
            $0.progressionRule == .autoregulated && $0.trainingMode == .hypertrophy
                && $0.exercise?.equipment == "barbell"
                && (context.previousSets[$0.exerciseId] ?? []).isEmpty && context.targets[$0.exerciseId] == nil
        }.map(\.exerciseId)
        for exerciseId in Set(waveExerciseIds + bbbCandidateIds) where context.trainingMaxes[exerciseId] == nil {
            if let estimate = try? await trainingMaxService.estimateOneRepMax(userId: userId, exerciseId: exerciseId) {
                context.trainingMaxEstimates[exerciseId] = estimate
            }
        }
        for dayExercise in dayExercises where dayExercise.progressionRule == .wave531 {
            guard let tm = context.trainingMaxes[dayExercise.exerciseId] else { continue }
            context.waveContexts[dayExercise.exerciseId] = await waveContext(
                for: dayExercise, trainingMax: tm, latestTarget: context.targets[dayExercise.exerciseId], userId: userId
            )
        }

        for exerciseId in exerciseIds {
            if let baseline = try? await progressionService.fetchPRBaseline(userId: userId, exerciseId: exerciseId) {
                context.prBaselines[exerciseId] = baseline
            }
        }
        return context
    }

    /// Fetches, then caches. For warming the cache before a workout.
    func refresh(userId: UUID, day: WorkoutDay) async throws {
        let context = try await load(userId: userId, day: day)
        guard context.isComplete else { return }
        OfflineCache.saveDayContext(context, userId: userId, dayId: day.id)
    }

    /// Where this lift is in its cycle. The last row it wrote names the wave
    /// to run next (`programWeek`); a lift switched to 5/3/1 mid-history has an
    /// autoregulated row there and starts at the 5s week. A cycle-end verdict
    /// that departed from the book is surfaced for review until a session has
    /// been completed on it — a `.wave` row is only ever written afterwards.
    private func waveContext(
        for dayExercise: WorkoutDayExercise,
        trainingMax: TrainingMax,
        latestTarget: ProgressionTarget?,
        userId: UUID
    ) async -> WaveContext {
        let waveIndex = latestTarget?.programWeek ?? 0

        var review: PendingTrainingMaxReview?
        if trainingMax.source.deviatesFromBook,
           let latestTarget, latestTarget.decision != .wave, latestTarget.programWeek == 0 {
            let history = (try? await trainingMaxService.fetchHistory(userId: userId, exerciseId: dayExercise.exerciseId)) ?? []
            if let previous = history.dropLast().last {
                let bump = WaveProgression.cycleBump(
                    exerciseName: dayExercise.exercise?.name ?? "",
                    muscleGroup: dayExercise.exercise?.muscleGroup ?? "",
                    equipment: dayExercise.exercise?.equipment ?? ""
                )
                review = PendingTrainingMaxReview(
                    source: trainingMax.source,
                    previousTrainingMax: previous.value,
                    bookAlternative: previous.value + bump,
                    reasoning: latestTarget.reasoning
                )
            }
        }
        let restarted = latestTarget.map { CycleRestart.isRestart(decision: $0.decision, programWeek: $0.programWeek) } ?? false
        return WaveContext(
            trainingMax: trainingMax.value, waveIndex: waveIndex, pendingReview: review,
            restartedCycle: restarted ? true : nil
        )
    }
}

/// On-device copies of what starting a workout reads from the server, kept
/// per user so a shared phone never shows one account another's program.
/// Application Support rather than Caches: iOS may purge Caches under storage
/// pressure, and that would quietly break the next offline start.
enum OfflineCache {
    static func saveTemplates(_ templates: [Template], userId: UUID) {
        write(templates, to: url("templates.json", userId: userId))
    }

    static func loadTemplates(userId: UUID) -> [Template]? {
        read([Template].self, from: url("templates.json", userId: userId))
    }

    static func saveDayContext(_ context: WorkoutDayContext, userId: UUID, dayId: UUID) {
        write(context, to: url("day-\(dayId.uuidString).json", userId: userId))
    }

    static func loadDayContext(userId: UUID, dayId: UUID) -> WorkoutDayContext? {
        guard let context = read(WorkoutDayContext.self, from: url("day-\(dayId.uuidString).json", userId: userId)),
              (context.weightUnit ?? .lbs) == .current else { return nil }
        return context
    }

    private static func url(_ name: String, userId: UUID) -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let directory = base.appendingPathComponent("offline/\(userId.uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory.appendingPathComponent(name)
    }

    private static func write<T: Encodable>(_ value: T, to url: URL) {
        guard let data = try? JSONEncoder().encode(value) else { return }
        try? data.write(to: url, options: .atomic)
    }

    private static func read<T: Decodable>(_ type: T.Type, from url: URL) -> T? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }
}
