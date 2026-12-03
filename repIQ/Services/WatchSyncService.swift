import Foundation
import Supabase
import UIKit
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

    private func perform(_ command: WatchCommand, weight: Double?, reps: Int?, rpe: Double?,
                         message: [String: Any]) async throws {
        let bridge = WorkoutIntentBridge.shared
        switch command {
        // The Watch works on the phone's live set — warm-ups and added sets
        // included — not only the next working set.
        case .setValues: try await bridge.setLiveSetValues(weight: weight, reps: reps)
        case .addSet:
            guard let type = message[WatchMessageKey.setType] as? String else { return }
            try await bridge.addSet(type: type)
        case .listWorkouts, .startWorkout:
            // Handled in `reply(to:)`: they don't need a workout running.
            return
        case .nextExercise: try await bridge.nextExercise()
        case .finishWorkout: try await bridge.finishWorkout()
        case .rate:
            guard let rpe else { return }
            try await bridge.rate(rpe: rpe)
        case .addRest: try await bridge.addRest(seconds: 30)
        case .undoLast: try await bridge.undoLast()
        case .logSet:
            // Sent with the values on the Watch's screen, so the set is
            // logged exactly as shown.
            try await bridge.logLiveSet(weight: weight, reps: reps)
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
        if command == .listWorkouts { return await catalogReply() }
        if command == .startWorkout { return await startReply(message) }
        do {
            try await perform(
                command,
                weight: (message[WatchMessageKey.weight] as? NSNumber)?.doubleValue,
                reps: (message[WatchMessageKey.reps] as? NSNumber)?.intValue,
                rpe: (message[WatchMessageKey.rpe] as? NSNumber)?.doubleValue,
                message: message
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

// MARK: - Starting a workout from the Watch

extension WatchSyncService {
    /// The user's programs, freshest available: the server when reachable,
    /// else the copy saved for starting offline.
    private func loadTemplates(userId: UUID) async -> [Template] {
        if let fresh = try? await TemplateService().fetchTemplates(userId: userId) {
            OfflineCache.saveTemplates(fresh, userId: userId)
            return fresh
        }
        return OfflineCache.loadTemplates(userId: userId) ?? []
    }

    private func catalogReply() async -> [String: Any] {
        guard let userId = supabase.auth.currentUser?.id else {
            return [WatchMessageKey.error: "Open repIQ on your iPhone and sign in."]
        }
        let background = UIApplication.shared.beginBackgroundTask(withName: "watch-catalog")
        defer { UIApplication.shared.endBackgroundTask(background) }
        let templates = await loadTemplates(userId: userId)
        let lastSession = try? await WorkoutService().fetchRecentSessions(userId: userId, limit: 1).first
        let upNext = UpNext.pick(templates: templates, lastSession: lastSession)
        let catalog = WatchCatalog(
            programs: templates.compactMap { template in
                let days = (template.workoutDays ?? []).sorted { $0.sortOrder < $1.sortOrder }
                guard !days.isEmpty else { return nil }
                return .init(id: template.id, name: template.name, days: days.map {
                    .init(id: $0.id, name: $0.name, summary: UpNext.summary($0))
                })
            },
            upNextProgramId: upNext?.template.id,
            upNextDayId: upNext?.day.id
        )
        guard let data = catalog.encoded() else { return [:] }
        return [WatchMessageKey.catalog: data]
    }

    private func startReply(_ message: [String: Any]) async -> [String: Any] {
        guard let userId = supabase.auth.currentUser?.id else {
            return [WatchMessageKey.error: "Open repIQ on your iPhone and sign in."]
        }
        guard let coordinator = WorkoutCoordinator.current else {
            return [WatchMessageKey.error: "Open repIQ on your iPhone."]
        }
        guard !coordinator.isActive else {
            return [WatchMessageKey.error: "A workout is already running on your iPhone."]
        }
        guard let templateId = (message[WatchMessageKey.templateId] as? String).flatMap(UUID.init),
              let dayId = (message[WatchMessageKey.dayId] as? String).flatMap(UUID.init) else { return [:] }
        let background = UIApplication.shared.beginBackgroundTask(withName: "watch-start")
        defer { UIApplication.shared.endBackgroundTask(background) }
        let templates = OfflineCache.loadTemplates(userId: userId) ?? []
        let known = templates.isEmpty ? await loadTemplates(userId: userId) : templates
        guard let template = known.first(where: { $0.id == templateId }),
              let day = template.workoutDays?.first(where: { $0.id == dayId }) else {
            return [WatchMessageKey.error: "That workout isn't on your iPhone any more."]
        }
        await coordinator.startWorkoutFromWatch(template: template, day: day)
        var reply: [String: Any] = [:]
        if let data = lastSent?.encoded() { reply[WatchMessageKey.state] = data }
        return reply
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
