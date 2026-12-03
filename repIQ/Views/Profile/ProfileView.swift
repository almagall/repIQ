import SwiftUI
import Supabase

struct ProfileView: View {
    @Environment(WorkoutCoordinator.self) private var workoutCoordinator
    @State private var viewModel = ProfileViewModel()
    @State private var showWeightUnitPicker = false
    /// The unit picked in the dialog, awaiting the conversion warning.
    @State private var pendingUnit: WeightUnit?
    @State private var showRestTimerPicker = false
    @State private var username = ""
    @State private var gymName: String?
    @State private var gymAddress: String?
    @State private var showSignOutConfirmation = false
    @AppStorage(AppConstants.UserDefaultsKeys.smartRestTimerEnabled)
    private var smartRestTimerEnabled = AppConstants.Defaults.smartRestTimerEnabled

    private let restTimerOptions = [60, 90, 120, 150, 180, 210, 240]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: RQSpacing.lg) {
                    // Profile header
                    HStack(spacing: RQSpacing.md) {
                        Text(initials)
                            .font(RQFont.outfit(18, .medium))
                            .foregroundColor(RQColors.onAccent)
                            .frame(width: 56, height: 56)
                            .background(Circle().fill(LinearGradient(colors: [RQColors.accentDeep, RQColors.accentLight], startPoint: .topLeading, endPoint: .bottomTrailing)))
                            .rqGlow(radius: 10, opacity: 0.35)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(displayName)
                                .font(RQTypography.title2)
                                .foregroundColor(RQColors.textPrimary)
                            if let gym = gymName, !gym.isEmpty {
                                Text([gym, gymAddress].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                                    .font(RQTypography.caption)
                                    .foregroundColor(RQColors.textSecondary)
                                    .lineLimit(1)
                            }
                        }
                        Spacer()
                    }
                    .padding(.top, RQSpacing.sm)

                    // Settings Section
                    RQCard {
                        VStack(alignment: .leading, spacing: RQSpacing.lg) {
                            Text("Settings")
                                .font(RQTypography.headline)
                                .foregroundColor(RQColors.textPrimary)

                            // Weight Unit
                            Button {
                                showWeightUnitPicker = true
                            } label: {
                                settingsRow(
                                    icon: "scalemass",
                                    title: "Weight unit",
                                    value: viewModel.profile?.safeWeightUnit.displayName ?? "lbs"
                                )
                            }

                            Rectangle().fill(RQColors.glassDivider).frame(height: 1)

                            // Available Weights — plates, bar, dumbbell step
                            NavigationLink {
                                AvailableWeightsView(viewModel: viewModel)
                            } label: {
                                settingsRow(
                                    icon: "circle.grid.2x1",
                                    title: "Available weights",
                                    value: availableWeightsSummary
                                )
                            }

                            Rectangle().fill(RQColors.glassDivider).frame(height: 1)

                            // Rest Timer
                            Button {
                                showRestTimerPicker = true
                            } label: {
                                settingsRow(
                                    icon: "timer",
                                    title: "Default rest timer",
                                    value: "\(viewModel.profile?.restTimerDefault ?? 90)s"
                                )
                            }

                            Rectangle().fill(RQColors.glassDivider).frame(height: 1)

                            // Smart Rest Timer
                            Toggle(isOn: $smartRestTimerEnabled) {
                                HStack(spacing: RQSpacing.md) {
                                    RQIconBadge(systemName: "bolt.heart", size: 30)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text("Smart rest timer")
                                            .font(RQTypography.body)
                                            .foregroundColor(RQColors.textPrimary)
                                        Text("Adds rest after hard sets, trims it after easy ones")
                                            .font(RQTypography.caption)
                                            .foregroundColor(RQColors.textTertiary)
                                            .lineLimit(2)
                                    }
                                }
                            }
                            .tint(RQColors.accent)

                            Rectangle().fill(RQColors.glassDivider).frame(height: 1)

                            // Body & Health
                            NavigationLink {
                                BodyProfileView(viewModel: viewModel)
                            } label: {
                                settingsRow(
                                    icon: "figure",
                                    title: "Body and health",
                                    value: bodyProfileSummary
                                )
                            }

                            Rectangle().fill(RQColors.glassDivider).frame(height: 1)

                            // Apple Health
                            NavigationLink {
                                AppleHealthSettingsView(viewModel: viewModel)
                            } label: {
                                settingsRow(
                                    icon: "heart",
                                    title: "Apple Health",
                                    value: appleHealthSummary
                                )
                            }

                            Rectangle().fill(RQColors.glassDivider).frame(height: 1)

                            // Notifications
                            NavigationLink {
                                NotificationSettingsView()
                            } label: {
                                settingsRow(
                                    icon: "bell",
                                    title: "Notifications",
                                    value: ""
                                )
                            }

                            Rectangle().fill(RQColors.glassDivider).frame(height: 1)

                            // Privacy
                            NavigationLink {
                                PrivacySettingsView()
                            } label: {
                                settingsRow(
                                    icon: "lock.shield",
                                    title: "Privacy",
                                    value: ""
                                )
                            }

                            Rectangle().fill(RQColors.glassDivider).frame(height: 1)

                            // My Gym
                            NavigationLink {
                                GymSearchView()
                            } label: {
                                settingsRow(
                                    icon: "building.2",
                                    title: "My gym",
                                    value: ""
                                )
                            }

                            Rectangle().fill(RQColors.glassDivider).frame(height: 1)

                            // Account
                            NavigationLink {
                                AccountView(profile: viewModel.profile)
                            } label: {
                                settingsRow(
                                    icon: "person.crop.circle",
                                    title: "Account",
                                    value: ""
                                )
                            }
                        }
                    }

                    // Sign Out
                    RQButton(title: "Sign out", style: .destructive) {
                        showSignOutConfirmation = true
                    }
                    .padding(.top, RQSpacing.lg)
                    .confirmationDialog(
                        "Are you sure you want to sign out?",
                        isPresented: $showSignOutConfirmation,
                        titleVisibility: .visible
                    ) {
                        Button("Sign out", role: .destructive) {
                            Task { await viewModel.signOut() }
                        }
                        Button("Cancel", role: .cancel) {}
                    }
                }
                .padding(.horizontal, RQSpacing.screenHorizontal)
                .padding(.top, RQSpacing.lg)
            }
            .scrollDismissesKeyboard(.interactively)
            .rqScreenBackground()
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .task {
                await viewModel.loadProfile()
                username = viewModel.profile?.username ?? ""
                // Load gym info directly
                if let userId = try? await supabase.auth.session.user.id {
                    struct GymFields: Decodable {
                        let gymName: String?
                        let gymAddress: String?
                        enum CodingKeys: String, CodingKey {
                            case gymName = "gym_name"
                            case gymAddress = "gym_address"
                        }
                    }
                    let fields: GymFields? = try? await supabase.from("profiles")
                        .select("gym_name, gym_address")
                        .eq("id", value: userId.uuidString)
                        .single()
                        .execute()
                        .value
                    gymName = fields?.gymName
                    gymAddress = fields?.gymAddress
                }
            }
            .confirmationDialog("Weight unit", isPresented: $showWeightUnitPicker) {
                ForEach(WeightUnit.allCases, id: \.self) { unit in
                    if unit != viewModel.profile?.safeWeightUnit {
                        Button(unit.displayName) { pendingUnit = unit }
                    }
                }
                Button("Cancel", role: .cancel) {}
            }
            // Switching rewrites history, so it says so before doing it.
            .alert(
                "Switch to \(pendingUnit?.displayName ?? "")?",
                isPresented: Binding(get: { pendingUnit != nil }, set: { if !$0 { pendingUnit = nil } }),
                presenting: pendingUnit
            ) { unit in
                Button("Convert") {
                    Task {
                        await viewModel.switchWeightUnit(
                            to: unit, workoutInProgress: workoutCoordinator.activeViewModel != nil
                        )
                    }
                }
                Button("Cancel", role: .cancel) {}
            } message: { unit in
                Text("Every weight you've logged — sets, PRs, training maxes, targets and goals — will be converted to \(unit.displayName). Next-session targets are rounded to the nearest \(unit == .kg ? "2.5 kg" : "5 lbs"). You can switch back at any time.")
            }
            .alert(
                "Couldn't change units",
                isPresented: Binding(get: { viewModel.unitSwitchError != nil }, set: { if !$0 { viewModel.unitSwitchError = nil } })
            ) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(viewModel.unitSwitchError ?? "")
            }
            .overlay {
                if viewModel.isSwitchingUnit {
                    LoadingOverlay(message: "Converting your history…")
                }
            }
            .confirmationDialog("Rest timer", isPresented: $showRestTimerPicker) {
                ForEach(restTimerOptions, id: \.self) { seconds in
                    Button("\(seconds)s (\(seconds / 60)m \(seconds % 60)s)") {
                        Task { await viewModel.updateRestTimer(seconds) }
                    }
                }
                Button("Cancel", role: .cancel) {}
            }
        }
    }

    /// "5 lb jumps" — the barbell step the gym's smallest plate allows.
    private var availableWeightsSummary: String {
        let unit = viewModel.profile?.safeWeightUnit ?? .current
        let settings = (viewModel.profile?.equipmentSettings ?? .current)[unit]
        let jump = (settings.plates.min() ?? 0) * 2
        return "\(String(format: "%g", jump)) \(unit.symbol) jumps"
    }

    /// Single short summary string for the Body & Health row. Picks the
    /// most informative captured field so the user can glance at what's
    /// already filled in. Empty when nothing is set.
    private var bodyProfileSummary: String {
        guard let profile = viewModel.profile else { return "" }
        let unit = profile.safeWeightUnit
        var parts: [String] = []
        if let kg = profile.bodyWeightKg, kg > 0 {
            let value = unit == .lbs ? kg / 0.45359237 : kg
            parts.append(String(format: "%.0f \(unit.displayName)", value))
        }
        if let injuries = profile.injuries, !injuries.isEmpty {
            parts.append("\(injuries.count) injur\(injuries.count == 1 ? "y" : "ies")")
        }
        return parts.joined(separator: " · ")
    }

    private var appleHealthSummary: String {
        let health = HealthKitService.shared
        return health.savesWorkouts || health.readsBodyWeight ? "On" : "Off"
    }

    private func settingsRow(icon: String, title: String, value: String) -> some View {
        HStack(spacing: RQSpacing.md) {
            RQIconBadge(systemName: icon, size: 30)
            Text(title)
                .font(RQTypography.body)
                .foregroundColor(RQColors.textPrimary)
            Spacer()
            Text(value)
                .font(RQTypography.footnote)
                .foregroundColor(RQColors.textSecondary)
            Image(systemName: "chevron.right")
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(RQColors.textTertiary)
        }
        .contentShape(Rectangle())
    }

    private var displayName: String {
        if let username = viewModel.profile?.username, !username.isEmpty { return username }
        return "You"
    }

    private var initials: String {
        let letters = displayName.split(separator: " ").prefix(2).compactMap(\.first)
        return letters.isEmpty ? "?" : String(letters).uppercased()
    }

}
