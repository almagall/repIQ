import SwiftUI

/// Settings → Apple Health: save finished workouts to Health, and keep body
/// weight current from Health. Each switch asks iOS for permission the first
/// time it's turned on.
struct AppleHealthSettingsView: View {
    var viewModel: ProfileViewModel

    @State private var savesWorkouts = HealthKitService.shared.savesWorkouts
    @State private var readsBodyWeight = HealthKitService.shared.readsBodyWeight
    @State private var workoutAccessDenied = false
    @State private var latestWeight: HealthKitService.BodyWeightReading?
    @State private var isWorking = false

    private let health = HealthKitService.shared

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: RQSpacing.lg) {
                if !health.isAvailable {
                    Text("Apple Health isn't available on this device.")
                        .font(RQTypography.body)
                        .foregroundColor(RQColors.textSecondary)
                } else {
                    workoutsCard
                    bodyWeightCard
                    Text("Heart rate and calories for your lifting come with the Apple Watch app. Your phone can't measure them, so workouts saved from the phone include their start, finish and duration.")
                        .font(RQTypography.footnote)
                        .foregroundColor(RQColors.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, RQSpacing.xs)
                }
            }
            .padding(.horizontal, RQSpacing.screenHorizontal)
            .padding(.top, RQSpacing.lg)
            .padding(.bottom, RQSpacing.xxxl)
        }
        .rqScreenBackground()
        .navigationTitle("Apple Health")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarColorScheme(.dark, for: .navigationBar)
        .task {
            if readsBodyWeight { latestWeight = await health.latestBodyWeight() }
        }
    }

    // MARK: - Workouts

    private var workoutsCard: some View {
        VStack(alignment: .leading, spacing: RQSpacing.sm) {
            Toggle(isOn: Binding(get: { savesWorkouts }, set: { setSavesWorkouts($0) })) {
                row(icon: "heart.text.square", title: "Save workouts to Apple Health",
                    detail: "Each workout you finish is added as Strength Training, from now on.")
            }
            .tint(RQColors.accent)
            .disabled(isWorking)

            if workoutAccessDenied {
                Text("repIQ isn't allowed to save workouts. Turn it on in the Health app: Sharing → Apps → repIQ.")
                    .font(RQTypography.footnote)
                    .foregroundColor(RQColors.stateHolding)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(RQSpacing.md)
        .rqGlass(radius: 18)
    }

    private func setSavesWorkouts(_ on: Bool) {
        guard on else {
            savesWorkouts = false
            health.savesWorkouts = false
            return
        }
        isWorking = true
        Task {
            let allowed = await health.requestWorkoutAccess()
            savesWorkouts = allowed
            health.savesWorkouts = allowed
            workoutAccessDenied = !allowed
            isWorking = false
        }
    }

    // MARK: - Body weight

    private var bodyWeightCard: some View {
        VStack(alignment: .leading, spacing: RQSpacing.sm) {
            Toggle(isOn: Binding(get: { readsBodyWeight }, set: { setReadsBodyWeight($0) })) {
                row(icon: "scalemass", title: "Use body weight from Apple Health",
                    detail: "A newer weight in Health, from a scale or typed there, updates your profile.")
            }
            .tint(RQColors.accent)
            .disabled(isWorking)

            if readsBodyWeight {
                Text(latestWeightText)
                    .font(RQTypography.footnote)
                    .foregroundColor(RQColors.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(RQSpacing.md)
        .rqGlass(radius: 18)
    }

    private var latestWeightText: String {
        guard let latestWeight else {
            return "No weight in Apple Health yet, or repIQ isn't allowed to read it (Health app: Sharing → Apps → repIQ)."
        }
        let unit = WeightUnit.current
        let value = unit == .lbs ? latestWeight.kilograms / 0.45359237 : latestWeight.kilograms
        let date = latestWeight.date.formatted(.dateTime.month(.abbreviated).day())
        return "Latest in Health: \(String(format: "%.1f", value)) \(unit.symbol) on \(date)"
    }

    private func setReadsBodyWeight(_ on: Bool) {
        readsBodyWeight = on
        health.readsBodyWeight = on
        guard on else { return }
        isWorking = true
        Task {
            await health.requestBodyWeightAccess()
            latestWeight = await health.latestBodyWeight()
            if let kg = await health.syncBodyWeightIfEnabled(currentKilograms: viewModel.profile?.bodyWeightKg) {
                viewModel.profile?.bodyWeightKg = kg
            }
            isWorking = false
        }
    }

    private func row(icon: String, title: String, detail: String) -> some View {
        HStack(spacing: RQSpacing.md) {
            RQIconBadge(systemName: icon, size: 30)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(RQTypography.body)
                    .foregroundColor(RQColors.textPrimary)
                Text(detail)
                    .font(RQTypography.caption)
                    .foregroundColor(RQColors.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
