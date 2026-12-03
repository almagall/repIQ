import SwiftUI

/// Typing a weight or rep count in the logger: a keypad with the value large,
/// live plates for a barbell, and one-tap picks (last set, last time, the
/// empty bar). Replaces the system alert with a text field, which covered the
/// screen and offered nothing but the keyboard.
struct NumberPadSheet: View {
    enum Kind { case weight, reps }

    struct QuickPick: Identifiable {
        let value: Double
        let label: String
        var id: String { "\(label)-\(value)" }
    }

    let kind: Kind
    let title: String
    let initial: Double
    let showsPlates: Bool
    let quickPicks: [QuickPick]
    let onDone: (Double) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var text: String = ""
    @State private var replaceOnType = true

    private var unit: String { WeightUnit.current.symbol }
    private var value: Double? { Double(text.replacingOccurrences(of: ",", with: ".")) }

    var body: some View {
        VStack(spacing: RQSpacing.md) {
            HStack {
                Text(title)
                    .font(RQTypography.subheadline)
                    .foregroundColor(RQColors.textSecondary)
                Spacer()
                Button("Done") { commit() }
                    .font(RQTypography.headline)
                    .foregroundColor(RQColors.accentInk)
                    .disabled(value == nil)
            }
            .padding(.top, RQSpacing.lg)

            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(text.isEmpty ? "0" : text)
                    .font(RQFont.outfit(56, .light, relativeTo: .largeTitle))
                    .monospacedDigit()
                    .foregroundColor(text.isEmpty ? RQColors.textTertiary : RQColors.textPrimary)
                Text(kind == .weight ? unit : "reps")
                    .font(RQTypography.headline)
                    .foregroundColor(RQColors.textSecondary)
            }
            .accessibilityElement(children: .combine)

            // Space is reserved whether or not there are plates to draw, so
            // the keypad never moves under a finger mid-entry (typing "185"
            // passes through 1 and 18, which are below the bar).
            if showsPlates {
                Group {
                    if let value, value > WeightUnit.current.barWeight {
                        // Sized to its content so it centres (it ends in a Spacer).
                        PlateBreakdownView(weight: value).fixedSize()
                    } else {
                        Color.clear
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 48, maxHeight: 48)
            }

            if !quickPicks.isEmpty {
                HStack(spacing: RQSpacing.sm) {
                    ForEach(quickPicks) { pick in
                        Button {
                            text = format(pick.value)
                            replaceOnType = true
                        } label: {
                            VStack(spacing: 2) {
                                Text(format(pick.value))
                                    .font(RQTypography.headline)
                                    .foregroundColor(RQColors.textPrimary)
                                Text(pick.label)
                                    .font(RQTypography.caption)
                                    .foregroundColor(RQColors.textSecondary)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, RQSpacing.sm)
                            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white.opacity(0.06)))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: RQSpacing.sm), count: 3), spacing: RQSpacing.sm) {
                ForEach(["1", "2", "3", "4", "5", "6", "7", "8", "9", kind == .weight ? "." : "", "0", "⌫"], id: \.self) { key in
                    if key.isEmpty {
                        Color.clear.frame(height: 52)
                    } else {
                        Button { press(key) } label: {
                            Group {
                                if key == "⌫" {
                                    Image(systemName: "delete.left").font(.system(size: 20))
                                } else {
                                    Text(key).font(RQFont.outfit(26, .regular, relativeTo: .title))
                                }
                            }
                            .foregroundColor(RQColors.textPrimary)
                            .frame(maxWidth: .infinity, minHeight: 52)
                            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.white.opacity(0.07)))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(key == "⌫" ? "Delete" : key)
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, RQSpacing.screenHorizontal)
        .presentationDetents([.height(showsPlates ? 600 : 540)])
        .presentationDragIndicator(.visible)
        .presentationBackground(RQColors.surfacePrimary)
        .onAppear { text = initial > 0 ? format(initial) : "" }
    }

    /// The first key replaces the starting value, so typing "185" over 160
    /// gives 185 rather than 160185.
    private func press(_ key: String) {
        if key == "⌫" {
            replaceOnType = false
            if !text.isEmpty { text.removeLast() }
            return
        }
        if replaceOnType { text = ""; replaceOnType = false }
        if key == ".", text.contains(".") { return }
        guard text.count < 6 else { return }
        text += (key == "." && text.isEmpty) ? "0." : key
    }

    private func commit() {
        guard let value else { return }
        onDone(kind == .reps ? value.rounded() : value)
        dismiss()
    }

    private func format(_ value: Double) -> String {
        value.truncatingRemainder(dividingBy: 1) == 0 ? String(format: "%.0f", value) : String(format: "%.1f", value)
    }
}

/// Correcting a logged set — weight, reps, RPE — without un-logging it.
/// Removing it is here too, behind a confirmation.
struct LoggedSetEditSheet: View {
    let title: String
    let usesLoad: Bool
    let fineStep: Double
    let initialWeight: Double
    let initialReps: Int
    let initialRPE: Double?
    let onSave: (Double, Int, Double?) -> Void
    let onRemove: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var weight: Double = 0
    @State private var reps: Int = 0
    @State private var rpe: Double?
    @State private var confirmRemove = false

