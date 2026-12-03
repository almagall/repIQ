import SwiftUI
import WatchKit

/// One screen that follows the workout on the iPhone: the upcoming set with
/// weight and reps (Digital Crown or − / +) and a Log button, the rest
/// countdown with the effort rating, the way to the next exercise or the
/// finish, and a summary once it's done.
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
                SetScreen(state: state, phone: phone)
            }
        }
        .containerBackground(WatchPalette.background.gradient, for: .navigation)
        .toolbar {
            if phone.recorder.isRecording {
                ToolbarItem(placement: .topBarLeading) { HeartRateBadge(recorder: phone.recorder) }
            }
        }
        .sheet(item: Binding(get: { phone.unseenPR }, set: { _ in
            if let pr = phone.unseenPR { phone.markSeen(pr) }
        })) { pr in
            PRCard(pr: pr) { phone.markSeen(pr) }
        }
    }

    // MARK: - No workout

    @ViewBuilder
    private var idle: some View {
        if let summary = phone.summary {
            SummaryView(summary: summary) { phone.summary = nil }
        } else if phone.recorder.isRecording {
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
}

// MARK: - Upcoming set

/// The set screen: header, the editor for a working set (or what to do when
/// there's none), then — below the fold — moving on and finishing.
private struct SetScreen: View {
    let state: WatchWorkoutState
    var phone: PhoneLink

    @State private var confirmFinish = false

    var body: some View {
        ScrollView {
            VStack(spacing: 2) {
                Text(state.exerciseName)
                    .font(.headline)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)

                switch state.setKind {
                case .working where state.needsTrainingMax:
                    subtitle(state.setProgress)
                    note("Set your training max for this lift on your iPhone first. The sets come from it.")
                case .working:
                    SetEditor(state: state, phone: phone)
                case .warmup:
                    subtitle(state.setProgress)
                    note("Log warm-ups on your iPhone. The working sets come here next.")
                case .other:
                    subtitle("All sets logged")
                    if state.canGoNext, let next = state.nextExerciseName {
                        primary("Next: \(next)") { phone.send(.nextExercise) }
                    } else {
                        primary("Finish workout") { confirmFinish = true }
                    }
                }

                if let notice = state.notice {
                    Text(notice)
                        .font(.caption2)
                        .foregroundStyle(.orange)
                        .multilineTextAlignment(.center)
                        .padding(.top, 4)
                }
                if let message = phone.message {
                    Text(message)
                        .font(.caption2)
                        .foregroundStyle(.orange)
                        .multilineTextAlignment(.center)
                        .padding(.top, 4)
                }

                // Leaving early: below the fold, so they're never hit by accident.
                if state.setKind != .other {
                    VStack(spacing: 6) {
                        if state.canGoNext, let next = state.nextExerciseName {
                            Button("Skip to \(next)") { phone.send(.nextExercise) }
                        }
                        Button("Finish workout") { confirmFinish = true }
                    }
                    .buttonStyle(.bordered)
                    .font(.footnote)
                    .padding(.top, 14)
                }
            }
            .padding(.horizontal, 4)
        }
        .confirmationDialog("Finish workout?", isPresented: $confirmFinish, titleVisibility: .visible) {
            Button("Finish") { phone.send(.finishWorkout) }
            Button("Keep going", role: .cancel) {}
        } message: {
            Text(state.setsLogged == 1 ? "1 set logged." : "\(state.setsLogged) sets logged.")
        }
    }

    private func subtitle(_ text: String) -> some View {
        Text(text)
            .font(.caption2)
            .foregroundStyle(.secondary)
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(.footnote)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .padding(.top, 6)
    }

    private func primary(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.headline)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(maxWidth: .infinity)
        }
        .tint(WatchPalette.accent)
        .buttonStyle(.borderedProminent)
        .disabled(phone.isSending)
        .padding(.top, 8)
    }
}

