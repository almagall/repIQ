import Foundation
import HealthKit
import Supabase

/// Apple Health: finished workouts written as Strength Training, and body
/// weight read into the profile. Both are opt-in from Settings → Apple Health
/// and off until the lifter turns them on.
///
/// - Workouts are saved from the moment the switch is on; earlier ones are
///   not back-filled. Each carries the repIQ session id in
///   `HKMetadataKeyExternalUUID`, so a workout can't be saved twice and can be
///   found again to move when its date is edited in History. Heart rate and
///   calories aren't recorded — the phone can't measure them; they arrive with
///   the Watch app.
/// - Health data never leaves the phone except body weight, which is written to
///   the profile (the Rep Sheet's relative strength reads it).
final class HealthKitService {
    static let shared = HealthKitService()

    private let store = HKHealthStore()

    enum Keys {
        static let saveWorkouts = "healthSaveWorkouts"
        static let readBodyWeight = "healthReadBodyWeight"
        /// The date of the last Health body-weight sample applied to the
        /// profile — only a newer one replaces it.
        static let lastBodyWeightSample = "healthLastBodyWeightSample"
    }

    var isAvailable: Bool { HKHealthStore.isHealthDataAvailable() }

    var savesWorkouts: Bool {
        get { UserDefaults.standard.bool(forKey: Keys.saveWorkouts) }
        set { UserDefaults.standard.set(newValue, forKey: Keys.saveWorkouts) }
    }

    var readsBodyWeight: Bool {
        get { UserDefaults.standard.bool(forKey: Keys.readBodyWeight) }
        set { UserDefaults.standard.set(newValue, forKey: Keys.readBodyWeight) }
    }

    private var workoutType: HKWorkoutType { HKObjectType.workoutType() }
    private var bodyMassType: HKQuantityType { HKQuantityType(.bodyMass) }

    // MARK: - Permission

    /// Asks to save workouts. Returns whether saving is allowed — iOS reports
    /// write permission (never read permission) back to the app.
    func requestWorkoutAccess() async -> Bool {
        guard isAvailable else { return false }
        // Reading workouts lets a retry find one already saved.
        try? await store.requestAuthorization(toShare: [workoutType], read: [workoutType])
        return store.authorizationStatus(for: workoutType) == .sharingAuthorized
    }

    /// Asks to read body weight. iOS never says whether reading was allowed;
    /// a denied read just returns no samples.
    func requestBodyWeightAccess() async {
        guard isAvailable else { return }
        try? await store.requestAuthorization(toShare: [], read: [bodyMassType])
    }

    // MARK: - Workouts

    /// Saves a finished repIQ workout, unless saving is off or this session
    /// is already in Health. Runs on the phone with no network needed.
    func saveWorkout(sessionId: UUID, start: Date, end: Date) async {
        guard savesWorkouts, isAvailable,
              store.authorizationStatus(for: workoutType) == .sharingAuthorized,
              end > start else { return }
        // The Watch recorded this one, with heart rate and calories, and
        // saves it itself.
        if WatchSyncService.shared.isWatchRecording(sessionId) { return }
        if await savedWorkoutExists(sessionId) { return }

        let configuration = HKWorkoutConfiguration()
        configuration.activityType = .traditionalStrengthTraining
        configuration.locationType = .indoor
        let builder = HKWorkoutBuilder(healthStore: store, configuration: configuration, device: .local())
        do {
            try await builder.beginCollection(at: start)
            try await builder.addMetadata([
                HKMetadataKeyExternalUUID: sessionId.uuidString,
                HKMetadataKeyIndoorWorkout: true,
            ])
            try await builder.endCollection(at: end)
            _ = try await builder.finishWorkout()
        } catch {
            // Health is a copy; the workout itself is safe in repIQ.
            builder.discardWorkout()
        }
    }

