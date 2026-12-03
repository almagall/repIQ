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
                    SetEditor(state: state, phone: phone)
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

    private func note(_ text: String) -> some View {
        Text(text)
            .font(.footnote)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .padding(.top, 6)
    }

    /// "Set 2 of 4 · target 185 × 8" — the target only while it's a working set.
    private var headerDetail: String {
        guard state.setKind == .working, state.goalReps > 0 else { return state.setProgress }
        let goal = state.goalWeight.map { "\(weightText($0)) × \(state.goalReps)" } ?? "\(state.goalReps) reps"
        return "\(state.setProgress) · target \(goal)"
    }
}

/// The upcoming working set: weight and reps, each turned with the Digital
/// Crown (tap a number to give it the crown; weight has it to start) or
/// stepped with − / +, and the Log button.
///
/// Changes show at once and go to the phone as one exact value once the
/// crown rests (`.setValues`), not as a stream of steps. Logging with a
/// change still unsent sends it along, so the set is logged as shown.
private struct SetEditor: View {
    let state: WatchWorkoutState
    var phone: PhoneLink

    @FocusState private var focus: CrownField?
    @State private var crownWeight: Double = 0
    @State private var crownReps: Double = 0
    /// Dialed in here, not yet confirmed by the phone.
    @State private var draftWeight: Double?
    @State private var draftReps: Int?
    @State private var commitTask: Task<Void, Never>?

    private var isBodyweight: Bool { state.weight == nil }
    private var shownWeight: Double? { isBodyweight ? nil : (draftWeight ?? state.weight) }
    private var shownReps: Int { draftReps ?? state.reps }
    private var step: Double { state.weightStep > 0 ? state.weightStep : 5 }

    var body: some View {
        VStack(spacing: 2) {
            if !isBodyweight {
                row(.weight, value: weightText(shownWeight), unit: state.weightUnit)
            }
            row(.reps, value: "\(shownReps)", unit: "reps")
            Button(action: log) {
                Text(logLabel)
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, -2)
            }
            .tint(WatchPalette.accent)
            .buttonStyle(.borderedProminent)
            .disabled(phone.isSending || !canLog)
        }
        .onAppear {
            sync(to: state)
            focus = isBodyweight ? .reps : .weight
        }
        .onChange(of: state) { old, new in reconcile(old: old, new: new) }
        .onChange(of: crownWeight) { _, value in
            guard !isBodyweight, value != shownWeight else { return }
            draftWeight = value
            scheduleCommit()
        }
        .onChange(of: crownReps) { _, value in
            let reps = Int(value)
            guard reps != shownReps else { return }
            draftReps = reps
            scheduleCommit()
        }
    }

    private func row(_ field: CrownField, value: String, unit: String) -> some View {
        HStack {
            stepButton("minus") { nudge(field, by: -1) }
            VStack(spacing: -3) {
                Text(value)
                    .font(.system(size: 23, weight: focus == field ? .regular : .light))
                    .monospacedDigit()
                    .minimumScaleFactor(0.6)
                    .foregroundStyle(focus == field ? WatchPalette.accent : .primary)
                Text(unit)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
            .focusable()
            .focused($focus, equals: field)
            .focusEffectDisabled()
            .modifier(CrownInput(field: field, weight: $crownWeight, reps: $crownReps, step: step))
            stepButton("plus") { nudge(field, by: 1) }
        }
    }

    private func stepButton(_ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.footnote.weight(.semibold))
                .frame(width: 32, height: 32)
                .background(Circle().fill(.white.opacity(0.14)))
        }
        .buttonStyle(.plain)
    }

    /// − / + move the same value the crown does, and hand it the crown.
    private func nudge(_ field: CrownField, by direction: Double) {
        focus = field
        switch field {
        case .weight: crownWeight = max(0, crownWeight + direction * step)
        case .reps: crownReps = max(1, crownReps + direction)
        }
        WKInterfaceDevice.current().play(.click)
    }

    private var canLog: Bool {
        shownReps > 0 && (isBodyweight || (shownWeight ?? 0) > 0)
    }

    private var logLabel: String {
        if let weight = shownWeight { return "Log \(weightText(weight)) × \(shownReps)" }
        return "Log \(shownReps) reps"
    }

    private func log() {
        commitTask?.cancel()
        if draftWeight != nil || draftReps != nil {
            phone.send(.logSet, weight: draftWeight, reps: draftReps)
        } else {
            phone.send(.logSet)
        }
    }

    /// Sends the dialed-in values once the crown has rested a moment.
    private func scheduleCommit() {
        commitTask?.cancel()
        commitTask = Task {
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled, draftWeight != nil || draftReps != nil else { return }
            phone.send(.setValues, weight: draftWeight, reps: draftReps) { ok in
                // Refused (no upcoming set, say): show the phone's values again.
                if !ok { drop() }
            }
        }
    }

    private func reconcile(old: WatchWorkoutState, new: WatchWorkoutState) {
        // Another set or exercise: anything dialed in belonged to the last one.
        if old.exerciseName != new.exerciseName || old.setProgress != new.setProgress {
            drop()
            return
        }
        if let draftWeight, draftWeight == new.weight { self.draftWeight = nil }
        if let draftReps, draftReps == new.reps { self.draftReps = nil }
        if draftWeight == nil, draftReps == nil { sync(to: new) }
    }

    private func drop() {
        commitTask?.cancel()
        draftWeight = nil
        draftReps = nil
        sync(to: state)
    }

    private func sync(to state: WatchWorkoutState) {
        if let weight = state.weight, crownWeight != weight { crownWeight = weight }
        if crownReps != Double(state.reps) { crownReps = Double(state.reps) }
    }
}

/// Which number on the set screen the Digital Crown turns.
private enum CrownField: Hashable { case weight, reps }

/// The Digital Crown, on whichever number has focus.
private struct CrownInput: ViewModifier {
    let field: CrownField
    @Binding var weight: Double
    @Binding var reps: Double
    let step: Double

    func body(content: Content) -> some View {
        switch field {
        case .weight:
            content.digitalCrownRotation(
                $weight, from: 0, through: 2000, by: step,
                sensitivity: .medium, isContinuous: false, isHapticFeedbackEnabled: true
            )
        case .reps:
            content.digitalCrownRotation(
                $reps, from: 1, through: 100, by: 1,
                sensitivity: .low, isContinuous: false, isHapticFeedbackEnabled: true
            )
        }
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
