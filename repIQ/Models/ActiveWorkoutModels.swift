import Foundation

/// The type of personal record achieved on a set.
enum PRType: Equatable {
    case weight    // Heaviest weight ever lifted on this exercise
    case reps      // Most reps ever at this weight

    var label: String {
        switch self {
        case .weight: return "Weight PR"
        case .reps: return "Rep PR"
        }
    }

    var icon: String {
        switch self {
        case .weight: return "trophy.fill"
        case .reps: return "flame.fill"
        }
    }
}

/// What inline PR detection compares each logged set against. Kept separate
/// from `PersonalRecord` because the rep PR here is "most reps at this exact
/// weight", whereas `personal_records.reps` is most reps at any weight (one
/// row per type, so it cannot hold a per-weight best).
struct PRBaseline: Codable {
    struct Mark: Codable {
        var weight: Double
        var reps: Int
        var achievedAt: Date
    }

    var heaviest: Mark?
    var bestRepsAtWeight: [Double: Mark]

    static let empty = PRBaseline(heaviest: nil, bestRepsAtWeight: [:])
}

/// Data for the PR celebration popup shown after completing a PR set.
struct PRCelebration: Identifiable, Equatable {
    static func == (lhs: PRCelebration, rhs: PRCelebration) -> Bool { lhs.id == rhs.id }
    let id = UUID()
    let exerciseName: String
    let prType: PRType
    let newValue: String       // e.g. "230 lbs × 10"
    let previousValue: String  // e.g. "225 lbs × 10"
    let previousDate: Date?    // when the old PR was set
    let delta: String?         // e.g. "+10 lbs" or "+2 reps"
    let percentImprovement: Double? // e.g. 4.4 for 4.4%
    let estimated1RM: Double?  // Epley formula est. 1RM (weight PRs only)
    /// The day the new PR is logged for — "N days ago" counts to this, so a
    /// backdated workout doesn't measure from today.
    var asOf: Date = Date()
}

/// Represents a single set row in the active workout UI.
/// Mutable local state — once completed, maps to a WorkoutSet in Supabase.
struct SetEntry: Identifiable {
    let id: UUID
    var setNumber: Int
    var setType: SetType
    var weight: Double
    var reps: Int
    var rpe: Double?
    var isCompleted: Bool
    var savedSetId: UUID? // non-nil once persisted to workout_sets
    var isSaving: Bool // loading state on checkmark tap
    var prType: PRType? // non-nil if this set beat a personal record
    var notes: String? // optional set-level note

    /// Snapshot of the suggested target at workout start (from `perSetTarget`).
    /// Immutable — `weight`/`reps`/`rpe` may diverge as the user adjusts via
    /// the in-app inputs or the Live Activity steppers, but these stay put so
    /// we can show "Goal" alongside the pending values.
    let targetWeight: Double
    let targetReps: Int
    let targetRPE: Double?

    var isPR: Bool { prType != nil }

    init(
        setNumber: Int,
        setType: SetType = .working,
        weight: Double = 0,
        reps: Int = 0,
        rpe: Double? = nil,
        targetWeight: Double? = nil,
        targetReps: Int? = nil,
        targetRPE: Double? = nil
    ) {
        self.id = UUID()
        self.setNumber = setNumber
        self.setType = setType
        self.weight = weight
        self.reps = reps
        self.rpe = rpe
        self.isCompleted = false
        self.savedSetId = nil
        self.isSaving = false
        self.prType = nil
        self.notes = nil
        // If a target wasn't explicitly snapshotted, fall back to the
        // initial pending values — so existing call sites (warmup sets,
        // user-added sets, recovery from autosave) don't lose target data.
        self.targetWeight = targetWeight ?? weight
        self.targetReps = targetReps ?? reps
        self.targetRPE = targetRPE ?? rpe
    }
}

/// What a 5/3/1 lift is running this session. Lives on the entry (and in the
/// crash-recovery snapshot) because the prescription is derived from it, not
/// from `progression_log`.
struct WaveContext: Codable, Sendable {
    var trainingMax: Double
    var waveIndex: Int
    /// A cycle-end verdict that departed from the book and hasn't been
    /// answered yet — the banner offers the book's alternative.
    var pendingReview: PendingTrainingMaxReview?
    /// This session only: a lift eased back in after time off (already in its
    /// 5s week, so a restart would change nothing) runs its percentages off
    /// 90% of the TM. Never saved as a TM; the cycle carries on from the real
    /// one. Optional so contexts saved before it existed still decode.
    var sessionLoadFactor: Double?
    /// The lift's cycle was just restarted program-wide (`CycleRestart`) and
    /// hasn't been trained since. The time-off prompt leaves it alone: it's
    /// already at the 5s week, and its TM was already cut if that was chosen.
    var restartedCycle: Bool?
    /// Set when the cycle was restarted mid-workout after this lift's sets
    /// were logged: the TM the restart chose. Today's sets stand; the
    /// finalization writes "5s week next" from this TM instead of advancing
    /// the wave or running a cycle-end verdict.
    var restartTrainingMax: Double?

    var wave: WaveProgression.Wave { WaveProgression.wave(at: waveIndex) }
    /// What today's sets are taken from.
    var prescribingMax: Double { trainingMax * (sessionLoadFactor ?? 1) }
}

struct PendingTrainingMaxReview: Codable, Sendable {
    let source: TrainingMax.Source
    let previousTrainingMax: Double
    /// What the book would have done: the previous TM plus the standard bump.
    let bookAlternative: Double
    let reasoning: String
}