/// The upcoming working set: weight and reps, each turned with the Digital
/// Crown (tap a number to give it the crown; weight has it to start) or
/// stepped with − / +, and the Log button.
///
/// Changes show at once and go to the phone as one exact value once the
/// crown rests (`.setValues`), not as a stream of steps. Log always sends
/// the values on screen, so the set is logged exactly as shown — even if
/// the phone's copy changed a moment ago.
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
            header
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
            giveCrownDefaultFocus()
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

    /// "Set 2 of 4 · target 185 × 8", "Set 3 of 3 · 5+ reps" on a 5/3/1 "+"
    /// set, or — on a lift with nothing prescribed — a tap to start from the
    /// last weight used.
    @ViewBuilder
    private var header: some View {
        if let last = state.lastUsedWeight, !isBodyweight, (shownWeight ?? 0) <= 0 {
            Button {
                focus = .weight
                crownWeight = last
            } label: {
                Text("\(state.setProgress) · use \(weightText(last)) \(state.weightUnit)")
                    .font(.caption2)
                    .foregroundStyle(WatchPalette.accent)
            }
            .buttonStyle(.plain)
        } else if state.isAMRAP {
            Text("\(state.setProgress) · \(state.goalReps)+ · max reps")
                .font(.caption2)
                .foregroundStyle(WatchPalette.accent)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        } else {
            Text(headerDetail)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
    }

    private var headerDetail: String {
        guard state.goalReps > 0 else { return state.setProgress }
        let goal = state.goalWeight.map { "\(weightText($0)) × \(state.goalReps)" } ?? "\(state.goalReps) reps"
        return "\(state.setProgress) · target \(goal)"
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

    /// On a "+" set the button reads "× 5+" until the reps are changed — the
    /// prescribed number is the minimum, not the answer.
    private var logLabel: String {
        let plus = state.isAMRAP && draftReps == nil && shownReps == state.goalReps ? "+" : ""
        if let weight = shownWeight { return "Log \(weightText(weight)) × \(shownReps)\(plus)" }
        return "Log \(shownReps)\(plus) reps"
    }

    private func log() {
        commitTask?.cancel()
        phone.send(.logSet, weight: isBodyweight ? nil : shownWeight, reps: shownReps)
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
            giveCrownDefaultFocus()
            return
        }
        if let draftWeight, draftWeight == new.weight { self.draftWeight = nil }
        if let draftReps, draftReps == new.reps { self.draftReps = nil }
        if draftWeight == nil, draftReps == nil { sync(to: new) }
    }

    /// Weight takes the crown (reps on a bodyweight lift). Set a beat after
    /// the screen appears: set at once, it was lost when the app launched
    /// straight into a workout.
    private func giveCrownDefaultFocus() {
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(150))
            focus = isBodyweight ? .reps : .weight
        }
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
                $reps, from: 0, through: 100, by: 1,
                sensitivity: .low, isContinuous: false, isHapticFeedbackEnabled: true
            )
        }
    }
}

// MARK: - Rest

/// Between sets: the countdown, what's next, how hard the last set was,
/// +30 s and Skip.
private struct RestView: View {
    let state: WatchWorkoutState
    let restEnd: Date
    var phone: PhoneLink

    @State private var confirmFinish = false

