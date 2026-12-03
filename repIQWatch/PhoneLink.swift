import Foundation
import Observation
import WatchConnectivity
import WatchKit

/// The Watch's side of the connection: holds the latest workout state the
/// iPhone sent and sends commands back. The Watch keeps no workout of its own.
@Observable
final class PhoneLink: NSObject {
    /// One per app: the app delegate reaches it when the phone launches the
    /// Watch app for a workout.
    static let shared = PhoneLink()

    let recorder = WorkoutRecorder()
    private(set) var state: WatchWorkoutState = .inactive
    /// The session the phone was last told this Watch is recording.
    private var announcedRecording: UUID?
    /// A command is on its way; buttons wait for the answer.
    private(set) var isSending = false
    /// Why the last command didn't happen, in the iPhone's words.
    var message: String?
    /// Shown after a finished workout until dismissed.
    var summary: FinishedSummary?
    /// Records already celebrated on the wrist (the phone keeps its PR card
    /// up until dismissed there, so the same one arrives in every state).
    private var seenPRs: Set<UUID> = []
    /// Workouts the phone said have ended. A state for one of them that
    /// arrives late must not bring it back — that restarted the recording.
    private var endedSessions: Set<UUID> = []
    private var setsLogged = 0

    struct FinishedSummary: Equatable {
        let sets: Int
        let duration: TimeInterval?
        let averageHeartRate: Double?
        let activeCalories: Double?
    }

    /// The record to celebrate, once.
    var unseenPR: WatchWorkoutState.WatchPR? {
        guard state.isActive, let pr = state.pr, !seenPRs.contains(pr.id) else { return nil }
        return pr
    }

    func markSeen(_ pr: WatchWorkoutState.WatchPR) { seenPRs.insert(pr.id) }