/// Represents one exercise in the active workout with its mutable sets.
struct ExerciseLogEntry: Identifiable {
    let id: UUID // matches WorkoutDayExercise.id
    var exerciseId: UUID
    var exerciseName: String
    var muscleGroup: String
    var equipment: String
    let trainingMode: TrainingMode
    var setScheme: SetScheme = .ramped
    var progressionRule: ProgressionRule = .autoregulated
    var waveContext: WaveContext?
    /// A 5/3/1 lift with no training max yet: sets stay empty and the logger
    /// asks for one before anything can be logged.
    var needsTrainingMax: Bool { progressionRule == .wave531 && waveContext == nil }
    let targetSets: Int
    /// Whether this session's working sets were prescribed rather than left
    /// for the lifter to pick: an engine target, a wave, or a seeded start
    /// (BBB at 50% of TM). Drives the Target card and the log-button hint.
    var hasPrescription: Bool {
        progressionTarget != nil || waveContext != nil
            || sets.contains(where: { $0.setType == .working && $0.targetReps > 0 })
    }
    let restSeconds: Int
    let sortOrder: Int
    var sets: [SetEntry]
    var previousSets: [[WorkoutSet]] // last session's sets for reference
    var progressionTarget: ProgressionTarget? // progression target for this exercise
    var originalExerciseId: UUID? // non-nil if this exercise was substituted
    var isSubstituted: Bool { originalExerciseId != nil }
    var repCap: Int? // optional rep cap from template exercise config
    var notes: String? // template-level coaching cue, shown above the set controls

    /// Whether this bodyweight exercise has been toggled to track added weight (dip belt, vest, etc.)
    var useAddedWeight: Bool = false

    /// True when equipment is bodyweight and user hasn't opted into added weight tracking.
    /// Case-insensitive and whitespace-tolerant to handle database inconsistencies.
    var isBodyweightOnly: Bool {
        let normalized = equipment.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return (normalized == "bodyweight" || normalized == "body_weight" || normalized == "body-weight") && !useAddedWeight
    }

    /// The effective rep range for this exercise, taking into account the training
    /// mode's default range and any optional rep cap.
    var effectiveRepRange: ClosedRange<Int> {
        let modeRange = trainingMode.repRange
        let lower = modeRange.lowerBound
        let upper = max(repCap ?? modeRange.upperBound, lower)
        return lower...upper
    }

    /// Human-readable rep range label (e.g. "10-15" or "10").
    var repRangeDisplay: String {
        let r = effectiveRepRange
        return r.lowerBound == r.upperBound ? "\(r.lowerBound)" : "\(r.lowerBound)-\(r.upperBound)"
    }

    /// The superset group index, if this exercise is part of a superset.
    var supersetGroup: Int?

    var completedSetCount: Int {
        sets.filter(\.isCompleted).count
    }

    /// Number of working sets that have been completed.
    var completedWorkingSetCount: Int {
        sets.filter { $0.isCompleted && $0.setType == .working }.count
    }

    var isAllSetsCompleted: Bool {
        completedSetCount >= targetSets
    }

    /// True when all target working sets are done.
    var isAllWorkingSetsCompleted: Bool {
        completedWorkingSetCount >= targetSets
    }

    var totalVolume: Double {
        sets.filter(\.isCompleted).reduce(0) { $0 + ($1.weight * Double($1.reps)) }
    }
}

/// Post-workout summary data.
struct WorkoutSummaryData: Identifiable {
    var id: Int { duration.hashValue ^ totalSets.hashValue }
    let duration: Int // seconds
    let totalSets: Int
    let totalVolume: Double
    let exerciseSummaries: [ExerciseSummary]
    let newPRs: [PRSummary]
    let progressionDecisions: [ProgressionSummary]

    // Gamification
    var iqPointsEarned: Int = 0
    var newBadges: [Badge] = []
    /// Goals that just transitioned from active → completed because of this
    /// workout. Surfaced as a celebration card on the summary screen.
    var completedGoals: [Goal] = []

    // Performance grade
    var performanceGrade: SessionPerformanceGrade?
    var exercisePerformanceGrades: [ExercisePerformanceGrade] = []
    var baselineHypertrophyCount: Int = 0
    var baselineStrengthCount: Int = 0
    /// The finish was saved but the server hasn't run PRs and next targets
    /// yet (no signal) — they arrive with the next sync, not on this screen.
    var progressionPending = false

    // Context for sharing
    var workoutName: String = ""
    var dayName: String = ""
    var workoutDate: Date = Date()

    init(
        duration: Int,
        totalSets: Int,
        totalVolume: Double,
        exerciseSummaries: [ExerciseSummary],
        newPRs: [PRSummary] = [],
        progressionDecisions: [ProgressionSummary] = [],
        iqPointsEarned: Int = 0,
        newBadges: [Badge] = []
    ) {
        self.duration = duration
        self.totalSets = totalSets
        self.totalVolume = totalVolume
        self.exerciseSummaries = exerciseSummaries
        self.newPRs = newPRs
        self.progressionDecisions = progressionDecisions
        self.iqPointsEarned = iqPointsEarned
        self.newBadges = newBadges
    }

    struct ExerciseSummary: Identifiable {
        let id: UUID // exerciseId
        let name: String
        let muscleGroup: String
        let trainingMode: TrainingMode
        let setsCompleted: Int
        let totalVolume: Double
        let topWeight: Double
        let topReps: Int
    }
}

/// A PR achieved during a workout session.
struct PRSummary: Identifiable {
    let id = UUID()
    let exerciseName: String
    let recordType: RecordType
    let value: Double
    let previousValue: Double?
}

/// A progression decision for the next session.
struct ProgressionSummary: Identifiable {
    let id = UUID()
    let exerciseName: String
    let decision: ProgressionDecision
    let targetWeight: Double
    let targetReps: String // "10-12"
    let reasoning: String
}
