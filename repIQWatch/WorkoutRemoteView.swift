import SwiftUI
import WatchKit

/// Follows the workout on the iPhone. Two pages, the way Apple's own workout
/// apps lay them out: session controls on the left, the workout itself on
/// the right (shown first). The workout page gives a set the whole screen —
/// two large values and a large Log button that double tap also presses —
/// and editing a value opens a screen of its own.
struct WorkoutRemoteView: View {
    var phone: PhoneLink

    private enum Page: Hashable { case controls, workout }
    @State private var page: Page = .workout

    private var state: WatchWorkoutState { phone.state }

    var body: some View {
        Group {
            if !state.isActive {
                idle
            } else {
                TabView(selection: $page) {
                    ControlsPage(state: state, phone: phone) { page = .workout }
                        .tag(Page.controls)
                    workout
                        .tag(Page.workout)
                }
                .tabViewStyle(.page)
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
        // A new workout opens on the set, not on the controls.
        .onChange(of: state.sessionId) { page = .workout }
    }

    @ViewBuilder
    private var workout: some View {
        if let restEnd = state.restEndDate, restEnd > .now {
            RestView(state: state, restEnd: restEnd, phone: phone)
        } else {
            SetScreen(state: state, phone: phone)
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

// MARK: - Controls

/// The left page: everything that isn't logging the set in front of you —
/// undo, moving on, finishing. Kept off the set screen so its space goes to
/// the values and the Log button.
private struct ControlsPage: View {
    let state: WatchWorkoutState
    var phone: PhoneLink
    let backToWorkout: () -> Void

    var body: some View {
        ScrollView {
            VStack(spacing: 8) {
                if state.canUndo, let last = state.lastResult {
                    control("Undo \(last.components(separatedBy: " · ").first ?? last)",
                            symbol: "arrow.uturn.backward") {
                        phone.send(.undoLast)
                        backToWorkout()
                    }
                }
                if state.canGoNext, let next = state.nextExerciseName {
                    control(state.setKind == .other ? "Next: \(next)" : "Skip to \(next)",
                            symbol: "forward.end") {
                        phone.send(.nextExercise)
                        backToWorkout()
                    }
                }
                FinishButton(state: state, phone: phone, prominent: false)
            }
            .padding(.horizontal, 2)
        }
    }

    private func control(_ title: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .font(.body)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        }
        .buttonStyle(.bordered)
        .disabled(phone.isSending)
    }
}

/// Finish, with a confirmation — on the controls page, after an exercise's
/// last set, and after the last rest.
private struct FinishButton: View {
    let state: WatchWorkoutState
    var phone: PhoneLink
    var prominent: Bool

    @State private var confirm = false

    var body: some View {
        Button { confirm = true } label: {
            Label("Finish workout", systemImage: "flag.checkered")
                .font(prominent ? .headline : .body)
                .frame(maxWidth: .infinity, minHeight: prominent ? 48 : 44,
                       alignment: prominent ? .center : .leading)
        }
        .tint(prominent ? WatchPalette.accent : nil)
        .buttonStyle(prominent ? AnyPrimitiveButtonStyle(.borderedProminent) : AnyPrimitiveButtonStyle(.bordered))
        .disabled(phone.isSending)
        .confirmationDialog("Finish workout?", isPresented: $confirm, titleVisibility: .visible) {
            Button("Finish") { phone.send(.finishWorkout) }
            Button("Keep going", role: .cancel) {}
        } message: {
            Text(state.setsLogged == 1 ? "1 set logged." : "\(state.setsLogged) sets logged.")
        }
    }
}

/// Lets one button switch between two button styles.
private struct AnyPrimitiveButtonStyle: PrimitiveButtonStyle {
    private let make: (Configuration) -> AnyView
    init<S: PrimitiveButtonStyle>(_ style: S) { make = { AnyView(style.makeBody(configuration: $0)) } }
    func makeBody(configuration: Configuration) -> some View { make(configuration) }
}

// MARK: - Set

/// The workout page when not resting: the set to do, or what to do when
/// there's none.
private struct SetScreen: View {
    let state: WatchWorkoutState
    var phone: PhoneLink

    var body: some View {
        ScrollView {
            VStack(spacing: 4) {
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
                        Button { phone.send(.nextExercise) } label: {
                            Text("Next: \(next)")
                                .font(.headline)
                                .lineLimit(1)
                                .minimumScaleFactor(0.7)
                                .frame(maxWidth: .infinity, minHeight: 48)
                        }
                        .tint(WatchPalette.accent)
                        .buttonStyle(.borderedProminent)
                        .disabled(phone.isSending)
                        .handGestureShortcut(.primaryAction)
                        .padding(.top, 8)
                    } else {
                        FinishButton(state: state, phone: phone, prominent: true)
                            .padding(.top, 8)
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
            }
            .padding(.horizontal, 4)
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
}

/// The upcoming working set: weight and reps as two large tiles and a large
/// Log button (double tap presses it). Most sets need no change — they're
/// prefilled from the prescription — so the screen is built for logging,
/// and changing a value opens a screen of its own (`ValueEditor`): tap a
/// tile. The Digital Crown still turns the weight (reps on a bodyweight
/// lift) right here, for the common one-step change.
///
/// Changes show at once and go to the phone as one exact value. Log always
/// sends the values on screen, so the set is logged exactly as shown.
private struct SetEditor: View {
    let state: WatchWorkoutState
    var phone: PhoneLink

    @FocusState private var crownOnTile: Bool
    @State private var crownValue: Double = 0
    /// Dialed in here, not yet confirmed by the phone.
    @State private var draftWeight: Double?
    @State private var draftReps: Int?
    @State private var commitTask: Task<Void, Never>?
    @State private var editing: ValueEditor.Field?

    private var isBodyweight: Bool { state.weight == nil }
    private var shownWeight: Double? { isBodyweight ? nil : (draftWeight ?? state.weight) }
    private var shownReps: Int { draftReps ?? state.reps }
    private var step: Double { state.weightStep > 0 ? state.weightStep : 5 }

    var body: some View {
        VStack(spacing: 5) {
            header
            HStack(spacing: 6) {
                if !isBodyweight {
                    tile(weightText(shownWeight), unit: state.weightUnit, crown: true) { editing = .weight }
                }
                tile("\(shownReps)\(plusMark)", unit: "reps", crown: isBodyweight) { editing = .reps }
            }
            Button(action: log) {
                Text(logLabel)
                    .font(.headline)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .frame(maxWidth: .infinity, minHeight: 46)
            }
            .tint(WatchPalette.accent)
            .buttonStyle(.borderedProminent)
            .disabled(phone.isSending || !canLog)
            // Pinch twice to log: no tap, so wet or gloved fingers work.
            .handGestureShortcut(.primaryAction)
        }
        .onAppear {
            sync(to: state)
            giveCrownFocus()
        }
        .onChange(of: state) { old, new in reconcile(old: old, new: new) }
        .onChange(of: crownValue) { _, value in
            if isBodyweight {
                let reps = Int(value)
                guard reps != shownReps else { return }
                draftReps = reps
            } else {
                guard value != shownWeight else { return }
                draftWeight = value
            }
            scheduleCommit()
        }
        .sheet(item: $editing) { field in
            ValueEditor(
                field: field,
                initial: field == .weight ? (shownWeight ?? 0) : Double(shownReps),
                step: field == .weight ? step : 1,
                unit: field == .weight ? state.weightUnit : "reps",
                suggestion: field == .weight ? state.lastUsedWeight : nil
            ) { value in
                editing = nil
                apply(field, value)
            }
        }
    }

    /// "Set 2 of 4 · target 185 × 8", "Set 3 of 3 · 5+ · max reps" on a 5/3/1
    /// "+" set, then last time's numbers when there are any.
    @ViewBuilder
    private var header: some View {
        VStack(spacing: 0) {
            Text(headerDetail)
                .font(.caption2)
                .foregroundStyle(state.isAMRAP ? WatchPalette.accent : .secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            if let last = lastTime {
                Text(last)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }
        }
    }

    private var headerDetail: String {
        if state.isAMRAP { return "\(state.setProgress) · \(state.goalReps)+ · max reps" }
        guard state.goalReps > 0 else { return state.setProgress }
        let goal = state.goalWeight.map { "\(weightText($0)) × \(state.goalReps)" } ?? "\(state.goalReps) reps"
        return "\(state.setProgress) · target \(goal)"
    }

    private var lastTime: String? {
        guard let reps = state.lastReps else { return nil }
        let set = state.lastWeight.map { "\(weightText($0)) × \(reps)" } ?? "\(reps) reps"
        return "Last time \(set)"
    }

    /// A value tile: large number, unit under it, the whole tile a tap target.
    /// The tile the crown turns is outlined in the accent colour.
    private func tile(_ value: String, unit: String, crown: Bool, open: @escaping () -> Void) -> some View {
        let isCrown = crown && crownOnTile
        let content = VStack(spacing: -4) {
            Text(value)
                .font(.system(size: 30, weight: .regular))
                .monospacedDigit()
                .minimumScaleFactor(0.5)
                .lineLimit(1)
            Text(unit)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, minHeight: 58)
        .background(RoundedRectangle(cornerRadius: 14).fill(.white.opacity(0.1)))
        .overlay(RoundedRectangle(cornerRadius: 14)
            .strokeBorder(isCrown ? WatchPalette.accent : .clear, lineWidth: 1.5))
        .contentShape(RoundedRectangle(cornerRadius: 14))
        .onTapGesture(perform: open)

        return Group {
            if crown {
                content
                    .focusable()
                    .focused($crownOnTile)
                    .focusEffectDisabled()
                    .digitalCrownRotation(
                        $crownValue, from: 0, through: isBodyweight ? 100 : 2000, by: isBodyweight ? 1 : step,
                        sensitivity: isBodyweight ? .low : .medium, isContinuous: false,
                        isHapticFeedbackEnabled: true
                    )
            } else {
                content
            }
        }
    }

    /// "+" after the reps on a 5/3/1 "+" set until they're changed.
    private var plusMark: String {
        state.isAMRAP && draftReps == nil && shownReps == state.goalReps ? "+" : ""
    }

    private var canLog: Bool {
        shownReps > 0 && (isBodyweight || (shownWeight ?? 0) > 0)
    }

    private var logLabel: String {
        if let weight = shownWeight { return "Log \(weightText(weight)) × \(shownReps)\(plusMark)" }
        return "Log \(shownReps)\(plusMark) reps"
    }

    private func log() {
        guard canLog else { return }
        commitTask?.cancel()
        phone.send(.logSet, weight: isBodyweight ? nil : shownWeight, reps: shownReps)
    }

    /// A value from the editor goes to the phone at once.
    private func apply(_ field: ValueEditor.Field, _ value: Double) {
        switch field {
        case .weight: draftWeight = max(0, value)
        case .reps: draftReps = max(0, Int(value))
        }
        sync(crownOnly: true)
        commitTask?.cancel()
        phone.send(.setValues, weight: draftWeight, reps: draftReps) { ok in
            if !ok { drop() }
        }
        giveCrownFocus()
    }

    /// Sends the crown's value once it has rested a moment.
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
            giveCrownFocus()
            return
        }
        if let draftWeight, draftWeight == new.weight { self.draftWeight = nil }
        if let draftReps, draftReps == new.reps { self.draftReps = nil }
        if draftWeight == nil, draftReps == nil { sync(to: new) }
    }

    /// The crown's tile takes focus a beat after the screen appears: set at
    /// once, it was lost when the app launched straight into a workout.
    private func giveCrownFocus() {
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(150))
            crownOnTile = true
        }
    }

    private func drop() {
        commitTask?.cancel()
        draftWeight = nil
        draftReps = nil
        sync(to: state)
    }

    private func sync(to state: WatchWorkoutState) {
        let value = isBodyweight ? Double(state.reps) : (state.weight ?? 0)
        if crownValue != value { crownValue = value }
    }

    /// Lines the crown up with a value set elsewhere, without it counting as
    /// a crown turn.
    private func sync(crownOnly: Bool) {
        let value = isBodyweight ? Double(shownReps) : (shownWeight ?? 0)
        if crownValue != value { crownValue = value }
    }
}

// MARK: - Rest

/// Between sets: the countdown, how the last set went, what's next, how hard
/// it was, +30 s and Skip (double tap skips).
private struct RestView: View {
    let state: WatchWorkoutState
    let restEnd: Date
    var phone: PhoneLink

    var body: some View {
        ScrollView {
            VStack(spacing: 4) {
                Text(timerInterval: Date.now...restEnd, countsDown: true)
                    .font(.system(size: 40, weight: .light))
                    .monospacedDigit()
                    .foregroundStyle(WatchPalette.accent)
                if let result = state.lastResult {
                    Text(result)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(resultColor(result))
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
                Text(nextLine)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)

                if state.awaitingRating {
                    Text("How hard was that set?")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .padding(.top, 4)
                    HStack(spacing: 3) {
                        ForEach(6...10, id: \.self) { rpe in
                            Button("\(rpe)") { phone.send(.rate, rpe: Double(rpe)) }
                                .font(.body.weight(.semibold))
                                .frame(maxWidth: .infinity, minHeight: 36)
                                .background(RoundedRectangle(cornerRadius: 9).fill(.white.opacity(0.14)))
                                .buttonStyle(.plain)
                        }
                    }
                    Text("6 easy · 8 two left · 10 max")
                        .font(.system(size: 10))
                        .foregroundStyle(.tertiary)
                }

                HStack(spacing: 6) {
                    Button("+30 s") { phone.send(.addRest) }
                        .frame(minHeight: 44)
                    Button("Skip") { phone.send(.skipRest) }
                        .frame(minHeight: 44)
                        .handGestureShortcut(.primaryAction)
                }
                .buttonStyle(.bordered)
                .disabled(phone.isSending)
                .padding(.top, 6)

                // Resting after the very last set: nothing left but finishing.
                if state.setKind != .working, !state.canGoNext {
                    FinishButton(state: state, phone: phone, prominent: true)
                        .padding(.top, 4)
                }
            }
            .padding(.horizontal, 4)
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

    private func resultColor(_ result: String) -> Color {
        if result.contains("short") || result.contains("lighter") { return .orange }
        if result.contains("hit") || result.contains("+") { return .green }
        return .primary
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
                .handGestureShortcut(.primaryAction)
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