    func activate() {
        #if DEBUG
        // Screenshots of the set and rest screens without a real workout:
        // launch with -repIQDemo set|rest.
        let args = ProcessInfo.processInfo.arguments
        if let i = args.firstIndex(of: "-repIQDemo"), args.indices.contains(i + 1) {
            let mode = args[i + 1]
            var demo = WatchWorkoutState(
                isActive: true, workoutName: "Push A", exerciseName: "Barbell Bench Press",
                setProgress: "Set 2 of 4", setKind: .working, weight: 185, reps: 8,
                goalWeight: 185, goalReps: 8, lastWeight: 180, lastReps: 8, weightUnit: "lb",
                restEndDate: mode == "rest" ? Date().addingTimeInterval(95) : nil,
                nextExerciseName: "Incline Dumbbell Press"
            )
            demo.canGoNext = true
            demo.canUndo = true
            demo.lastResult = "185 × 8 · hit target"
            switch mode {
            case "warmup":
                demo.setKind = .warmup
                demo.setProgress = "Warm-up 1"
                demo.weight = 0
                demo.reps = 0
                demo.goalWeight = nil
                demo.goalReps = 0
                demo.suggestedWeight = 95
            case "done":
                demo.setKind = .other
            case "idle":
                demo = .inactive
            default:
                break
            }
            state = demo
            return
        }
        #endif
        guard WCSession.isSupported(), WCSession.default.delegate == nil else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    /// Sends a command. `weight` / `reps` ride along for `.setValues` and
    /// `.logSet`. A `.setValues` goes quietly — the crown already gave its
    /// own feel, and the buttons don't wait for it. `done` says whether the
    /// phone did it.
    func send(_ command: WatchCommand, weight: Double? = nil, reps: Int? = nil,
              rpe: Double? = nil, extra: [String: Any] = [:], done: ((Bool) -> Void)? = nil) {
        let session = WCSession.default
        guard session.activationState == .activated, session.isReachable else {
            message = "Can't reach your iPhone. Keep it nearby with repIQ open."
            done?(false)
            return
        }
        let quiet = command == .setValues
        if !quiet { isSending = true }
        message = nil
        var payload: [String: Any] = [WatchMessageKey.command: command.rawValue]
        if let weight { payload[WatchMessageKey.weight] = weight }
        if let reps { payload[WatchMessageKey.reps] = reps }
        if let rpe { payload[WatchMessageKey.rpe] = rpe }
        payload.merge(extra) { $1 }
        session.sendMessage(payload, replyHandler: { reply in
            nonisolated(unsafe) let reply = reply
            Task { @MainActor in
                if !quiet { self.isSending = false }
                let error = reply[WatchMessageKey.error] as? String
                if let error {
                    self.message = error
                    WKInterfaceDevice.current().play(.failure)
                } else if !quiet {
                    WKInterfaceDevice.current().play(command == .logSet ? .success : .click)
                }
                if let state = WatchWorkoutState.decode(reply[WatchMessageKey.state]) { self.applyState(state) }
                done?(error == nil)
            }
        }, errorHandler: { _ in
            Task { @MainActor in
                if !quiet { self.isSending = false }
                self.message = "Can't reach your iPhone. Keep it nearby with repIQ open."
                WKInterfaceDevice.current().play(.failure)
                done?(false)
            }
        })
    }

    /// Asks the phone for its programs and the up-next day. Waking the
    /// phone's app is fine: a message from the Watch does that.
    func loadCatalog(_ done: @escaping (Result<WatchCatalog, CatalogError>) -> Void) {
        let session = WCSession.default
        guard session.activationState == .activated, session.isReachable else {
            done(.failure(.message("Can't reach your iPhone. Keep it nearby.")))
            return
        }
        session.sendMessage([WatchMessageKey.command: WatchCommand.listWorkouts.rawValue], replyHandler: { reply in
            nonisolated(unsafe) let reply = reply
            Task { @MainActor in
                if let catalog = WatchCatalog.decode(reply[WatchMessageKey.catalog]) {
                    done(.success(catalog))
                } else {
                    done(.failure(.message(reply[WatchMessageKey.error] as? String ?? "Open repIQ on your iPhone.")))
                }
            }
        }, errorHandler: { _ in
            Task { @MainActor in done(.failure(.message("Can't reach your iPhone. Keep it nearby."))) }
        })
    }

    struct CatalogError: Error { let text: String; static func message(_ t: String) -> CatalogError { .init(text: t) } }

    /// Starts a workout day on the phone.
    func startWorkout(programId: UUID, dayId: UUID, done: @escaping (Bool) -> Void) {
        send(.startWorkout, extra: [
            WatchMessageKey.templateId: programId.uuidString,
            WatchMessageKey.dayId: dayId.uuidString,
        ], done: done)
    }

    private func apply(_ context: [String: Any]) {
        guard let state = WatchWorkoutState.decode(context[WatchMessageKey.state]) else { return }
        applyState(state)
    }

    private func applyState(_ state: WatchWorkoutState) {
        if state.isActive, let id = state.sessionId, endedSessions.contains(id) { return }
        if state.finish != nil, let id = state.sessionId {
            // The end arrives twice (message and application context); the
            // second copy found nothing left to stop and replaced the
            // summary with an empty one.
            guard !endedSessions.contains(id) else { return }
            endedSessions.insert(id)
        }
        if state.isActive {
            setsLogged = state.setsLogged
            summary = nil
        }
        self.state = state
        // The phone pushes the new state before it answers the command, often
        // seconds earlier; the buttons needn't wait for the answer.
        isSending = false
        followRecording(state)
    }

    /// Starts, tags and ends the Health recording as the phone's workout
    /// starts and ends. A plain "no workout" (the phone app relaunched, say)
    /// leaves a running recording alone: the workout may be resumed.
    private func followRecording(_ state: WatchWorkoutState) {
        if let finish = state.finish {
            let sets = setsLogged
            // Only the recording of that very workout. On launch the phone's
            // stored state is still the *previous* workout's end; treating an
            // untagged recording as its own stopped the new one mid-start,
            // and the next update started a second, parallel one.
            let mine = recorder.status == .recording
                && recorder.sessionId != nil && recorder.sessionId == state.sessionId
            Task {
                let measured = mine ? await recorder.end(save: finish == .save) : nil
                guard finish == .save, sets > 0 else { return }
                summary = FinishedSummary(
                    sets: sets, duration: measured?.duration,
                    averageHeartRate: measured?.averageHeartRate,
                    activeCalories: measured?.activeCalories
                )
            }
            return
        }
        guard state.isActive, state.recordsHealth else { return }
        if let id = state.sessionId { recorder.tag(id) }
        Task {
            await recorder.start(sessionId: state.sessionId)
            announceRecording()
        }
    }

    /// Tells the phone not to save its own copy of this workout. Queued
    /// (`transferUserInfo`), so it arrives even if the phone isn't reachable now.
    private func announceRecording() {
        guard recorder.status == .recording, let id = recorder.sessionId,
              announcedRecording != id, WCSession.default.activationState == .activated else { return }
        announcedRecording = id
        let note = [WatchMessageKey.recording: id.uuidString]
        // A message lands at once when the phone is reachable; the queued
        // copy covers the times it isn't. Receiving both is harmless.
        if WCSession.default.isReachable {
            WCSession.default.sendMessage(note, replyHandler: nil, errorHandler: nil)
        }
        WCSession.default.transferUserInfo(note)
    }

    /// The phone launched this app to record a workout (`startWatchApp`).
    func startRecordingFromLaunch() {
        activate()
        Task {
            await recorder.start(sessionId: state.sessionId)
            announceRecording()
        }
    }

    /// From the Watch itself, when the phone can't say (its app was closed
    /// mid-workout and not resumed).
    func endRecording(save: Bool) {
        Task { await recorder.end(save: save) }
    }
}

extension PhoneLink: WCSessionDelegate {
    nonisolated func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        nonisolated(unsafe) let context = session.receivedApplicationContext
        Task { @MainActor in self.apply(context) }
    }

    nonisolated func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        nonisolated(unsafe) let context = applicationContext
        Task { @MainActor in self.apply(context) }
    }

    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        nonisolated(unsafe) let message = message
        Task { @MainActor in self.apply(message) }
    }
}
