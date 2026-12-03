import Foundation

/// Periodically saves the active workout state to disk for crash recovery.
/// If the app is killed or crashes during a workout, the state can be restored.
struct WorkoutAutoSave {
    private static let fileURL: URL = {
        let documentsDir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
        return documentsDir.appendingPathComponent("active_workout_state.json")
    }()

    // MARK: - Save

    /// Saves the current workout state to disk.
    static func save(_ state: SavedWorkoutState) {
        do {
            let data = try JSONEncoder().encode(state)
            try data.write(to: fileURL, options: .atomic)
        } catch {
            // Best-effort — don't crash the workout for a save failure
        }
    }

    // MARK: - Load

    /// Loads a previously saved workout state, if one exists.
    static func load() -> SavedWorkoutState? {
        do {
            let data = try Data(contentsOf: fileURL)
            return try JSONDecoder().decode(SavedWorkoutState.self, from: data)
        } catch {
            return nil
        }
    }

    // MARK: - Clear

    /// Removes the saved state (called on workout completion/abandonment).
    static func clear() {
        try? FileManager.default.removeItem(at: fileURL)
    }

    /// Returns true if there is a recoverable workout state on disk.
    static var hasRecoverableState: Bool {
        FileManager.default.fileExists(atPath: fileURL.path)
    }
}

/// The serializable snapshot of an active workout session.
struct SavedWorkoutState: Codable {
    let sessionId: UUID
    let workoutDayId: UUID?
    let templateName: String
    let dayName: String
    let startTime: Date
    /// The day the workout is logged for. Differs from `startTime` (the
    /// elapsed timer's start, reset at the first set) for a backdated
    /// workout. Optional so snapshots written before it existed still decode.
    let workoutDate: Date?
    let exercises: [SavedExerciseState]
    let savedAt: Date

    init(
        sessionId: UUID,
        workoutDayId: UUID? = nil,
        templateName: String,
        dayName: String,
        startTime: Date,
        workoutDate: Date? = nil,
        exercises: [SavedExerciseState]
    ) {
        self.sessionId = sessionId
        self.workoutDayId = workoutDayId
        self.templateName = templateName
        self.dayName = dayName
        self.startTime = startTime
        self.workoutDate = workoutDate
        self.exercises = exercises
        self.savedAt = Date()
    }
}

/// Serializable exercise state within a saved workout.
struct SavedExerciseState: Codable {
    let exerciseId: UUID
    let exerciseName: String
    let muscleGroup: String
    let equipment: String
    let trainingMode: TrainingMode
    let targetSets: Int
    let sortOrder: Int
    let sets: [SavedSetState]
    let originalExerciseId: UUID?
    let supersetGroup: Int?
    // Feed the completion-time calculateTarget, so a recovered workout logs the
    // same decision a normal one would. Optional so snapshots written before
    // these fields existed still decode.
    var setScheme: SetScheme?
    var repCap: Int?
    // Template-level config that no fetch can recover after a crash: history
    // and targets are re-read from the DB on resume, but rest, notes and the
    // added-weight toggle exist only on the day exercise / in the session.
    var restSeconds: Int?
    var notes: String?
    var useAddedWeight: Bool?
    // A wave lift's prescription comes from its TM + wave, not the DB target,
    // so the recovered entry must carry them or it would look autoregulated.
    var progressionRule: ProgressionRule?
    var waveContext: WaveContext?
}

/// Serializable set state.
struct SavedSetState: Codable {
    let setNumber: Int
    let setType: SetType
    let weight: Double
    let reps: Int
    let rpe: Double?
    let isCompleted: Bool
    let savedSetId: UUID?
    // The GOAL snapshot. Without it a recovered `SetEntry` falls back to its
    // pending values as the target, and completion then persists a target
    // the set trivially meets — polluting adherence for every set logged
    // after a resume.
    var targetWeight: Double?
    var targetReps: Int?
    var targetRPE: Double?
    /// The set's in-workout PR badge ("weight" / "reps") as it stood at the
    /// snapshot. Finalization writes it to `workout_sets.is_pr`; it's read
    /// from the final state because a later set can take the badge over.
    var prKind: String? = nil
}

extension PRType {
    var storageKey: String {
        switch self {
        case .weight: return "weight"
        case .reps: return "reps"
        }
    }

    init?(storageKey: String?) {
        switch storageKey {
        case "weight": self = .weight
        case "reps": self = .reps
        default: return nil
        }
    }
}
