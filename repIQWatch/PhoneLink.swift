import Foundation
import Observation
import WatchConnectivity
import WatchKit

/// The Watch's side of the connection: holds the latest workout state the
/// iPhone sent and sends commands back. The Watch keeps no workout of its own.
@Observable
final class PhoneLink: NSObject {
    private(set) var state: WatchWorkoutState = .inactive
    /// A command is on its way; buttons wait for the answer.
    private(set) var isSending = false
    /// Why the last command didn't happen, in the iPhone's words.
    var message: String?

    func activate() {
        #if DEBUG
        // Screenshots of the set and rest screens without a real workout:
        // launch with -repIQDemo set|rest.
        let args = ProcessInfo.processInfo.arguments
        if let i = args.firstIndex(of: "-repIQDemo"), args.indices.contains(i + 1) {
            state = WatchWorkoutState(
                isActive: true, workoutName: "Push A", exerciseName: "Bench Press",
                setProgress: "Set 2 of 4", setKind: .working, weight: 185, reps: 8,
                goalWeight: 185, goalReps: 8, lastWeight: 180, lastReps: 8, weightUnit: "lb",
                restEndDate: args[i + 1] == "rest" ? Date().addingTimeInterval(95) : nil,
                nextExerciseName: "Incline Dumbbell Press"
            )
            return
        }
        #endif
        guard WCSession.isSupported(), WCSession.default.delegate == nil else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    func send(_ command: WatchCommand) {
        let session = WCSession.default
        guard session.activationState == .activated, session.isReachable else {
            message = "Can't reach your iPhone. Keep it nearby with repIQ open."
            return
        }
        isSending = true
        message = nil
        session.sendMessage([WatchMessageKey.command: command.rawValue], replyHandler: { reply in
            nonisolated(unsafe) let reply = reply
            Task { @MainActor in
                self.isSending = false
                if let error = reply[WatchMessageKey.error] as? String {
                    self.message = error
                    WKInterfaceDevice.current().play(.failure)
                } else {
                    WKInterfaceDevice.current().play(command == .logSet ? .success : .click)
                }
                if let state = WatchWorkoutState.decode(reply[WatchMessageKey.state]) { self.state = state }
            }
        }, errorHandler: { _ in
            Task { @MainActor in
                self.isSending = false
                self.message = "Can't reach your iPhone. Keep it nearby with repIQ open."
                WKInterfaceDevice.current().play(.failure)
            }
        })
    }

    private func apply(_ context: [String: Any]) {
        guard let state = WatchWorkoutState.decode(context[WatchMessageKey.state]) else { return }
        self.state = state
        // The phone pushes the new state before it answers the command, often
        // seconds earlier; the buttons needn't wait for the answer.
        isSending = false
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