    var body: some View {
        ScrollView {
            VStack(spacing: 4) {
                Text(timerInterval: Date.now...restEnd, countsDown: true)
                    .font(.system(size: 40, weight: .light))
                    .monospacedDigit()
                    .foregroundStyle(WatchPalette.accent)
                Text(nextLine)
                    .font(.footnote)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                if let last = lastLine {
                    Text(last)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                if state.awaitingRating {
                    Text("How hard was that set?")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .padding(.top, 4)
                    HStack(spacing: 3) {
                        ForEach(6...10, id: \.self) { rpe in
                            Button("\(rpe)") { phone.send(.rate, rpe: Double(rpe)) }
                                .font(.footnote.weight(.semibold))
                                .frame(maxWidth: .infinity, minHeight: 30)
                                .background(RoundedRectangle(cornerRadius: 8).fill(.white.opacity(0.14)))
                                .buttonStyle(.plain)
                        }
                    }
                    Text("6 easy · 8 two left · 10 max")
                        .font(.system(size: 10))
                        .foregroundStyle(.tertiary)
                }

                HStack(spacing: 6) {
                    Button("+30 s") { phone.send(.addRest) }
                    Button("Skip") { phone.send(.skipRest) }
                }
                .buttonStyle(.bordered)
                .font(.footnote)
                .disabled(phone.isSending)
                .padding(.top, 6)

                // Resting after the very last set: nothing left but finishing.
                if state.setKind != .working, !state.canGoNext {
                    Button("Finish workout") { confirmFinish = true }
                        .tint(WatchPalette.accent)
                        .buttonStyle(.borderedProminent)
                        .font(.footnote)
                        .padding(.top, 4)
                }
            }
            .padding(.horizontal, 4)
        }
        .confirmationDialog("Finish workout?", isPresented: $confirmFinish, titleVisibility: .visible) {
            Button("Finish") { phone.send(.finishWorkout) }
            Button("Keep going", role: .cancel) {}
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

    /// "Next: Set 2 of 5 · 185 × 10", or the next exercise once this one is done.
    private var nextLine: String {
        guard state.setKind == .working else {
            return state.nextExerciseName.map { "Next: \($0)" } ?? "Last exercise done"
        }
        var line = "Next: \(state.setProgress)"
        if state.reps > 0 {
            let set = state.weight.map { "\(weightText($0)) × \(state.reps)" } ?? "\(state.reps) reps"
            line += " · \(set)\(state.isAMRAP ? "+" : "")"
        }
        return line
    }

    private var lastLine: String? {
        guard state.setKind == .working, let reps = state.lastReps else { return nil }
        let set = state.lastWeight.map { "\(weightText($0)) × \(reps)" } ?? "\(reps) reps"
        return "Last time \(set)"
    }
}

// MARK: - Records and the end

/// A record set on the set just logged — the moment the lifter is looking
/// at their wrist.
private struct PRCard: View {
    let pr: WatchWorkoutState.WatchPR
    let dismiss: () -> Void

    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: "trophy.fill")
                .font(.system(size: 30))
                .foregroundStyle(.yellow)
            Text(pr.title)
                .font(.headline)
            Text(pr.value)
                .font(.system(size: 22, weight: .light))
                .minimumScaleFactor(0.6)
                .lineLimit(1)
            if let delta = pr.delta {
                Text(delta)
                    .font(.footnote)
                    .foregroundStyle(.green)
            }
            Button("Nice", action: dismiss)
                .tint(WatchPalette.accent)
                .buttonStyle(.borderedProminent)
        }
        .onAppear {
            WKInterfaceDevice.current().play(.success)
            Task {
                try? await Task.sleep(for: .milliseconds(300))
                WKInterfaceDevice.current().play(.success)
            }
        }
    }
}

/// After the finish: what the Watch measured.
private struct SummaryView: View {
    let summary: PhoneLink.FinishedSummary
    let done: () -> Void

    var body: some View {
        ScrollView {
            VStack(spacing: 6) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 28))
                    .foregroundStyle(WatchPalette.accent)
                Text("Workout saved")
                    .font(.headline)
                Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 4) {
                    if let duration = summary.duration {
                        stat("Time", Duration.seconds(duration).formatted(.units(allowed: [.hours, .minutes], width: .abbreviated)))
                    }
                    stat("Sets", "\(summary.sets)")
                    if let bpm = summary.averageHeartRate {
                        stat("Avg heart rate", "\(Int(bpm.rounded())) bpm")
                    }
                    if let kcal = summary.activeCalories, kcal > 0 {
                        stat("Calories", "\(Int(kcal.rounded())) kcal")
                    }
                }
                .font(.footnote)
                Button("Done", action: done)
                    .buttonStyle(.bordered)
                    .padding(.top, 4)
            }
        }
    }

    private func stat(_ label: String, _ value: String) -> some View {
        GridRow {
            Text(label).foregroundStyle(.secondary)
            Text(value).monospacedDigit()
        }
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