    /// Opens the Watch app into a workout session, so it records heart rate
    /// and calories (and stays on with the wrist down) for this workout.
    func launchWatchWorkout() {
        guard savesWorkouts, isAvailable,
              store.authorizationStatus(for: workoutType) == .sharingAuthorized,
              WatchSyncService.shared.canRecordOnWatch else { return }
        let configuration = HKWorkoutConfiguration()
        configuration.activityType = .traditionalStrengthTraining
        configuration.locationType = .indoor
        store.startWatchApp(with: configuration) { _, _ in }
    }

    /// A workout's date was edited in History: Health samples can't be
    /// edited, so the saved one is removed and saved again at the new time.
    /// Nothing happens for a workout that was never saved to Health.
    func moveWorkout(sessionId: UUID, start: Date, end: Date) async {
        guard savesWorkouts, isAvailable,
              store.authorizationStatus(for: workoutType) == .sharingAuthorized else { return }
        let predicate = HKQuery.predicateForObjects(
            withMetadataKey: HKMetadataKeyExternalUUID, allowedValues: [sessionId.uuidString]
        )
        guard let removed = try? await store.deleteObjects(of: workoutType, predicate: predicate), removed > 0 else { return }
        await saveWorkout(sessionId: sessionId, start: start, end: end)
    }

    private func savedWorkoutExists(_ sessionId: UUID) async -> Bool {
        let predicate = HKQuery.predicateForObjects(
            withMetadataKey: HKMetadataKeyExternalUUID, allowedValues: [sessionId.uuidString]
        )
        let query = HKSampleQueryDescriptor(predicates: [.workout(predicate)], sortDescriptors: [], limit: 1)
        let found = (try? await query.result(for: store)) ?? []
        return !found.isEmpty
    }

    // MARK: - Body weight

    struct BodyWeightReading: Equatable {
        let kilograms: Double
        let date: Date
    }

    func latestBodyWeight() async -> BodyWeightReading? {
        guard isAvailable else { return nil }
        let query = HKSampleQueryDescriptor(
            predicates: [.quantitySample(type: bodyMassType)],
            sortDescriptors: [SortDescriptor(\.endDate, order: .reverse)],
            limit: 1
        )
        guard let sample = (try? await query.result(for: store))?.first else { return nil }
        return BodyWeightReading(
            kilograms: sample.quantity.doubleValue(for: .gramUnit(with: .kilo)),
            date: sample.endDate
        )
    }

    /// Copies the newest Health body weight into the profile when the switch
    /// is on and the reading is newer than the last one applied. Returns the
    /// value written, if any.
    @discardableResult
    func syncBodyWeightIfEnabled(currentKilograms: Double? = nil) async -> Double? {
        guard readsBodyWeight, let userId = supabase.auth.currentUser?.id,
              let reading = await latestBodyWeight() else { return nil }
        let lastApplied = UserDefaults.standard.object(forKey: Keys.lastBodyWeightSample) as? Date
        guard BodyWeightSync.shouldApply(reading, lastApplied: lastApplied, current: currentKilograms) else { return nil }
        do {
            try await ProfileService().updateBodyWeight(userId: userId, kilograms: reading.kilograms)
            UserDefaults.standard.set(reading.date, forKey: Keys.lastBodyWeightSample)
            return reading.kilograms
        } catch {
            // Tried again next time the app comes to the front.
            return nil
        }
    }
}

/// When a Health body-weight reading replaces the profile's: only a reading
/// newer than the last one applied (so typing a weight by hand isn't undone
/// by an old scale reading), and only when it actually differs.
enum BodyWeightSync {
    static func shouldApply(
        _ reading: HealthKitService.BodyWeightReading, lastApplied: Date?, current: Double?
    ) -> Bool {
        guard reading.kilograms > 0 else { return false }
        if let lastApplied, reading.date <= lastApplied { return false }
        if let current, abs(current - reading.kilograms) < 0.05 { return false }
        return true
    }
}
