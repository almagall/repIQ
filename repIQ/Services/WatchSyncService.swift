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

    private func perform(_ command: WatchCommand) async throws {
        let bridge = WorkoutIntentBridge.shared
        switch command {
        case .logSet: try await bridge.logSet()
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
            try await perform(command)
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

    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any], replyHandler: @escaping ([String: Any]) -> Void) {
        nonisolated(unsafe) let message = message
        nonisolated(unsafe) let replyHandler = replyHandler
        Task { @MainActor in
            replyHandler(await self.reply(to: message))
        }
    }
}
