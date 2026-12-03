import Foundation
import HealthKit
import Observation

/// Records the workout on the Watch: an `HKWorkoutSession` with a live
/// builder, which measures heart rate and calories and keeps the app running
/// with the wrist down. The phone decides when it ends and whether it's kept
/// (`WatchWorkoutState.finish`); the saved workout carries the repIQ session
/// id in `HKMetadataKeyExternalUUID`, like the phone's own saves.
@Observable
final class WorkoutRecorder: NSObject {
    enum Status { case idle, starting, recording, ending }

    private(set) var status: Status = .idle
    private(set) var heartRate: Double?
    private(set) var activeCalories: Double = 0
    /// The session this recording belongs to, once the phone has said.
    private(set) var sessionId: UUID?
    private var startDate: Date?

    /// What the Watch measured, for its end-of-workout summary.
    struct Summary {
        let duration: TimeInterval
        let averageHeartRate: Double?
        let activeCalories: Double?
    }

    private let store = HKHealthStore()
    private var session: HKWorkoutSession?
    private var builder: HKLiveWorkoutBuilder?

    var isRecording: Bool { status == .starting || status == .recording }

    private var shareTypes: Set<HKSampleType> {
        [HKObjectType.workoutType(), HKQuantityType(.activeEnergyBurned), HKQuantityType(.heartRate)]
    }

    private var readTypes: Set<HKObjectType> {
        [HKQuantityType(.heartRate), HKQuantityType(.activeEnergyBurned), HKObjectType.workoutType()]
    }

    /// Starts recording (when the phone launched the app for a workout, or
    /// the Watch app was opened during one). Does nothing if already running.
    func start(sessionId: UUID?) async {
        if let sessionId { tag(sessionId) }
        guard status == .idle, HKHealthStore.isHealthDataAvailable() else { return }
        status = .starting
        try? await store.requestAuthorization(toShare: shareTypes, read: readTypes)
        guard store.authorizationStatus(for: HKObjectType.workoutType()) == .sharingAuthorized else {
            status = .idle
            return
        }

        let configuration = HKWorkoutConfiguration()
        configuration.activityType = .traditionalStrengthTraining
        configuration.locationType = .indoor
        do {
            let session = try HKWorkoutSession(healthStore: store, configuration: configuration)
            let builder = session.associatedWorkoutBuilder()
            builder.dataSource = HKLiveWorkoutDataSource(healthStore: store, workoutConfiguration: configuration)
            session.delegate = self
            builder.delegate = self
            self.session = session
            self.builder = builder
            // Ended (or reset) while permission was being asked.
            guard status == .starting else { return }
            let start = Date()
            startDate = start
            session.startActivity(with: start)
            try await builder.beginCollection(at: start)
            if let sessionId = self.sessionId { await addSessionMetadata(sessionId) }
            status = .recording
        } catch {
            reset()
        }
    }

    /// The phone's session id arrives with its first state, which may be
    /// after the session started.
    func tag(_ sessionId: UUID) {
        guard self.sessionId != sessionId else { return }
        self.sessionId = sessionId
        if status == .recording { Task { await addSessionMetadata(sessionId) } }
    }

    private func addSessionMetadata(_ sessionId: UUID) async {
        try? await builder?.addMetadata([
            HKMetadataKeyExternalUUID: sessionId.uuidString,
            HKMetadataKeyIndoorWorkout: true,
        ])
    }

    /// Ends the recording; `save` keeps it in Health, otherwise it's thrown
    /// away. Returns what was measured, when something was recording.
    @discardableResult
    func end(save: Bool) async -> Summary? {
        guard let session, let builder, status == .recording else {
            // A recording still starting is left alone: tearing it down here
            // let the next update start a second one beside it.
            if status != .starting { reset() }
            return nil
        }
        status = .ending
        let summary = Summary(
            duration: Date().timeIntervalSince(startDate ?? Date()),
            averageHeartRate: builder.statistics(for: HKQuantityType(.heartRate))?
                .averageQuantity()?.doubleValue(for: .count().unitDivided(by: .minute())),
            activeCalories: builder.statistics(for: HKQuantityType(.activeEnergyBurned))?
                .sumQuantity()?.doubleValue(for: .kilocalorie())
        )
        session.stopActivity(with: .now)
        session.end()
        do {
            try await builder.endCollection(at: .now)
            if save, sessionId != nil {
                _ = try await builder.finishWorkout()
            } else {
                // A recording that never learned its repIQ session couldn't be
                // matched to a workout; dropping it beats a stray entry.
                builder.discardWorkout()
            }
        } catch {
            builder.discardWorkout()
        }
        reset()
        return summary
    }

    private func reset() {
        session = nil
        builder = nil
        sessionId = nil
        startDate = nil
        heartRate = nil
        activeCalories = 0
        status = .idle
    }
}

extension WorkoutRecorder: HKWorkoutSessionDelegate {
    nonisolated func workoutSession(_ workoutSession: HKWorkoutSession, didChangeTo toState: HKWorkoutSessionState, from fromState: HKWorkoutSessionState, date: Date) {}

    nonisolated func workoutSession(_ workoutSession: HKWorkoutSession, didFailWithError error: Error) {
        nonisolated(unsafe) let failed = workoutSession
        Task { @MainActor in
            // Only if it's still the current one, not a newer recording.
            if failed === self.session { self.reset() }
        }
    }
}

extension WorkoutRecorder: HKLiveWorkoutBuilderDelegate {
    nonisolated func workoutBuilderDidCollectEvent(_ workoutBuilder: HKLiveWorkoutBuilder) {}

    nonisolated func workoutBuilder(_ workoutBuilder: HKLiveWorkoutBuilder, didCollectDataOf collectedTypes: Set<HKSampleType>) {
        let bpm = workoutBuilder.statistics(for: HKQuantityType(.heartRate))?
            .mostRecentQuantity()?.doubleValue(for: .count().unitDivided(by: .minute()))
        let kcal = workoutBuilder.statistics(for: HKQuantityType(.activeEnergyBurned))?
            .sumQuantity()?.doubleValue(for: .kilocalorie())
        Task { @MainActor in
            if let bpm { self.heartRate = bpm }
            if let kcal { self.activeCalories = kcal }
        }
    }
}
