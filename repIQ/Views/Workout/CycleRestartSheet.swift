import SwiftUI
import Supabase

/// Restart a program's 5/3/1 cycle on every day. Every 5/3/1 lift goes back
/// to the 5s week; which lifts also drop 10% is the lifter's pick — all of
/// them, a whole day, or single lifts (a 5/3/1 lift's training max, any
/// other lift's next target on that day). A confirmation screen lists every
/// change before anything is queued (`CycleRestartService`).
///
/// Opened from the start sheet, where days are picked, and from inside a
/// workout (`workout` set: the workout menu, or the welcome-back prompt),
/// where it also says what happens to today's lifts.
struct CycleRestartSheet: View {
    let template: Template
    /// The workout in progress, when opened from inside one.
    var workout: ActiveWorkoutViewModel?

    @Environment(\.dismiss) private var dismiss
    @Environment(WorkoutCoordinator.self) private var coordinator
    @State private var inputs: CycleRestart.Inputs?
    @State private var lowering: Set<String> = []
    @State private var confirming = false
    @State private var applied = false

    private let service = CycleRestartService()
    private var unit: String { WeightUnit.current.symbol }

    private var days: [CycleRestart.DayChoices] { inputs.map(CycleRestart.choices) ?? [] }
    private var available: Set<String> { days.reduce(into: Set<String>()) { $0.formUnion($1.availableKeys) } }
    private var plan: CycleRestart.Plan? { inputs.map { CycleRestart.plan($0, lowering: lowering) } }
    private var blocked: Bool { workout == nil && coordinator.isActive }

