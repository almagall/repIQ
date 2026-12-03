import Foundation
import WatchConnectivity

/// The iPhone's side of the Watch app. Sends the running workout's state to
/// the Watch and runs the Watch's commands through `WorkoutIntentBridge`, the
/// same path as the Lock Screen buttons — so a set logged from the wrist goes
/// through `completeSet` (outbox, PR check, rest timer, autosave) like any other.
final class WatchSyncService: NSObject {
    static let shared = WatchSyncService()

    private var session: WCSession? { WCSession.isSupported() ? WCSession.default : nil }
    private var lastSent: WatchWorkoutState?

    private static let recordingKey = "watchRecordingSessions"

    /// Whether a Watch is there to record a workout: paired, with the app.
    var canRecordOnWatch: Bool {
        guard let session, session.activationState == .activated else { return false }
        return session.isPaired && session.isWatchAppInstalled
    }

    /// The Watch said it's recording this session for Apple Health, so the
    /// phone doesn't save a copy of its own (it would have no heart rate and
    /// would be a duplicate). Kept on disk: the workout may finish after the
    /// app was relaunched and the workout recovered.
    func isWatchRecording(_ sessionId: UUID) -> Bool {
        (UserDefaults.standard.stringArray(forKey: Self.recordingKey) ?? []).contains(sessionId.uuidString)
    }

    private func markWatchRecording(_ id: String) {
        var ids = UserDefaults.standard.stringArray(forKey: Self.recordingKey) ?? []
        guard !ids.contains(id) else { return }
        ids.append(id)
        UserDefaults.standard.set(Array(ids.suffix(20)), forKey: Self.recordingKey)
    }

    /// The workout ended: the Watch saves its recording (`.save`) or throws
    /// it away (`.discard`), then shows "no workout".
    func endWorkout(sessionId: UUID, finish: WatchWorkoutState.Finish) {
        send(.ended(sessionId: sessionId, finish: finish))
    }

    func activate() {
        guard let session, session.delegate == nil else { return }
        session.delegate = self
        session.activate()
    }

    /// Sends the state when it changed. The application context is what a
    /// Watch app that opens later reads; a message reaches one already open
    /// at once.
    func send(_ state: WatchWorkoutState) {
        guard state != lastSent, let session, session.activationState == .activated,
              session.isPaired, session.isWatchAppInstalled,
              let data = state.encoded() else { return }
        lastSent = state
        let payload = [WatchMessageKey.state: data]
        try? session.updateApplicationContext(payload)
        if session.isReachable {
            session.sendMessage(payload, replyHandler: nil, errorHandler: nil)
        }
    }

    func sendInactive() { send(.inactive) }

    private func perform(_ command: WatchCommand, weight: Double?, reps: Int?, rpe: Double?) async throws {
        let bridge = WorkoutIntentBridge.shared
        switch command {
        case .setValues: try await bridge.setValues(weight: weight, reps: reps)
        case .nextExercise: try await bridge.nextExercise()
        case .finishWorkout: try await bridge.finishWorkout()
        case .rate:
            guard let rpe else { return }
            try await bridge.rate(rpe: rpe)
        case .addRest: try await bridge.addRest(seconds: 30)
        case .undoLast: try await bridge.undoLast()
        case .logSet:
            // Values the crown dialed in that hadn't been sent yet go first,
            // so the set is logged as the Watch showed it.
            if weight != nil || reps != nil { try await bridge.setValues(weight: weight, reps: reps) }
            try await bridge.logSet()
        case .weightUp: try await bridge.adjustSet(field: .weight, direction: .up)
        case .weightDown: try await bridge.adjustSet(field: .weight, direction: .down)
        case .repsUp: try await bridge.adjustSet(field: .reps, direction: .up)
        case .repsDown: try await bridge.adjustSet(field: .reps, direction: .down)
        case .skipRest: try await bridge.skipRest()
        }
    }

    private func reply(to message: [String: Any]) async -> [String: Any] {
        guard let raw = message[WatchMessageKey.command] as? String,
              let command = WatchCommand(rawValue: raw) else { return [:] }
        do {
            try await perform(
                command,
                weight: (message[WatchMessageKey.weight] as? NSNumber)?.doubleValue,
                reps: (message[WatchMessageKey.reps] as? NSNumber)?.intValue,
                rpe: (message[WatchMessageKey.rpe] as? NSNumber)?.doubleValue
            )
            var reply: [String: Any] = [:]
            // The command's own state change already went out; answering with
            // the latest state too means the Watch never shows a stale value.
            if let data = (lastSent ?? .inactive).encoded() { reply[WatchMessageKey.state] = data }
            return reply
        } catch let error as WorkoutIntentError {
            return [WatchMessageKey.error: String(localized: error.localizedStringResource)]
        } catch {
            return [WatchMessageKey.error: "Open repIQ on your iPhone."]
        }
    }
}

extension WatchSyncService: WCSessionDelegate {
    nonisolated func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        Task { @MainActor in
            // A Watch app opened before any workout should know there isn't one.
            if WorkoutIntentBridge.shared.logSetHandler == nil { self.sendInactive() }
        }
    }

    nonisolated func sessionDidBecomeInactive(_ session: WCSession) {}

    nonisolated func sessionDidDeactivate(_ session: WCSession) {
        // Switching to another paired Watch: activate again for the new one.
        session.activate()
    }

    nonisolated func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any]) {
        guard let id = userInfo[WatchMessageKey.recording] as? String else { return }
        Task { @MainActor in self.markWatchRecording(id) }
    }

    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        guard let id = message[WatchMessageKey.recording] as? String else { return }
        Task { @MainActor in self.markWatchRecording(id) }
    }

    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any], replyHandler: @escaping ([String: Any]) -> Void) {
        nonisolated(unsafe) let message = message
        nonisolated(unsafe) let replyHandler = replyHandler
        Task { @MainActor in
            replyHandler(await self.reply(to: message))
        }
    }
}
