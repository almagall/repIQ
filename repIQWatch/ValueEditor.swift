import SwiftUI
import WatchKit

/// One value — weight or reps — given the whole screen. Two ways in, both
/// sized for a tired hand:
/// - **Step**: the value large, the Digital Crown on it, and two half-width
///   − / + buttons. For a change of a few steps.
/// - **Keypad**: a full number pad. For a jump the crown would take long
///   over (0 → 105), or a weight off the usual steps. The first key replaces
///   the value, as on the phone's number pad.
///
/// Nothing reaches the phone until Done; closing the sheet leaves the value
/// as it was.
struct ValueEditor: View {
    enum Field: String, Identifiable {
        case weight, reps
        var id: String { rawValue }
    }

    let field: Field
    let initial: Double
    let step: Double
    let unit: String
    /// The last weight used on this lift, offered when there's no value yet.
    let suggestion: Double?
    let done: (Double) -> Void

    @State private var value: Double
    @State private var typing = false
    /// Keypad text; empty until the first key, which replaces the value.
    @State private var typed = ""
    @FocusState private var crownFocused: Bool

    init(field: Field, initial: Double, step: Double, unit: String, suggestion: Double?,
         done: @escaping (Double) -> Void) {
        self.field = field
        self.initial = initial
        self.step = step
        self.unit = unit
        self.suggestion = suggestion
        self.done = done
        _value = State(initialValue: initial)
    }

    private var range: ClosedRange<Double> { field == .weight ? 0...2000 : 0...100 }

    var body: some View {
        // A container, not a Group: a Group hands `onAppear` to each child,
        // so switching to the keypad reset the value to where it started.
        VStack {
            if typing { keypad } else { stepper }
        }
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button {
                    done(clamped(typing ? (Double(typed) ?? value) : value))
                } label: {
                    Image(systemName: "checkmark")
                }
                .handGestureShortcut(.primaryAction)
            }
        }
        .onAppear { crownFocused = true }
    }

    // MARK: Step

    private var stepper: some View {
        VStack(spacing: 6) {
            VStack(spacing: -4) {
                Text(display(value))
                    .font(.system(size: 44, weight: .regular))
                    .monospacedDigit()
                    .minimumScaleFactor(0.5)
                    .lineLimit(1)
                    .foregroundStyle(WatchPalette.accent)
                Text(unit)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
            .focusable()
            .focused($crownFocused)
            .focusEffectDisabled()
            .digitalCrownRotation(
                $value, from: range.lowerBound, through: range.upperBound, by: step,
                sensitivity: field == .weight ? .medium : .low,
                isContinuous: false, isHapticFeedbackEnabled: true
            )

            HStack(spacing: 6) {
                stepButton("minus", by: -step)
                stepButton("plus", by: step)
            }

            HStack(spacing: 6) {
                if let suggestion, value <= 0 {
                    Button { value = suggestion } label: {
                        Text("Use \(display(suggestion))")
                            .lineLimit(1)
                            .minimumScaleFactor(0.6)
                    }
                    .font(.footnote)
                    .tint(WatchPalette.accent)
                }
                Button {
                    typed = ""
                    typing = true
                } label: {
                    Label("Keypad", systemImage: "circle.grid.3x3")
                        .font(.footnote)
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                }
            }
            .buttonStyle(.bordered)
        }
    }

    private func stepButton(_ symbol: String, by delta: Double) -> some View {
        Button {
            value = clamped(value + delta)
            WKInterfaceDevice.current().play(.click)
        } label: {
            Image(systemName: symbol)
                .font(.title3.weight(.semibold))
                .frame(maxWidth: .infinity, minHeight: 34, maxHeight: 52)
        }
        .buttonStyle(.bordered)
    }

    // MARK: Keypad

    private var keypad: some View {
        VStack(spacing: 3) {
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(typed.isEmpty ? display(value) : typed)
                    .font(.system(size: 26, weight: .regular))
                    .monospacedDigit()
                    .foregroundStyle(typed.isEmpty ? .secondary : WatchPalette.accent)
                Text(unit)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            ForEach([["1", "2", "3"], ["4", "5", "6"], ["7", "8", "9"]], id: \.self) { row in
                HStack(spacing: 3) { ForEach(row, id: \.self, content: key) }
            }
            HStack(spacing: 3) {
                // Reps are whole numbers; weight can take a half (2.5 kg plates).
                if field == .weight { key(".") } else { Color.clear.frame(maxWidth: .infinity) }
                key("0")
                key("⌫")
            }
        }
    }

    private func key(_ label: String) -> some View {
        Button {
            press(label)
        } label: {
            Text(label)
                .font(.title3.weight(.medium))
                .minimumScaleFactor(0.7)
                // Keys share the height there is: 4 rows fit the smallest Watch.
                .frame(maxWidth: .infinity, minHeight: 22, maxHeight: 40)
                .background(RoundedRectangle(cornerRadius: 8).fill(.white.opacity(0.14)))
        }
        .buttonStyle(.plain)
    }

    private func press(_ label: String) {
        switch label {
        case "⌫":
            if !typed.isEmpty { typed.removeLast() }
        case ".":
            guard !typed.contains(".") else { return }
            typed = (typed.isEmpty ? "0" : typed) + "."
        default:
            guard typed.count < 6 else { return }
            typed += label
        }
        WKInterfaceDevice.current().play(.click)
    }

    // MARK: Helpers

    private func clamped(_ v: Double) -> Double { min(max(v, range.lowerBound), range.upperBound) }

    private func display(_ v: Double) -> String {
        field == .reps ? "\(Int(v))" : weightText(v)
    }
}