    var body: some View {
        NavigationStack {
            Group {
                if inputs == nil {
                    ProgressView()
                        .progressViewStyle(CircularProgressViewStyle(tint: RQColors.accent))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    chooseScreen
                }
            }
            .rqScreenBackground()
            .navigationTitle("Restart 5/3/1 cycle")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .foregroundColor(RQColors.textSecondary)
                }
            }
            .navigationDestination(isPresented: $confirming) {
                if let plan { confirmScreen(plan) }
            }
            .task { await load() }
        }
    }

    private func load() async {
        // Coming back from the confirmation screen re-runs the task; the
        // lifter's picks must survive it.
        guard inputs == nil, let userId = supabase.auth.currentUser?.id else { return }
        let loaded = await service.inputs(userId: userId, days: template.workoutDays ?? [])
        inputs = loaded
        // Everything that can be lowered starts picked: after time off, the
        // usual choice is the whole program 10% lighter.
        lowering = CycleRestart.choices(loaded).reduce(into: Set<String>()) { $0.formUnion($1.availableKeys) }
    }

    // MARK: - Choose

    private var chooseScreen: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: RQSpacing.lg) {
                Text("Every 5/3/1 lift in \(template.name) goes back to the 5s week, on every day. Pick which lifts also start 10% lighter.")
                    .font(RQTypography.subheadline)
                    .foregroundColor(RQColors.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)

                Button {
                    toggle(available)
                } label: {
                    HStack(spacing: RQSpacing.sm) {
                        checkbox(state(of: available))
                        Text("Lower every lift 10%")
                            .font(RQTypography.callout)
                            .foregroundColor(RQColors.textPrimary)
                        Spacer()
                        Text("\(lowering.intersection(available).count) of \(available.count)")
                            .font(RQTypography.footnote)
                            .monospacedDigit()
                            .foregroundColor(RQColors.textSecondary)
                    }
                    .padding(RQSpacing.md)
                    .rqGlass(radius: 18)
                }
                .buttonStyle(.plain)
                .disabled(available.isEmpty)

                ForEach(days) { day in
                    dayCard(day)
                }

                if let workout {
                    todayCard(workout.cycleRestartToday)
                }
                if blocked {
                    Text("Finish or discard the workout in progress first.")
                        .font(RQTypography.footnote)
                        .foregroundColor(RQColors.stateHolding)
                }

                Button("Review changes") { confirming = true }
                    .buttonStyle(.rqPrimary)
                    .disabled(plan?.isEmpty != false || blocked)
                if plan?.isEmpty == true {
                    Text("No 5/3/1 lift here has a training max yet. Each one sets it the first time it's logged and starts at the 5s week anyway.")
                        .font(RQTypography.footnote)
                        .foregroundColor(RQColors.textSecondary)
                }
            }
            .padding(.horizontal, RQSpacing.screenHorizontal)
            .padding(.top, RQSpacing.md)
            .padding(.bottom, RQSpacing.xxl)
        }
    }

    private func dayCard(_ day: CycleRestart.DayChoices) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                toggle(day.availableKeys)
            } label: {
                HStack(spacing: RQSpacing.sm) {
                    checkbox(state(of: day.availableKeys))
                    Text(day.name)
                        .font(RQTypography.headline)
                        .foregroundColor(RQColors.textPrimary)
                    Spacer()
                }
                .padding(.vertical, RQSpacing.md)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(day.availableKeys.isEmpty)

            ForEach(day.choices) { choice in
                Rectangle().fill(RQColors.glassDivider).frame(height: 1)
                Button {
                    toggle([choice.key])
                } label: {
                    choiceRow(choice)
                }
                .buttonStyle(.plain)
                .disabled(!choice.isAvailable)
            }
        }
        .padding(.horizontal, RQSpacing.md)
        .rqGlass(radius: 18)
    }

    private func choiceRow(_ choice: CycleRestart.Choice) -> some View {
        let on = lowering.contains(choice.key)
        return HStack(alignment: .firstTextBaseline, spacing: RQSpacing.sm) {
            checkbox(choice.isAvailable ? (on ? .on : .off) : .unavailable)
                .padding(.leading, RQSpacing.lg)
            VStack(alignment: .leading, spacing: 2) {
                Text(choice.name)
                    .font(RQTypography.callout)
                    .foregroundColor(choice.isAvailable ? RQColors.textPrimary : RQColors.textTertiary)
                Text(detail(choice, lowered: on))
                    .font(RQTypography.caption)
                    .monospacedDigit()
                    .foregroundColor(on ? RQColors.stateHolding : RQColors.textTertiary)
            }
            Spacer()
        }
        .padding(.vertical, RQSpacing.sm)
        .contentShape(Rectangle())
    }

    private func detail(_ choice: CycleRestart.Choice, lowered: Bool) -> String {
        switch choice.kind {
        case .trainingMax(let current, let new):
            return lowered
                ? "Training max \(format(current)) → \(format(new)) \(unit)"
                : "Training max \(format(current)) \(unit), unchanged"
        case .target(let current, let new):
            return lowered
                ? "Next time \(prescription(current)) → \(prescription(new))"
                : "Next time \(prescription(current)), unchanged"
        case .unavailable(let reason):
            return reason
        }
    }

    // MARK: - Confirm

    private func confirmScreen(_ plan: CycleRestart.Plan) -> some View {
        let loweredLifts = plan.lifts.filter(\.lowersTrainingMax)
        let unchanged = available.count - lowering.intersection(available).count
        return ScrollView {
            VStack(alignment: .leading, spacing: RQSpacing.lg) {
                VStack(alignment: .leading, spacing: RQSpacing.xs) {
                    Text("Restart the cycle?")
                        .font(RQTypography.title2)
                        .foregroundColor(RQColors.textPrimary)
                    Text("\(listed(plan.lifts.map(\.name))) go\(plan.lifts.count == 1 ? "es" : "") back to the 5s week on every day.")
                        .font(RQTypography.subheadline)
                        .foregroundColor(RQColors.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if !plan.skippedNames.isEmpty {
                        Text("\(listed(plan.skippedNames)) \(plan.skippedNames.count == 1 ? "has" : "have") no training max yet and will start at the 5s week when first logged.")
                            .font(RQTypography.caption)
                            .foregroundColor(RQColors.textTertiary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                VStack(alignment: .leading, spacing: 0) {
                    Text(loweredLifts.isEmpty && plan.eases.isEmpty ? "Nothing is lowered" : "Lowered 10%")
                        .font(RQTypography.footnote)
                        .foregroundColor(RQColors.textSecondary)
                        .padding(.vertical, RQSpacing.sm)
                    ForEach(loweredLifts) { lift in
                        Rectangle().fill(RQColors.glassDivider).frame(height: 1)
                        summaryRow(lift.name, "Training max", "\(format(lift.trainingMax)) → \(format(lift.newTrainingMax)) \(unit)")
                    }
                    ForEach(plan.eases) { ease in
                        Rectangle().fill(RQColors.glassDivider).frame(height: 1)
                        summaryRow(ease.name, ease.dayName, "\(prescription(ease.from)) → \(prescription(ease.to))")
                    }
                }
                .padding(.horizontal, RQSpacing.md)
                .padding(.bottom, RQSpacing.xs)
                .rqGlass(radius: 18)

                if unchanged > 0 {
                    Text("\(unchanged) other lift\(unchanged == 1 ? " keeps its" : "s keep their") current target\(unchanged == 1 ? "" : "s").")
                        .font(RQTypography.footnote)
                        .foregroundColor(RQColors.textSecondary)
                }
                if let workout {
                    todayCard(workout.cycleRestartToday)
                }

                VStack(spacing: RQSpacing.sm) {
                    Button(applied ? "Cycle restarted" : "Restart cycle") { confirm(plan) }
                        .buttonStyle(.rqPrimary)
                        .disabled(applied || blocked)
                    Button("Go back") { confirming = false }
                        .buttonStyle(.rqOutline)
                        .disabled(applied)
                }
            }
            .padding(.horizontal, RQSpacing.screenHorizontal)
            .padding(.top, RQSpacing.md)
            .padding(.bottom, RQSpacing.xxl)
        }
        .rqScreenBackground()
        .navigationTitle("Confirm")
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(applied)
    }

    private func confirm(_ plan: CycleRestart.Plan) {
        guard let userId = supabase.auth.currentUser?.id else { return }
        if let workout {
            workout.restartCycle(plan)
        } else {
            service.apply(plan, userId: userId)
        }
        applied = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { dismiss() }
    }

    private func summaryRow(_ name: String, _ caption: String, _ change: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(name)
                    .font(RQTypography.callout)
                    .foregroundColor(RQColors.textPrimary)
                Text(caption)
                    .font(RQTypography.caption)
                    .foregroundColor(RQColors.textTertiary)
            }
            Spacer()
            Text(change)
                .font(RQTypography.callout)
                .monospacedDigit()
                .foregroundColor(RQColors.stateHolding)
        }
        .padding(.vertical, RQSpacing.sm)
    }

    /// Today's 5/3/1 lifts: switched now, or restarted when the workout ends.
    @ViewBuilder
    private func todayCard(_ today: (now: [String], afterFinish: [String])) -> some View {
        if !today.now.isEmpty || !today.afterFinish.isEmpty {
            VStack(alignment: .leading, spacing: RQSpacing.xs) {
                Text("Today")
                    .font(RQTypography.footnote)
                    .foregroundColor(RQColors.textSecondary)
                if !today.now.isEmpty {
                    Text("\(listed(today.now)) switch\(today.now.count == 1 ? "es" : "") to the 5s week now.")
                        .font(RQTypography.callout)
                        .foregroundColor(RQColors.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if !today.afterFinish.isEmpty {
                    Text("\(listed(today.afterFinish)) keep\(today.afterFinish.count == 1 ? "s" : "") the sets you've logged; \(today.afterFinish.count == 1 ? "its" : "their") cycle restarts when you finish.")
                        .font(RQTypography.callout)
                        .foregroundColor(RQColors.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Text("Other lifts picked here drop 10% on the sets you haven't logged.")
                    .font(RQTypography.caption)
                    .foregroundColor(RQColors.textTertiary)
            }
            .padding(RQSpacing.md)
            .frame(maxWidth: .infinity, alignment: .leading)
            .rqGlass(radius: 18, highlighted: true)
        }
    }

    // MARK: - Checkboxes

    private enum CheckState { case on, off, mixed, unavailable }

    private func state(of keys: Set<String>) -> CheckState {
        guard !keys.isEmpty else { return .unavailable }
        let picked = lowering.intersection(keys).count
        return picked == keys.count ? .on : picked == 0 ? .off : .mixed
    }

    /// All on → all off; otherwise all on.
    private func toggle(_ keys: Set<String>) {
        if keys.isSubset(of: lowering) { lowering.subtract(keys) } else { lowering.formUnion(keys) }
    }

    private func checkbox(_ state: CheckState) -> some View {
        let name: String = switch state {
        case .on: "checkmark.square.fill"
        case .mixed: "minus.square.fill"
        case .off, .unavailable: "square"
        }
        return Image(systemName: name)
            .font(.system(size: 18))
            .foregroundColor(state == .on || state == .mixed ? RQColors.accent : RQColors.textTertiary)
            .opacity(state == .unavailable ? 0.4 : 1)
    }

    // MARK: - Formatting

    private func format(_ weight: Double) -> String { WaveProgression.format(weight) }

    private func prescription(_ target: ProgressionTarget) -> String {
        "\(format(target.targetWeight)) × \(min(target.targetRepsLow, target.targetRepsHigh))"
    }

    private func listed(_ names: [String]) -> String {
        switch names.count {
        case 0: return ""
        case 1: return names[0]
        default: return names.dropLast().joined(separator: ", ") + " and " + names.last!
        }
    }
}
