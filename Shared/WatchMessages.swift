import Foundation

/// What the iPhone tells the Watch about the running workout. The iPhone owns
/// the workout; the Watch only shows this and sends `WatchCommand`s back.
/// Compiled into both the app and the Watch app (`Shared/`).
struct WatchWorkoutState: Codable, Equatable, Sendable {
    /// The phone's live set — the first one not yet logged on the current
    /// exercise, as in its logger, so warm-ups come before working sets.
    enum SetKind: String, Codable, Sendable {
        case working
        /// Never prefilled (hard constraint): the lifter enters the values,
        /// helped by a suggested starting weight they can tap.
        case warmup
        case drop
        case failure
        /// Never prefilled, like a warm-up.
        case cooldown
        /// Nothing left to log on this exercise.
        case other

        /// Whether the set starts empty and the lifter fills it in.
        var startsBlank: Bool { self == .warmup || self == .cooldown }
    }

    var isActive: Bool
    var workoutName: String
    var exerciseName: String
    /// "Set 2 of 4".
    var setProgress: String
    var setKind: SetKind
    /// nil for a bodyweight lift.
    var weight: Double?
    var reps: Int
    var goalWeight: Double?
    var goalReps: Int
    var lastWeight: Double?
    var lastReps: Int?
    var weightUnit: String
    /// One step of the weight buttons and the Digital Crown.
    var weightStep: Double = 5
    var restEndDate: Date?
    var nextExerciseName: String?
    /// The repIQ session, so the Watch's Health workout can carry its id.
    var sessionId: UUID?
    /// The Watch records this workout for Apple Health (heart rate,
    /// calories) — on when saving to Health is, never for a backdated one.
    var recordsHealth: Bool = false
    /// Set on the last state of a workout: what the Watch does with the
    /// workout it recorded.
    var finish: Finish?
    /// A 5/3/1 "+" set: the target reps are the minimum, log what you get.
    var isAMRAP: Bool = false
    /// There's an exercise after this one; the Watch can move to it.
    var canGoNext: Bool = false
    /// The working set just logged is waiting for "how hard was that?".
    var awaitingRating: Bool = false
    /// The record the set just logged set, shown once (keyed by `id`).
    var pr: WatchPR?
    /// The last working weight on this lift, any day — offered as a
    /// starting point when the set has no weight yet. Never applied on its own.
    var lastUsedWeight: Double?
    /// Something to decide on the phone first (the welcome-back prompt).
    var notice: String?
    /// Working sets logged so far in the workout, for the Watch's summary.
    var setsLogged: Int = 0
    /// A starting point to offer (never applied on its own): a warm-up's ramp
    /// step, or the last weight used on a lift with no prescription.
    var suggestedWeight: Double?
    var suggestedReps: Int?
    /// A 5/3/1 lift whose training max hasn't been set: nothing on it can be
    /// logged until it is, and that's done on the phone.
    var needsTrainingMax: Bool = false
    /// The working set just logged can be taken back from the wrist.
    var canUndo: Bool = false
    /// How the set just logged went against its target, in a few words:
    /// "185 × 8 · hit target", "+2 reps", "2 reps short".
    var lastResult: String?

    enum Finish: String, Codable, Sendable {
        /// Finished on the phone: save it to Health.
        case save
        /// Abandoned: throw the recording away (the phone saves nothing either).
        case discard
    }

    struct WatchPR: Codable, Equatable, Sendable, Identifiable {
        var id: UUID
        /// "Weight PR" / "Rep PR".
        var title: String
        /// "180 lb × 8".
        var value: String
        /// "+5 lb" / "+2 reps".
        var delta: String?
    }

    static let inactive = WatchWorkoutState(
        isActive: false, workoutName: "", exerciseName: "", setProgress: "",
        setKind: .other, weight: nil, reps: 0, goalWeight: nil, goalReps: 0,
        lastWeight: nil, lastReps: nil, weightUnit: "lb", restEndDate: nil,
        nextExerciseName: nil
    )

    static func ended(sessionId: UUID, finish: Finish) -> WatchWorkoutState {
        var state = inactive
        state.sessionId = sessionId
        state.finish = finish
        return state
    }
}

/// What the Watch asks the iPhone to do. Each maps to one action the Lock
/// Screen buttons already perform (`WorkoutIntentBridge`).
enum WatchCommand: String, Codable, Sendable {
    case logSet
    case weightUp
    case weightDown
    case repsUp
    case repsDown
    case skipRest
    /// Sets the upcoming set to the `weight` / `reps` in the message — what
    /// the Digital Crown dialed in. Also accepted with `logSet`, so a value
    /// still on its way is logged as shown.
    case setValues
    /// Moves the phone to the next exercise.
    case nextExercise
    /// Finishes the workout (the Watch asks first).
    case finishWorkout
    /// Rates the set just logged; the value is in `rpe`.
    case rate
    /// Adds 30 seconds to the running rest.
    case addRest
    /// Takes back the working set just logged; it becomes the live set again.
    case undoLast
    /// Adds a set to the current exercise; the kind is in `setType`
    /// (`warmup`, `working`, `drop`, `failure`, `cooldown`).
    case addSet
    /// Asks the phone for its programs and the up-next day (`catalog` reply).
    case listWorkouts
    /// Starts the workout day in `dayId` of `templateId` on the phone.
    case startWorkout
}

/// Keys of the WatchConnectivity dictionaries.
enum WatchMessageKey {
    static let state = "state"
    static let command = "command"
    static let error = "error"
    static let weight = "weight"
    static let reps = "reps"
    static let rpe = "rpe"
    static let setType = "setType"
    static let templateId = "templateId"
    static let dayId = "dayId"
    static let catalog = "catalog"
    /// Watch → phone: the Watch is recording this session for Health, so the
    /// phone must not save a second copy.
    static let recording = "recording"
}

/// The programs the Watch can start a workout from, with the day the phone
/// would suggest next. Days are in program order.
struct WatchCatalog: Codable, Equatable, Sendable {
    struct Program: Codable, Equatable, Sendable, Identifiable {
        var id: UUID
        var name: String
        var days: [Day]
    }
    struct Day: Codable, Equatable, Sendable, Identifiable {
        var id: UUID
        var name: String
        /// "Barbell row, Lat pulldown +3 more".
        var summary: String
    }
    var programs: [Program]
    var upNextProgramId: UUID?
    var upNextDayId: UUID?

    func encoded() -> Data? { try? JSONEncoder().encode(self) }
    static func decode(_ value: Any?) -> WatchCatalog? {
        guard let data = value as? Data else { return nil }
        return try? JSONDecoder().decode(WatchCatalog.self, from: data)
    }
}

extension WatchWorkoutState {
    func encoded() -> Data? { try? JSONEncoder().encode(self) }

    static func decode(_ value: Any?) -> WatchWorkoutState? {
        guard let data = value as? Data else { return nil }
        return try? JSONDecoder().decode(WatchWorkoutState.self, from: data)
    }
}
