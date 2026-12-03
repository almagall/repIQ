import SwiftUI
import WatchKit

/// One screen that follows the workout on the iPhone: the upcoming set with
/// weight and reps steppers and a Log button, or the rest countdown.
struct WorkoutRemoteView: View {
    var phone: PhoneLink

    private var state: WatchWorkoutState { phone.state }

    var body: some View {
        Group {
            if !state.isActive {
                idle
            } else if let restEnd = state.restEndDate, restEnd > .now {
                RestView(state: state, restEnd: restEnd, phone: phone)
            } else {
                setView
            }
        }
        .containerBackground(WatchPalette.background.gradient, for: .navigation)
        .toolbar {
            if phone.recorder.isRecording {
                ToolbarItem(placement: .topBarLeading) { HeartRateBadge(recorder: phone.recorder) }
            }
        }
    }

    // MARK: - No workout

    @ViewBuilder
    private var idle: some View {
        if phone.recorder.isRecording {
            recordingWithoutWorkout
        } else {
            noWorkout
        }
    }

    /// The phone stopped sending its workout without finishing it — its app
    /// was closed. Resuming it on the phone picks this back up; otherwise the
    /// lifter decides what happens to the recording.
    private var recordingWithoutWorkout: some View {
        ScrollView {
            VStack(spacing: 8) {
                Text("Still recording")
                    .font(.headline)
                Text("Open repIQ on your iPhone to carry on, or end the recording here.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                Button("Save to Health") { phone.endRecording(save: true) }
                    .tint(WatchPalette.accent)
                    .buttonStyle(.borderedProminent)
                    .disabled(phone.recorder.sessionId == nil)
                Button("Discard", role: .destructive) { phone.endRecording(save: false) }
                    .buttonStyle(.bordered)
            }
        }
    }

    private var noWorkout: some View {
        VStack(spacing: 8) {
            Image(systemName: "figure.strengthtraining.traditional")
                .font(.system(size: 34, weight: .light))
                .foregroundStyle(WatchPalette.accent)
            Text("No workout running")
                .font(.headline)
            Text("Start one on your iPhone and it shows up here.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding()
    }

    // MARK: - Upcoming set

    private var setView: some View {
        ScrollView {
            VStack(spacing: 2) {
                VStack(spacing: 0) {
                    Text(state.exerciseName)
                        .font(.headline)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                    Text(headerDetail)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }

                switch state.setKind {
                case .working:
                    if state.weight != nil {
                        stepperRow(value: weightText(state.weight), unit: state.weightUnit,
                                   down: .weightDown, up: .weightUp)
                    }
                    stepperRow(value: "\(state.reps)", unit: "reps", down: .repsDown, up: .repsUp)
                    Button {
                        phone.send(.logSet)
                    } label: {
                        Text(logLabel)
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, -2)
                    }
                    .tint(WatchPalette.accent)
                    .buttonStyle(.borderedProminent)
                    .disabled(phone.isSending)
                case .warmup:
                    note("Log warm-ups on your iPhone. The working sets come here next.")
                case .other:
                    if let next = state.nextExerciseName {
                        note("Done here. Up next on your iPhone: \(next).")
                    } else {
                        note("No working sets left. Finish the workout on your iPhone.")
                    }
                }

                if let message = phone.message {
                    Text(message)
                        .font(.caption2)
                        .foregroundStyle(.orange)
                        .multilineTextAlignment(.center)
                }
            }
            .padding(.horizontal, 4)
        }
    }

    private func stepperRow(value: String, unit: String, down: WatchCommand, up: WatchCommand) -> some View {
        HStack {
            stepButton("minus", down)
            VStack(spacing: -3) {
                Text(value)
                    .font(.system(size: 23, weight: .light))
                    .monospacedDigit()
                    .minimumScaleFactor(0.6)
                Text(unit)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
            stepButton("plus", up)
        }
    }

    private func stepButton(_ symbol: String, _ command: WatchCommand) -> some View {
        Button {
            phone.send(command)
        } label: {
            Image(systemName: symbol)
                .font(.footnote.weight(.semibold))
                .frame(width: 32, height: 32)
                .background(Circle().fill(.white.opacity(0.14)))
        }
        .buttonStyle(.plain)
        .disabled(phone.isSending)
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(.footnote)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .padding(.top, 6)
    }

    private var logLabel: String {
        if let weight = state.weight { return "Log \(weightText(weight)) × \(state.reps)" }
        return "Log \(state.reps) reps"
    }

    /// "Set 2 of 4 · target 185 × 8" — the target only while it's a working set.
    private var headerDetail: String {
        guard state.setKind == .working, state.goalReps > 0 else { return state.setProgress }
        let goal = state.goalWeight.map { "\(weightText($0)) × \(state.goalReps)" } ?? "\(state.goalReps) reps"
        return "\(state.setProgress) · target \(goal)"
    }
}

/// Between sets: the countdown, what's next, and Skip.
private struct RestView: View {
    let state: WatchWorkoutState
    let restEnd: Date
    var phone: PhoneLink

    var body: some View {
        VStack(spacing: 6) {
            Text("Rest")
                .font(.footnote)
                .foregroundStyle(.secondary)
            Text(timerInterval: Date.now...restEnd, countsDown: true)
                .font(.system(size: 44, weight: .light))
                .monospacedDigit()
                .foregroundStyle(WatchPalette.accent)
            if state.setKind == .working {
                Text("Next: \(nextSet)")
                    .font(.footnote)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
            }
            Button("Skip rest") { phone.send(.skipRest) }
                .buttonStyle(.bordered)
                .disabled(phone.isSending)
        }
        // The countdown runs on the Watch; when it ends, tap the wrist.
        .task(id: restEnd) {
            let wait = restEnd.timeIntervalSinceNow
            guard wait > 0 else { return }
            try? await Task.sleep(for: .seconds(wait))
            guard !Task.isCancelled else { return }
            WKInterfaceDevice.current().play(.notification)
        }
    }

    private var nextSet: String {
        let set = state.weight.map { "\(weightText($0)) × \(state.reps)" } ?? "\(state.reps) reps"
        return "\(state.exerciseName) · \(set)"
    }
}

/// Live heart rate beside the clock while the Watch records the workout.
private struct HeartRateBadge: View {
    var recorder: WorkoutRecorder

    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: "heart.fill")
                .foregroundStyle(.red)
                .symbolEffect(.pulse, options: .repeating, isActive: recorder.heartRate != nil)
            Text(recorder.heartRate.map { "\(Int($0.rounded()))" } ?? "--")
                .monospacedDigit()
        }
        .font(.footnote.weight(.semibold))
    }
}

/// Plain number without a trailing ".0".
func weightText(_ weight: Double?) -> String {
    guard let weight else { return "—" }
    return weight.rounded() == weight ? String(Int(weight)) : String(format: "%.1f", weight)
}

/// Hand-copied from the app's palette (the Watch can't load its theme).
enum WatchPalette {
    static let accent = Color(red: 0, green: 0xAA / 255, blue: 1)
    static let background = Color(red: 0x0B / 255, green: 0x27 / 255, blue: 0x40 / 255)
}
