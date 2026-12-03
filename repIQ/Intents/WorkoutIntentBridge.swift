import Foundation

/// Bridge between Live Activity / Siri intents and the running workout.
///
/// `LiveActivityIntent.perform()` runs in the host app's main process. It
/// can't reach into the main-app's heavy types (`ActiveWorkoutViewModel`,
/// `WorkoutCoordinator`) directly because the same intent file is also
/// compiled into the widget extension target, which doesn't have those
/// types. So the intent calls into this lightweight bridge instead, and
/// the main app registers handlers when a workout is active.
///
/// When no workout is active (or the app was force-quit and just
/// re-launched in response to an intent before the user has resumed the
/// session), the handlers are nil and the bridge throws
/// `WorkoutIntentError.noActiveWorkout`.
@MainActor
final class WorkoutIntentBridge {
    static let shared = WorkoutIntentBridge()
    private init() {}

    /// Commits the upcoming working set with whatever pending values are on
    /// the active VM's SetEntry.
    var logSetHandler: (() async throws -> Void)?

    /// Commits the upcoming working set with explicit values supplied by voice
    /// ("Hey Siri, log 225 for 8 RPE 7"). Distinct from `logSetHandler` so the
    /// Lock Screen LOG button keeps using the dialed-in steppers.
    var logSetWithValuesHandler: ((Double, Int, Double?) async throws -> Void)?

    /// Bumps the chosen field on the upcoming set up or down by one
    /// increment, then pushes a Live Activity update.
    var adjustSetHandler: ((SetField, AdjustDirection) async throws -> Void)?

    /// Cancels the running rest timer.
    var skipRestHandler: (() async throws -> Void)?

    /// Sets the upcoming working set's weight and/or reps to exact values
    /// (the Watch's Digital Crown) without logging it.
    var setValuesHandler: ((Double?, Int?) async throws -> Void)?

    /// The Watch app's controls that have no Lock Screen button: next
    /// exercise, finish, rate the set just logged, add rest. Kept here so
    /// every remote command reaches the workout the same way.
    var nextExerciseHandler: (() async throws -> Void)?
    var finishHandler: (() async throws -> Void)?
    var rateHandler: ((Double) async throws -> Void)?
    var addRestHandler: ((Int) async throws -> Void)?
    var undoHandler: (() async throws -> Void)?
    /// The Watch works on the phone's live set (warm-ups included), not only
    /// the next working set the Lock Screen steps through.
    var liveSetValuesHandler: ((Double?, Int?) async throws -> Void)?
    var logLiveSetHandler: ((Double?, Int?) async throws -> Void)?
    /// Set type by raw value: this file is also built into the widget, which
    /// doesn't have `SetType`.
    var addSetHandler: ((String) async throws -> Void)?

    func logSet() async throws {
        guard let handler = logSetHandler else {
            throw WorkoutIntentError.noActiveWorkout
        }
        try await handler()
    }

    func logSetWithValues(weight: Double, reps: Int, rpe: Double?) async throws {
        guard let handler = logSetWithValuesHandler else {
            throw WorkoutIntentError.noActiveWorkout
        }
        try await handler(weight, reps, rpe)
    }

    func adjustSet(field: SetField, direction: AdjustDirection) async throws {
        guard let handler = adjustSetHandler else {
            throw WorkoutIntentError.noActiveWorkout
        }
        try await handler(field, direction)
    }

    func setValues(weight: Double?, reps: Int?) async throws {
        guard let handler = setValuesHandler else {
            throw WorkoutIntentError.noActiveWorkout
        }
        try await handler(weight, reps)
    }

    func nextExercise() async throws {
        guard let handler = nextExerciseHandler else { throw WorkoutIntentError.noActiveWorkout }
        try await handler()
    }

    func finishWorkout() async throws {
        guard let handler = finishHandler else { throw WorkoutIntentError.noActiveWorkout }
        try await handler()
    }

    func rate(rpe: Double) async throws {
        guard let handler = rateHandler else { throw WorkoutIntentError.noActiveWorkout }
        try await handler(rpe)
    }

    func addRest(seconds: Int) async throws {
        guard let handler = addRestHandler else { throw WorkoutIntentError.noActiveWorkout }
        try await handler(seconds)
    }

    func setLiveSetValues(weight: Double?, reps: Int?) async throws {
        guard let handler = liveSetValuesHandler else { throw WorkoutIntentError.noActiveWorkout }
        try await handler(weight, reps)
    }

    func logLiveSet(weight: Double?, reps: Int?) async throws {
        guard let handler = logLiveSetHandler else { throw WorkoutIntentError.noActiveWorkout }
        try await handler(weight, reps)
    }

    func addSet(type: String) async throws {
        guard let handler = addSetHandler else { throw WorkoutIntentError.noActiveWorkout }
        try await handler(type)
    }

    func undoLast() async throws {
        guard let handler = undoHandler else { throw WorkoutIntentError.noActiveWorkout }
        try await handler()
    }

    func skipRest() async throws {
        guard let handler = skipRestHandler else {
            throw WorkoutIntentError.noActiveWorkout
        }
        try await handler()
    }
}

enum WorkoutIntentError: Error, CustomLocalizedStringResourceConvertible {
    case noActiveWorkout
    case noUpcomingSet
    case missingTarget

    var localizedStringResource: LocalizedStringResource {
        switch self {
        case .noActiveWorkout:
            return "Open repIQ to continue your workout."
        case .noUpcomingSet:
            return "No upcoming working set to log."
        case .missingTarget:
            return "Open repIQ to enter weight first."
        }
    }
}
