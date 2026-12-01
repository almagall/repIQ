import SwiftUI

/// Profile → Available Weights. Which plates, bar and dumbbell step the user's
/// gym has, in their current unit. Every prescription, plate diagram and
/// logger stepper rounds to what's enabled here (`WeightUnit.loadGrid`).
struct AvailableWeightsView: View {
    let viewModel: ProfileViewModel

    @State private var settings = EquipmentSettings.current
    @State private var saveState: SaveState = .idle

    private enum SaveState: Equatable {
        case idle, saving, saved, savedLocallyOnly
    }

    private var unit: WeightUnit { WeightUnit.current }
    private var perUnit: EquipmentSettings.PerUnit { settings[unit] }

    var body: some View {
        ScrollView {
            VStack(spacing: RQSpacing.lg) {
                summaryCard
                platesCard
                barCard
                dumbbellCard
                saveStatus
            }
            .padding(.horizontal, RQSpacing.screenHorizontal)
            .padding(.vertical, RQSpacing.lg)
        }
        .background(RQColors.background.ignoresSafeArea())
        .navigationTitle("Available Weights")
        .navigationBarTitleDisplayMode(.inline)
    }

    // MARK: - Sections

    /// What the settings mean in practice — the number people actually care
    /// about is how big their barbell jumps are.
    private var summaryCard: some View {
        let jump = (perUnit.plates.min() ?? 0) * 2
        // First loadable weight at or above a typical working weight.
        let typical: Double = unit == .lbs ? 135 : 60
        let start = jump > 0
            ? perUnit.barWeight + ((typical - perUnit.barWeight) / jump).rounded(.up) * jump
            : perUnit.barWeight
        return RQCard {
            VStack(alignment: .leading, spacing: RQSpacing.sm) {
                Text("BARBELL JUMPS").rqLabel().foregroundColor(RQColors.textTertiary)
                Text("\(format(jump)) \(unit.displayName)")
                    .font(RQTypography.title2)
                    .foregroundColor(RQColors.textPrimary)
                Text("A pair of your smallest plate. Barbell targets move in these steps from the \(format(perUnit.barWeight)) \(unit.symbol) bar — e.g. \(format(start)) → \(format(start + jump)) → \(format(start + 2 * jump)).")
                    .font(RQTypography.caption)
                    .foregroundColor(RQColors.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var platesCard: some View {
        RQCard {
            VStack(alignment: .leading, spacing: RQSpacing.md) {
                header("PLATES", detail: "Turn off any your gym doesn't have.")
                FlowLayout(spacing: RQSpacing.sm) {
                    ForEach(unit.allPlates, id: \.self) { plate in
                        let isOn = perUnit.plates.contains(plate)
                        // The last plate can't go: there'd be nothing to load.
                        let isLast = isOn && perUnit.plates.count == 1
                        chip("\(format(plate))", isOn: isOn) {
                            guard !isLast else { return }
                            update { $0.plates = isOn ? $0.plates.filter { $0 != plate } : ($0.plates + [plate]).sorted(by: >) }
                        }
                        .opacity(isLast ? 0.6 : 1)
                        .accessibilityLabel("\(format(plate)) \(unit.displayName) plate, \(isOn ? "available" : "not available")")
                    }
                }
            }
        }
    }

    private var barCard: some View {
        RQCard {
            VStack(alignment: .leading, spacing: RQSpacing.md) {
                header("BAR", detail: "The barbell you load plates onto.")
                FlowLayout(spacing: RQSpacing.sm) {
                    ForEach(unit.barOptions, id: \.self) { bar in
                        chip("\(format(bar)) \(unit.symbol)", isOn: perUnit.barWeight == bar) {
                            update { $0.barWeight = bar }
                        }
                    }
                }
            }
        }
    }

    private var dumbbellCard: some View {
        RQCard {
            VStack(alignment: .leading, spacing: RQSpacing.md) {
                header("DUMBBELLS", detail: "How far apart the dumbbells on your rack are.")
                FlowLayout(spacing: RQSpacing.sm) {
                    ForEach(unit.dumbbellStepOptions, id: \.self) { step in
                        chip("every \(format(step)) \(unit.symbol)", isOn: perUnit.dumbbellStep == step) {
                            update { $0.dumbbellStep = step }
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var saveStatus: some View {
        switch saveState {
        case .idle, .saving:
            EmptyView()
        case .saved:
            Label("Saved to your account", systemImage: "checkmark.circle")
                .font(RQTypography.caption)
                .foregroundColor(RQColors.textTertiary)
        case .savedLocallyOnly:
            Label("Saved on this phone — couldn't reach your account. It'll be used here; change it again when you're online to sync it.", systemImage: "exclamationmark.triangle")
                .font(RQTypography.caption)
                .foregroundColor(RQColors.warning)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: - Pieces

    private func header(_ title: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: RQSpacing.xxs) {
            Text(title).rqLabel().foregroundColor(RQColors.textTertiary)
            Text(detail)
                .font(RQTypography.caption)
                .foregroundColor(RQColors.textSecondary)
        }
    }

    private func chip(_ text: String, isOn: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(text)
                .font(RQTypography.numbersSmall)
                .foregroundColor(isOn ? RQColors.background : RQColors.textSecondary)
                .padding(.horizontal, RQSpacing.lg)
                .padding(.vertical, RQSpacing.sm)
                .background(isOn ? RQColors.accent : RQColors.surfaceTertiary)
                .clipShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private func update(_ change: (inout EquipmentSettings.PerUnit) -> Void) {
        change(&settings[unit])
        let snapshot = settings
        saveState = .saving
        Task {
            let synced = await viewModel.updateEquipmentSettings(snapshot)
            // A newer edit may have started while this one was saving.
            guard snapshot == settings else { return }
            saveState = synced ? .saved : .savedLocallyOnly
        }
    }

    private func format(_ value: Double) -> String {
        String(format: "%g", value)
    }
}