    var body: some View {
        VStack(alignment: .leading, spacing: RQSpacing.lg) {
            HStack {
                Text(title)
                    .font(RQTypography.headline)
                    .foregroundColor(RQColors.textPrimary)
                Spacer()
                Button("Save") {
                    onSave(weight, reps, rpe)
                    dismiss()
                }
                .font(RQTypography.headline)
                .foregroundColor(RQColors.accentInk)
            }
            .padding(.top, RQSpacing.lg)

            if usesLoad {
                editRow("Weight", value: "\(format(weight)) \(WeightUnit.current.symbol)",
                        minus: { weight = max(0, weight - fineStep) }, plus: { weight += fineStep })
            }
            editRow("Reps", value: "\(reps)", minus: { reps = max(0, reps - 1) }, plus: { reps += 1 })

            VStack(alignment: .leading, spacing: RQSpacing.sm) {
                Text("How hard was it?")
                    .font(RQTypography.subheadline)
                    .foregroundColor(RQColors.textSecondary)
                RPEChips(selected: rpe) { rpe = $0 == rpe ? nil : $0 }
            }

            Button(role: .destructive) { confirmRemove = true } label: {
                Text("Remove this set")
                    .font(RQTypography.callout)
                    .foregroundColor(RQColors.stateBacking)
                    .frame(maxWidth: .infinity)
            }
            .padding(.top, RQSpacing.xs)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, RQSpacing.screenHorizontal)
        .presentationDetents([.height(usesLoad ? 430 : 360)])
        .presentationDragIndicator(.visible)
        .presentationBackground(RQColors.surfacePrimary)
        .onAppear {
            weight = initialWeight
            reps = initialReps
            rpe = initialRPE
        }
        .alert("Remove this set?", isPresented: $confirmRemove) {
            Button("Remove", role: .destructive) {
                onRemove()
                dismiss()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("It's taken out of this workout's record.")
        }
    }

    private func editRow(_ label: String, value: String, minus: @escaping () -> Void, plus: @escaping () -> Void) -> some View {
        HStack {
            Text(label)
                .font(RQTypography.subheadline)
                .foregroundColor(RQColors.textSecondary)
                .frame(width: 64, alignment: .leading)
            Text(value)
                .font(RQTypography.numbers)
                .monospacedDigit()
                .foregroundColor(RQColors.textPrimary)
            Spacer()
            RepeatStepButton(systemName: "minus", action: minus)
            RepeatStepButton(systemName: "plus", action: plus)
        }
    }

    private func format(_ value: Double) -> String {
        value.truncatingRemainder(dividingBy: 1) == 0 ? String(format: "%.0f", value) : String(format: "%.1f", value)
    }
}

/// RPE as five large buttons, 6–10, each with the reps it leaves in the tank.
/// Below 6 is rarely what a working set feels like; a set that easy rates 6.
struct RPEChips: View {
    let selected: Double?
    let onSelect: (Double) -> Void

    var body: some View {
        HStack(spacing: RQSpacing.sm) {
            ForEach(6...10, id: \.self) { value in
                let isOn = selected.map { Int($0) == value } ?? false
                Button { onSelect(Double(value)) } label: {
                    VStack(spacing: 1) {
                        Text("\(value)")
                            .font(RQFont.outfit(20, isOn ? .medium : .regular, relativeTo: .title3))
                        Text(value == 10 ? "max" : "\(10 - value) left")
                            .font(RQTypography.caption)
                            .foregroundColor(isOn ? RQColors.accentInk : RQColors.textTertiary)
                    }
                    .foregroundColor(isOn ? RQColors.accentInk : RQColors.textPrimary)
                    .frame(maxWidth: .infinity, minHeight: 52)
                    .background(
                        RoundedRectangle(cornerRadius: 13, style: .continuous)
                            .fill(isOn ? RQColors.accent.opacity(0.15) : Color.clear)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 13, style: .continuous)
                            .strokeBorder(isOn ? RQColors.accentLight : Color.white.opacity(0.12), lineWidth: 1)
                    )
                }
                .buttonStyle(.plain)
                .accessibilityLabel("RPE \(value)")
            }
        }
    }
}

/// A round stepper that repeats while held, speeding up the longer it's held,
/// so getting from an empty bar to a working weight isn't twenty taps. A
/// quick tap steps once.
struct RepeatStepButton: View {
    var label: String?
    var systemName: String?
    let action: () -> Void

    @State private var isDown = false
    @State private var repeated = false
    @State private var repeater: Task<Void, Never>?

    var body: some View {
        Group {
            if let systemName {
                Image(systemName: systemName)
                    .font(.system(size: 15, weight: .semibold))
            } else {
                Text(label ?? "")
                    .font(RQFont.outfit(13, .medium, relativeTo: .footnote))
            }
        }
        .foregroundColor(RQColors.textPrimary)
        .frame(width: 46, height: 46)
        .background(Circle().fill(Color.white.opacity(isDown ? 0.16 : 0.07)))
        .contentShape(Circle())
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { _ in
                    guard !isDown else { return }
                    isDown = true
                    repeated = false
                    startAfterDelay()
                }
                .onEnded { _ in
                    stop()
                    if !repeated { action() }
                    isDown = false
                }
        )
        .accessibilityElement()
        .accessibilityLabel(label ?? (systemName == "plus" ? "Increase" : "Decrease"))
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { action() }
        .onDisappear(perform: stop)
    }

    private func startAfterDelay() {
        stop()
        repeater = Task { @MainActor in
            try? await Task.sleep(for: .seconds(0.4))
            var interval = 0.16
            while !Task.isCancelled {
                repeated = true
                action()
                UISelectionFeedbackGenerator().selectionChanged()
                try? await Task.sleep(for: .seconds(interval))
                interval = max(0.05, interval * 0.85)
            }
        }
    }

    private func stop() {
        repeater?.cancel()
        repeater = nil
    }
}
