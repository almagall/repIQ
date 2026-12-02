import SwiftUI
import Supabase

struct OnboardingView: View {
    @State private var currentStep = 0
    @State private var experienceLevel: OnboardingExperienceLevel?
    @State private var trainingGoal: TrainingGoal?
    @State private var trainingDaysPerWeek: Int?
    @State private var selectedProgram: ProgramDefinition?
    @State private var goalBuilderType: GoalType = .weight
    @State private var goalBuilderExercise: String = ""
    @State private var goalBuilderTargetText: String = ""
    @State private var goalBuilderDaysPerWeek: Int = 3
    @State private var isCreatingTemplate = false
    @State private var showGymSearch = false
    @State private var selectedGymName: String?
    // Body & injury (step 6 — all optional)
    @State private var bodySex: BodySex?
    @State private var birthDate: Date = Calendar.current.date(byAdding: .year, value: -25, to: Date()) ?? Date()
    @State private var hasBirthDate: Bool = false
    @State private var heightInput: String = ""
    @State private var weightInput: String = ""
    @State private var selectedInjuries: Set<InjuryType> = []
    /// Asked on the first step so every weight after it (goal presets, the
    /// target field, body weight) is in the lifter's unit. Defaults from the
    /// phone's region; saved on finish through `switch_weight_unit`.
    @State private var weightUnit: WeightUnit = Locale.current.measurementSystem == .metric ? .kg : .lbs
    var onComplete: () -> Void

    private let totalSteps = 8

    var body: some View {
        ZStack {
            RQScreenBackground()

            VStack(spacing: 0) {
                // Progress indicator
                HStack(spacing: RQSpacing.sm) {
                    ForEach(0..<totalSteps, id: \.self) { step in
                        Capsule()
                            .fill(step <= currentStep ? RQColors.accent : RQColors.track)
                            .frame(height: 4)
                    }
                }
                .padding(.horizontal, RQSpacing.screenHorizontal)
                .padding(.top, RQSpacing.lg)

                // Content. One step at a time, not a paging TabView: paging let
                // people swipe past steps that need an answer, and it fell out
                // of sync with `currentStep` (progress bar on step 2, page on 1)
                // when buttons were tapped mid-transition.
                Group {
                    switch currentStep {
                    case 0: experienceStep
                    case 1: goalStep
                    case 2: frequencyStep
                    case 3: programStep
                    case 4: goalBuilderStep
                    case 5: gymStep
                    case 6: bodyStep
                    default: howItWorksStep
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .id(currentStep)
                .transition(.opacity)
                .animation(.easeInOut(duration: 0.25), value: currentStep)
            }
        }
    }

    // MARK: - Step 1: Experience Level

    private var experienceStep: some View {
        VStack(spacing: RQSpacing.xxxl) {
            Spacer()

            VStack(spacing: RQSpacing.md) {
                Text("Welcome to repIQ")
                    .font(RQTypography.largeTitle)
                    .foregroundColor(RQColors.accent)

                Text("Let's personalize your experience")
                    .font(RQTypography.subheadline)
                    .foregroundColor(RQColors.textSecondary)
            }

            VStack(spacing: RQSpacing.md) {
                Text("What's your training experience?")
                    .font(RQTypography.headline)
                    .foregroundColor(RQColors.textPrimary)

                ForEach(OnboardingExperienceLevel.allCases, id: \.self) { level in
                    Button {
                        experienceLevel = level
                    } label: {
                        onboardingOption(
                            icon: level.icon,
                            title: level.displayName,
                            subtitle: level.description,
                            isSelected: experienceLevel == level
                        )
                    }
                }
            }

            HStack {
                Text("Weights in")
                    .font(RQTypography.subheadline)
                    .foregroundColor(RQColors.textSecondary)
                Spacer()
                RQSegmented(options: [WeightUnit.lbs, .kg], selection: weightUnit, title: { $0 == .lbs ? "lb" : "kg" }) { unit in
                    weightUnit = unit
                    goalBuilderTargetText = ""
                }
                .frame(width: 150)
            }

            Spacer()

            RQButton(title: "Continue", isDisabled: experienceLevel == nil) {
                withAnimation { currentStep = 1 }
            }
            .padding(.bottom, RQSpacing.xxxl)
        }
        .padding(.horizontal, RQSpacing.screenHorizontal)
    }

    // MARK: - Step 2: Training Goal

    private var goalStep: some View {
        VStack(spacing: RQSpacing.xxxl) {
            Spacer()

            VStack(spacing: RQSpacing.md) {
                Text("What's your goal?")
                    .font(RQTypography.largeTitle)
                    .foregroundColor(RQColors.textPrimary)

                Text("This helps us recommend the right program")
                    .font(RQTypography.subheadline)
                    .foregroundColor(RQColors.textSecondary)
            }

            VStack(spacing: RQSpacing.md) {
                ForEach(TrainingGoal.allCases, id: \.self) { goal in
                    Button {
                        trainingGoal = goal
                    } label: {
                        onboardingOption(
                            icon: goal.icon,
                            title: goal.displayName,
                            subtitle: goal.description,
                            isSelected: trainingGoal == goal
                        )
                    }
                }
            }

            Spacer()

            HStack(spacing: RQSpacing.md) {
                RQButton(title: "Back", style: .secondary) {
                    withAnimation { currentStep = 0 }
                }
                RQButton(title: "Continue", isDisabled: trainingGoal == nil) {
                    withAnimation { currentStep = 2 }
                }
            }
            .padding(.bottom, RQSpacing.xxxl)
        }
        .padding(.horizontal, RQSpacing.screenHorizontal)
    }

    // MARK: - Step 3: Training Frequency

    private var frequencyStep: some View {
        VStack(spacing: RQSpacing.xxxl) {
            Spacer()

            VStack(spacing: RQSpacing.md) {
                Text("How often can you train?")
                    .font(RQTypography.largeTitle)
                    .foregroundColor(RQColors.textPrimary)
                    .multilineTextAlignment(.center)

                Text("We'll match programs to your schedule")
                    .font(RQTypography.subheadline)
                    .foregroundColor(RQColors.textSecondary)
            }

            VStack(spacing: RQSpacing.md) {
                ForEach(trainingFrequencyOptions, id: \.days) { option in
                    Button {
                        trainingDaysPerWeek = option.days
                    } label: {
                        onboardingOption(
                            icon: option.icon,
                            title: option.title,
                            subtitle: option.subtitle,
                            isSelected: trainingDaysPerWeek == option.days,
                            badgeText: "\(option.days)"
                        )
                    }
                }
            }

            Spacer()

            HStack(spacing: RQSpacing.md) {
                RQButton(title: "Back", style: .secondary) {
                    withAnimation { currentStep = 1 }
                }
                RQButton(title: "Continue", isDisabled: trainingDaysPerWeek == nil) {
                    withAnimation { currentStep = 3 }
                }
            }
            .padding(.bottom, RQSpacing.xxxl)
        }
        .padding(.horizontal, RQSpacing.screenHorizontal)
    }

    // MARK: - Step 4: Program Selection

    private var programStep: some View {
        VStack(spacing: RQSpacing.lg) {
            VStack(spacing: RQSpacing.md) {
                Text("Pick a program")
                    .font(RQTypography.largeTitle)
                    .foregroundColor(RQColors.textPrimary)
                    .padding(.top, RQSpacing.xxxl)

                Text("Sorted by best fit for your schedule and level")
                    .font(RQTypography.subheadline)
                    .foregroundColor(RQColors.textSecondary)
            }

            ScrollView {
                VStack(spacing: RQSpacing.md) {
                    ForEach(recommendedPrograms, id: \.id) { program in
                        Button {
                            selectedProgram = program
                        } label: {
                            programCard(program, isSelected: selectedProgram?.id == program.id)
                        }
                    }
                }
                .padding(.horizontal, RQSpacing.screenHorizontal)
            }

            VStack(spacing: RQSpacing.sm) {
                HStack(spacing: RQSpacing.md) {
                    RQButton(title: "Back", style: .secondary) {
                        withAnimation { currentStep = 2 }
                    }
                    RQButton(title: "Continue", isDisabled: selectedProgram == nil) {
                        withAnimation { currentStep = 4 }
                    }
                }

                Button {
                    withAnimation { currentStep = 4 }
                } label: {
                    Text("Skip for now")
                        .font(RQTypography.caption)
                        .foregroundColor(RQColors.textTertiary)
                }
                .padding(.bottom, RQSpacing.sm)
            }
            .padding(.horizontal, RQSpacing.screenHorizontal)
            .padding(.bottom, RQSpacing.xxxl)
        }
    }

    // MARK: - Step 5: Goal Builder

    private var goalBuilderStep: some View {
        ScrollView {
            VStack(spacing: RQSpacing.xl) {
                // Header
                VStack(spacing: RQSpacing.md) {
                    Text("Set a goal")
                        .font(RQTypography.largeTitle)
                        .foregroundColor(RQColors.textPrimary)
                        .padding(.top, RQSpacing.xxxl)

                    Text("Give yourself something to chase — you can adjust it anytime")
                        .font(RQTypography.subheadline)
                        .foregroundColor(RQColors.textSecondary)
                        .multilineTextAlignment(.center)
                }

                // Quick example chips
                VStack(alignment: .leading, spacing: RQSpacing.sm) {
                    Text("Quick examples")
                        .font(RQFont.outfit(11, .semibold))
                        .foregroundColor(RQColors.textTertiary)
                        .padding(.horizontal, 2)

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: RQSpacing.sm) {
                            ForEach(goalPresets, id: \.title) { preset in
                                Button {
                                    applyPreset(preset)
                                } label: {
                                    HStack(spacing: 5) {
                                        Image(systemName: preset.icon)
                                            .font(.system(size: 11, weight: .semibold))
                                        Text(preset.title)
                                            .font(RQFont.outfit(13, .medium))
                                    }
                                    .foregroundColor(RQColors.accent)
                                    .padding(.horizontal, RQSpacing.md)
                                    .padding(.vertical, RQSpacing.sm)
                                    .background(RQColors.accent.opacity(0.12))
                                    .clipShape(Capsule())
                                    .overlay(Capsule().stroke(RQColors.accent.opacity(0.3), lineWidth: 1))
                                }
                            }
                        }
                        .padding(.horizontal, 2)
                    }
                }

                // Goal builder form
                VStack(alignment: .leading, spacing: RQSpacing.lg) {
                    // Goal type selector
                    HStack(spacing: RQSpacing.sm) {
                        goalTypeButton(type: .weight, label: "Lift a weight", icon: "scalemass.fill")
                        goalTypeButton(type: .consistency, label: "Stay consistent", icon: "calendar")
                    }

                    // Fields
                    if goalBuilderType == .weight {
                        VStack(alignment: .leading, spacing: RQSpacing.sm) {
                            Text("Exercise")
                                .font(RQFont.outfit(11, .semibold))
                                .foregroundColor(RQColors.textTertiary)

                            TextField("e.g. Barbell Bench Press", text: $goalBuilderExercise)
                                .font(RQTypography.body)
                                .foregroundColor(RQColors.textPrimary)
                                .padding(RQSpacing.md)
                                .rqGlass(radius: 14)
                        }

                        VStack(alignment: .leading, spacing: RQSpacing.sm) {
                            Text("Target weight")
                                .font(RQFont.outfit(11, .semibold))
                                .foregroundColor(RQColors.textTertiary)

                            HStack(spacing: RQSpacing.sm) {
                                TextField(weightUnit == .kg ? "e.g. 100" : "e.g. 225", text: $goalBuilderTargetText)
                                    .font(RQTypography.numbersSmall)
                                    .foregroundColor(RQColors.textPrimary)
                                    .keyboardType(.decimalPad)
                                    .multilineTextAlignment(.center)
                                    .padding(RQSpacing.md)
                                    .rqGlass(radius: 14)
                                    .frame(width: 100)

                                Text(weightUnit.displayName)
                                    .font(RQTypography.body)
                                    .foregroundColor(RQColors.textSecondary)
                            }
                        }
                    } else {
                        VStack(alignment: .leading, spacing: RQSpacing.sm) {
                            Text("Sessions per week")
                                .font(RQFont.outfit(11, .semibold))
                                .foregroundColor(RQColors.textTertiary)

                            HStack(spacing: RQSpacing.sm) {
                                ForEach(2...6, id: \.self) { days in
                                    Button {
                                        goalBuilderDaysPerWeek = days
                                    } label: {
                                        VStack(spacing: 2) {
                                            Text("\(days)")
                                                .font(RQTypography.title2)
                                                .fontWeight(.bold)
                                                .foregroundColor(goalBuilderDaysPerWeek == days ? RQColors.accent : RQColors.textSecondary)
                                            Text("days")
                                                .font(RQFont.outfit(10, .regular))
                                                .foregroundColor(RQColors.textTertiary)
                                        }
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, RQSpacing.sm)
                                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(goalBuilderDaysPerWeek == days ? RQColors.accent.opacity(0.14) : RQColors.glassFill))
                                        .overlay(
                                            RoundedRectangle(cornerRadius: RQRadius.small)
                                                .stroke(goalBuilderDaysPerWeek == days ? RQColors.accent : Color.clear, lineWidth: 1)
                                        )
                                    }
                                }
                            }
                        }
                    }
                }
                .padding(RQSpacing.lg)
                .rqGlass(radius: 14)

                Spacer(minLength: 80)
            }
            .padding(.horizontal, RQSpacing.screenHorizontal)
        }
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: RQSpacing.sm) {
                HStack(spacing: RQSpacing.md) {
                    RQButton(title: "Back", style: .secondary) {
                        withAnimation { currentStep = 3 }
                    }
                    RQButton(title: goalBuilderHasContent ? "Set goal" : "Continue") {
                        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                        withAnimation { currentStep = 5 }
                    }
                }

                if !goalBuilderHasContent {
                    Text("You can set goals anytime from Home")
                        .font(RQTypography.caption)
                        .foregroundColor(RQColors.textTertiary)
                }
            }
            .padding(.horizontal, RQSpacing.screenHorizontal)
            .padding(.top, RQSpacing.sm)
            .padding(.bottom, RQSpacing.xl)
            .background(RQColors.background)
        }
    }

    // MARK: - Step 6: Set Your Gym

    private var gymStep: some View {
        VStack(spacing: RQSpacing.xxxl) {
            Spacer()

            VStack(spacing: RQSpacing.md) {
                Image(systemName: "building.2.fill")
                    .font(.system(size: 44))
                    .foregroundColor(RQColors.accent)

                Text("Set your gym")
                    .font(RQTypography.largeTitle)
                    .foregroundColor(RQColors.textPrimary)

                Text("Save where you train. It shows on your profile, and you can change it anytime.")
                    .font(RQTypography.body)
                    .foregroundColor(RQColors.textSecondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, RQSpacing.lg)
            }

            if let name = selectedGymName {
                RQCard {
                    HStack(spacing: RQSpacing.md) {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundColor(RQColors.success)
                        Text(name)
                            .font(RQTypography.headline)
                            .foregroundColor(RQColors.textPrimary)
                        Spacer()
                    }
                }
                .padding(.horizontal, RQSpacing.screenHorizontal)
            }

            Spacer()

            VStack(spacing: RQSpacing.sm) {
                if selectedGymName == nil {
                    RQButton(title: "Find your gym") {
                        showGymSearch = true
                    }
                }

                HStack(spacing: RQSpacing.md) {
                    RQButton(title: "Back", style: .secondary) {
                        withAnimation { currentStep = 4 }
                    }
                    RQButton(title: selectedGymName != nil ? "Continue" : "Skip", style: selectedGymName != nil ? .primary : .secondary) {
                        withAnimation { currentStep = 6 }
                    }
                }

                if selectedGymName == nil {
                    Text("You can set your gym anytime from the You tab")
                        .font(RQTypography.caption)
                        .foregroundColor(RQColors.textTertiary)
                }
            }
            .padding(.horizontal, RQSpacing.screenHorizontal)
            .padding(.bottom, RQSpacing.xxxl)
        }
        .sheet(isPresented: $showGymSearch) {
            NavigationStack {
                GymSearchView()
                    .toolbar {
                        ToolbarItem(placement: .topBarLeading) {
                            Button("Close") {
                                showGymSearch = false
                            }
                            .foregroundColor(RQColors.accent)
                        }
                    }
                    .onDisappear {
                        Task {
                            guard let userId = try? await supabase.auth.session.user.id else { return }
                            struct GymRow: Decodable { let gym_name: String? }
                            if let row: GymRow = try? await supabase.from("profiles")
                                .select("gym_name")
                                .eq("id", value: userId.uuidString)
                                .single()
                                .execute()
                                .value {
                                selectedGymName = row.gym_name
                            }
                        }
                    }
            }
        }
    }

    // MARK: - Step 7: Body & Injuries (optional)

    private var bodyStep: some View {
        ScrollView {
            VStack(spacing: RQSpacing.xl) {
                VStack(spacing: RQSpacing.md) {
                    Text("About you")
                        .font(RQTypography.largeTitle)
                        .foregroundColor(RQColors.textPrimary)

                    Text("Optional, and you can change any of it later. Your Rep Sheet uses body weight to show your lifts relative to it.")
                        .font(RQTypography.subheadline)
                        .foregroundColor(RQColors.textSecondary)
                        .multilineTextAlignment(.center)
                }
                .padding(.top, RQSpacing.xl)

                bodySexPicker
                bodyHeightInput
                bodyWeightInput
                bodyBirthDatePicker
                bodyInjuryPicker

                HStack(spacing: RQSpacing.md) {
                    RQButton(title: "Back", style: .secondary) {
                        withAnimation { currentStep = 5 }
                    }
                    RQButton(title: bodyStepHasContent ? "Continue" : "Skip") {
                        withAnimation { currentStep = 7 }
                    }
                }
                .padding(.top, RQSpacing.md)

                if !bodyStepHasContent {
                    Text("You can fill any of this later from your profile.")
                        .font(RQTypography.caption)
                        .foregroundColor(RQColors.textTertiary)
                }
            }
            .padding(.horizontal, RQSpacing.screenHorizontal)
            .padding(.bottom, RQSpacing.xxxl)
        }
    }

    private var bodyStepHasContent: Bool {
        bodySex != nil
            || hasBirthDate
            || !heightInput.trimmingCharacters(in: .whitespaces).isEmpty
            || !weightInput.trimmingCharacters(in: .whitespaces).isEmpty
            || !selectedInjuries.isEmpty
    }

    @ViewBuilder
    private var bodySexPicker: some View {
        VStack(alignment: .leading, spacing: RQSpacing.sm) {
            Text("Sex")
                .font(RQTypography.label)
                .foregroundColor(RQColors.textSecondary)

            HStack(spacing: RQSpacing.sm) {
                ForEach(BodySex.allCases, id: \.self) { value in
                    Button {
                        bodySex = (bodySex == value) ? nil : value
                    } label: {
                        Text(value.displayName)
                            .font(RQTypography.caption)
                            .fontWeight(.semibold)
                            .foregroundColor(bodySex == value ? RQColors.accentInk : RQColors.textPrimary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, RQSpacing.sm)
                            .background(Capsule().fill(bodySex == value ? RQColors.accent.opacity(0.16) : RQColors.glassFill))
                            .overlay(Capsule().strokeBorder(bodySex == value ? RQColors.accent.opacity(0.45) : RQColors.glassStroke, lineWidth: 1))
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var bodyHeightInput: some View {
        VStack(alignment: .leading, spacing: RQSpacing.sm) {
            Text(weightUnit == .kg ? "Height (cm)" : "Height (inches)")
                .font(RQTypography.label)
                .foregroundColor(RQColors.textSecondary)

            HStack {
                TextField(weightUnit == .kg ? "e.g. 178" : "e.g. 70", text: $heightInput)
                    .keyboardType(.numberPad)
                    .font(RQTypography.body)
                    .padding(RQSpacing.md)
                    .rqGlass(radius: 14)
                    .foregroundColor(RQColors.textPrimary)

                Text(weightUnit == .kg ? "cm" : "in")
                    .font(RQTypography.caption)
                    .foregroundColor(RQColors.textTertiary)
                    .padding(.leading, RQSpacing.xs)
            }
        }
    }

    @ViewBuilder
    private var bodyWeightInput: some View {
        VStack(alignment: .leading, spacing: RQSpacing.sm) {
            Text("Body weight (\(weightUnit.displayName))")
                .font(RQTypography.label)
                .foregroundColor(RQColors.textSecondary)

            HStack {
                TextField(weightUnit == .kg ? "e.g. 80" : "e.g. 175", text: $weightInput)
                    .keyboardType(.decimalPad)
                    .font(RQTypography.body)
                    .padding(RQSpacing.md)
                    .rqGlass(radius: 14)
                    .foregroundColor(RQColors.textPrimary)

                Text(weightUnit.displayName)
                    .font(RQTypography.caption)
                    .foregroundColor(RQColors.textTertiary)
                    .padding(.leading, RQSpacing.xs)
            }
        }
    }

    @ViewBuilder
    private var bodyBirthDatePicker: some View {
        VStack(alignment: .leading, spacing: RQSpacing.sm) {
            HStack {
                Text("Birth date")
                    .font(RQTypography.label)
                    .foregroundColor(RQColors.textSecondary)
                Spacer()
                Toggle("", isOn: $hasBirthDate)
                    .tint(RQColors.accent)
                    .labelsHidden()
            }

            if hasBirthDate {
                DatePicker(
                    "Birth Date",
                    selection: $birthDate,
                    in: ...Date(),
                    displayedComponents: .date
                )
                .datePickerStyle(.compact)
                .labelsHidden()
                .tint(RQColors.accent)
                .padding(RQSpacing.sm)
                .rqGlass(radius: 14)
            }
        }
    }

    @ViewBuilder
    private var bodyInjuryPicker: some View {
        VStack(alignment: .leading, spacing: RQSpacing.sm) {
            Text("Active injuries")
                .font(RQTypography.label)
                .foregroundColor(RQColors.textSecondary)

            Text("Tap any that apply. Saved to your profile for your own reference.")
                .font(RQTypography.caption)
                .foregroundColor(RQColors.textTertiary)

            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 110), spacing: RQSpacing.sm)],
                alignment: .leading,
                spacing: RQSpacing.sm
            ) {
                ForEach(InjuryType.allCases, id: \.self) { injury in
                    Button {
                        if selectedInjuries.contains(injury) {
                            selectedInjuries.remove(injury)
                        } else {
                            selectedInjuries.insert(injury)
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: injury.icon)
                                .font(.system(size: 12, weight: .semibold))
                            Text(injury.displayName)
                                .font(RQTypography.caption)
                                .fontWeight(.semibold)
                        }
                        .foregroundColor(selectedInjuries.contains(injury) ? RQColors.accentInk : RQColors.textPrimary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, RQSpacing.sm)
                        .background(Capsule().fill(selectedInjuries.contains(injury) ? RQColors.accent.opacity(0.16) : RQColors.glassFill))
                        .overlay(Capsule().strokeBorder(selectedInjuries.contains(injury) ? RQColors.accent.opacity(0.45) : RQColors.glassStroke, lineWidth: 1))
                    }
                }
            }
        }
    }

    // MARK: - Step 8: How It Works

    private var howItWorksStep: some View {
        ScrollView {
        VStack(spacing: RQSpacing.xxxl) {
            Spacer()

            VStack(spacing: RQSpacing.md) {
                Text("How repIQ works")
                    .font(RQTypography.largeTitle)
                    .foregroundColor(RQColors.textPrimary)
            }

            VStack(spacing: RQSpacing.lg) {
                howItWorksCard(
                    step: "1",
                    icon: "figure.strengthtraining.traditional",
                    title: "Baseline sessions",
                    description: "Your first session with each exercise sets the baseline. Pick a weight you can control and focus on form — there's no target yet."
                )

                howItWorksCard(
                    step: "2",
                    icon: "chart.line.uptrend.xyaxis",
                    title: "Targets on every set",
                    description: "From the second session, every working set comes prefilled with a target, like 185 × 10. Hit it and log it with one tap. Rating effort (RPE, 1–10) is optional, but it helps: an easy set earns a weight jump sooner."
                )

                howItWorksCard(
                    step: "3",
                    icon: "arrow.up.right.circle",
                    title: "It moves with you",
                    description: "Get every rep and the target moves up — a rep at a time, then more weight once you reach the top of the range. Fall short and it holds until you get there. If your lifts start slipping, repIQ suggests a lighter week, and you choose whether to take it."
                )
            }

            Spacer()

            VStack(spacing: RQSpacing.sm) {
                RQButton(title: "Get started", isLoading: isCreatingTemplate) {
                    Task { await completeOnboarding() }
                }
            }
            .padding(.bottom, RQSpacing.xxxl)
        }
        .padding(.horizontal, RQSpacing.screenHorizontal)
        }
        .onAppear {
            UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        }
    }

    // MARK: - Goal Presets (used as example chips in builder)

    private var goalPresets: [GoalPreset] {
        switch (experienceLevel, trainingGoal) {
        case (.beginner, .buildMuscle), (.beginner, .both):
            return [
                weightPreset("Bench Press", lbs: 135, subtitle: "A common first strength milestone", exerciseName: "Barbell Bench Press"),
                weightPreset("Squat", lbs: 185, subtitle: "Build a strong foundation", exerciseName: "Barbell Squat"),
                GoalPreset(icon: "calendar", title: "Train 3x per week", subtitle: "Build the habit of consistency", goalType: .consistency, exerciseName: nil, targetValue: 3),
            ]
        case (.beginner, .getStronger):
            return [
                weightPreset("Bench Press", lbs: 135, subtitle: "Your first plate on each side", exerciseName: "Barbell Bench Press"),
                weightPreset("Deadlift", lbs: 225, subtitle: "Two plates — a real milestone", exerciseName: "Deadlift"),
                GoalPreset(icon: "calendar", title: "Train 3x per week", subtitle: "Build the habit of consistency", goalType: .consistency, exerciseName: nil, targetValue: 3),
            ]
        case (.intermediate, .buildMuscle), (.intermediate, .both):
            return [
                weightPreset("Bench Press", lbs: 225, subtitle: "Two plates — a classic benchmark", exerciseName: "Barbell Bench Press"),
                weightPreset("Squat", lbs: 315, subtitle: "Three plates for serious legs", exerciseName: "Barbell Squat"),
                GoalPreset(icon: "calendar", title: "Train 4x per week", subtitle: "Step up your frequency", goalType: .consistency, exerciseName: nil, targetValue: 4),
            ]
        case (.intermediate, .getStronger):
            return [
                weightPreset("Bench Press", lbs: 225, subtitle: "Two plates on the bench", exerciseName: "Barbell Bench Press"),
                weightPreset("Deadlift", lbs: 405, subtitle: "Four plates — elite territory", exerciseName: "Deadlift"),
                GoalPreset(icon: "calendar", title: "Train 4x per week", subtitle: "Consistency drives strength", goalType: .consistency, exerciseName: nil, targetValue: 4),
            ]
        case (.advanced, _):
            return [
                weightPreset("Bench Press", lbs: 315, subtitle: "Three plates — top 1% territory", exerciseName: "Barbell Bench Press"),
                weightPreset("Squat", lbs: 405, subtitle: "Four plates for a dominant squat", exerciseName: "Barbell Squat"),
                GoalPreset(icon: "calendar", title: "Train 5x per week", subtitle: "Maximize your training frequency", goalType: .consistency, exerciseName: nil, targetValue: 5),
            ]
        default:
            return [
                weightPreset("Bench Press", lbs: 135, subtitle: "A great first milestone", exerciseName: "Barbell Bench Press"),
                GoalPreset(icon: "calendar", title: "Train 3x per week", subtitle: "Build the habit of consistency", goalType: .consistency, exerciseName: nil, targetValue: 3),
            ]
        }
    }

    /// Goal presets are round numbers in the lifter's unit, not conversions:
    /// 225 lb is "two plates", and so is 100 kg (20 kg bar + 2 × 20 a side).
    private func weightPreset(_ lift: String, lbs: Int, subtitle: String, exerciseName: String) -> GoalPreset {
        let kg: [Int: Int] = [135: 60, 185: 80, 225: 100, 315: 140, 405: 180]
        let value = weightUnit == .kg ? (kg[lbs] ?? Int((Double(lbs) * 0.45359237).rounded())) : lbs
        return GoalPreset(icon: "scalemass.fill", title: "\(lift) \(value) \(weightUnit.displayName)", subtitle: subtitle, goalType: .weight, exerciseName: exerciseName, targetValue: Double(value))
    }

    // MARK: - Recommended Programs

    private var recommendedPrograms: [ProgramDefinition] {
        let allPrograms = ProgramCatalog.allPrograms

        let difficulty: ProgramDifficulty = {
            switch experienceLevel {
            case .beginner: return .beginner
            case .intermediate: return .intermediate
            case .advanced, .none: return .advanced
            }
        }()

        let category: ProgramCategory? = {
            switch trainingGoal {
            case .buildMuscle: return .hypertrophy
            case .getStronger: return .strength
            case .both: return .hybrid
            case .none: return nil
            }
        }()

        var filtered = allPrograms
        if let category {
            filtered = filtered.filter { $0.category == category }
        }

        let targetDays = trainingDaysPerWeek ?? 4

        return filtered.sorted { a, b in
            // 1. Exact frequency match first
            let aFreqMatch = a.daysPerWeek == targetDays
            let bFreqMatch = b.daysPerWeek == targetDays
            if aFreqMatch != bFreqMatch { return aFreqMatch }

            // 2. Difficulty match second
            let aDiffMatch = a.difficulty == difficulty
            let bDiffMatch = b.difficulty == difficulty
            if aDiffMatch != bDiffMatch { return aDiffMatch }

            // 3. Closest frequency
            let aDist = abs(a.daysPerWeek - targetDays)
            let bDist = abs(b.daysPerWeek - targetDays)
            if aDist != bDist { return aDist < bDist }

            return a.daysPerWeek < b.daysPerWeek
        }
    }

    // MARK: - Training Frequency Options

    private let trainingFrequencyOptions: [(days: Int, icon: String, title: String, subtitle: String)] = [
        (3, "3.circle.fill", "3 days a week", "Classic split — great for building the habit with plenty of recovery"),
        (4, "4.circle.fill", "4 days a week", "Upper/lower or push/pull — solid balance of volume and rest"),
        (5, "5.circle.fill", "5 days a week", "High frequency training — for those ready to commit"),
        (6, "6.circle.fill", "6 days a week", "Push/pull/legs twice per week — maximum volume for advanced athletes"),
    ]

    // MARK: - Goal Builder Helpers

    private var goalBuilderHasContent: Bool {
        switch goalBuilderType {
        case .weight:
            let trimmed = goalBuilderExercise.trimmingCharacters(in: .whitespacesAndNewlines)
            return !trimmed.isEmpty && (Double(goalBuilderTargetText) ?? 0) > 0
        case .consistency:
            return goalBuilderDaysPerWeek > 0
        default:
            return false
        }
    }

    private func applyPreset(_ preset: GoalPreset) {
        goalBuilderType = preset.goalType
        if preset.goalType == .weight {
            goalBuilderExercise = preset.exerciseName ?? ""
            goalBuilderTargetText = String(Int(preset.targetValue))
        } else if preset.goalType == .consistency {
            goalBuilderDaysPerWeek = Int(preset.targetValue)
        }
    }

    // MARK: - Actions

    private func completeOnboarding() async {
        isCreatingTemplate = true

        do {
            guard let userId = try? await supabase.auth.session.user.id else { return }

            // The unit first: the goal below is written in it. A no-op on the
            // server when it already matches (a new profile starts in lbs).
            try await ProfileService().switchWeightUnit(to: weightUnit)
            WeightUnit.current = weightUnit

            // Body measurements are stored metric whatever the weight unit.
            let metric = weightUnit == .kg
            let heightCm = Double(heightInput.trimmingCharacters(in: .whitespaces))
                .map { metric ? $0 : $0 * 2.54 }
            let weightKg = Double(weightInput.trimmingCharacters(in: .whitespaces))
                .map { metric ? $0 : $0 * 0.45359237 }
            let injuriesArray = selectedInjuries.isEmpty
                ? nil
                : Array(selectedInjuries.map(\.rawValue)).sorted()

            // Save onboarding preferences
            try await ProfileService().updateOnboarding(
                userId: userId,
                experienceLevel: experienceLevel?.rawValue,
                trainingGoal: trainingGoal?.rawValue,
                sex: bodySex?.rawValue,
                birthDate: hasBirthDate ? birthDate : nil,
                heightCm: heightCm,
                bodyWeightKg: weightKg,
                injuries: injuriesArray
            )

            // Create template from selected program
            if let program = selectedProgram {
                let browserVM = ProgramBrowserViewModel()
                await browserVM.materializeProgram(program)
            }

            // Create goal from builder if filled in
            await createGoalFromBuilder(userId: userId)

            onComplete()
        } catch {
            isCreatingTemplate = false
        }
    }

    private func createGoalFromBuilder(userId: UUID) async {
        guard goalBuilderHasContent else { return }

        switch goalBuilderType {
        case .weight:
            guard let targetValue = Double(goalBuilderTargetText), targetValue > 0 else { return }
            let exerciseName = goalBuilderExercise.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !exerciseName.isEmpty else { return }

            var exerciseId: UUID?
            let exercises: [Exercise]? = try? await supabase.from("exercises")
                .select()
                .ilike("name", pattern: exerciseName)
                .limit(1)
                .execute()
                .value
            exerciseId = exercises?.first?.id

            _ = try? await GoalService().createGoal(
                userId: userId,
                goalType: .weight,
                exerciseId: exerciseId,
                exerciseName: exerciseName,
                targetValue: targetValue,
                startingValue: 0,
                isEstimated1RM: false,
                unit: weightUnit.displayName,
                targetDate: Calendar.current.date(byAdding: .day, value: 90, to: Date())
            )

        case .consistency:
            _ = try? await GoalService().createGoal(
                userId: userId,
                goalType: .consistency,
                exerciseId: nil,
                exerciseName: nil,
                targetValue: Double(goalBuilderDaysPerWeek),
                startingValue: 0,
                isEstimated1RM: false,
                unit: "sessions/week",
                targetDate: Calendar.current.date(byAdding: .day, value: 90, to: Date())
            )

        default:
            break
        }
    }

    // MARK: - Components

    @ViewBuilder
    private func goalTypeButton(type: GoalType, label: String, icon: String) -> some View {
        let isSelected = goalBuilderType == type
        Button {
            goalBuilderType = type
        } label: {
            VStack(spacing: RQSpacing.xs) {
                Image(systemName: icon)
                    .font(.system(size: 20))
                    .foregroundColor(isSelected ? RQColors.accent : RQColors.textTertiary)
                Text(label)
                    .font(RQFont.outfit(12, .medium))
                    .foregroundColor(isSelected ? RQColors.textPrimary : RQColors.textSecondary)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            .padding(RQSpacing.md)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(isSelected ? RQColors.accent.opacity(0.14) : RQColors.glassFill))
            .overlay(
                RoundedRectangle(cornerRadius: RQRadius.small)
                    .stroke(isSelected ? RQColors.accent : Color.clear, lineWidth: 1)
            )
        }
    }

    private func onboardingOption(icon: String, title: String, subtitle: String, isSelected: Bool, badgeText: String? = nil) -> some View {
        HStack(spacing: RQSpacing.md) {
            if let badgeText {
                Text(badgeText)
                    .font(RQFont.outfit(18, .medium))
                    .foregroundColor(isSelected ? RQColors.accentLight : RQColors.textSecondary)
                    .frame(width: 40, height: 40)
                    .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill((isSelected ? RQColors.accent : Color.white).opacity(isSelected ? 0.16 : 0.06)))
            } else {
                RQIconBadge(systemName: icon, tint: isSelected ? RQColors.accentLight : RQColors.textSecondary, size: 40)
            }

            VStack(alignment: .leading, spacing: RQSpacing.xxs) {
                Text(title)
                    .font(RQTypography.headline)
                    .foregroundColor(isSelected ? RQColors.textPrimary : RQColors.textSecondary)
                Text(subtitle)
                    .font(RQTypography.caption)
                    .foregroundColor(RQColors.textTertiary)
                    .multilineTextAlignment(.leading)
            }

            Spacer()

            Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                .font(.system(size: 22))
                .foregroundColor(isSelected ? RQColors.accentLight : RQColors.textTertiary)
        }
        .padding(RQSpacing.lg)
        .rqGlass(radius: 20, highlighted: isSelected)
    }

    private func programCard(_ program: ProgramDefinition, isSelected: Bool) -> some View {
        RQCard {
            VStack(alignment: .leading, spacing: RQSpacing.sm) {
                HStack {
                    VStack(alignment: .leading, spacing: RQSpacing.xxs) {
                        Text(program.name)
                            .font(RQTypography.headline)
                            .foregroundColor(RQColors.textPrimary)
                        HStack(spacing: RQSpacing.sm) {
                            Text("\(program.daysPerWeek) days/week")
                                .font(RQTypography.caption)
                                .foregroundColor(program.daysPerWeek == trainingDaysPerWeek ? RQColors.accent : RQColors.textSecondary)
                            Text("\u{00B7}")
                                .foregroundColor(RQColors.textTertiary)
                            Text(program.difficulty.displayName)
                                .font(RQTypography.caption)
                                .foregroundColor(RQColors.textSecondary)
                            if program.daysPerWeek == trainingDaysPerWeek {
                                RQTag(text: "Best fit")
                            }
                        }
                    }
                    Spacer()
                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 22))
                        .foregroundColor(isSelected ? RQColors.accent : RQColors.textTertiary)
                }

                Text(program.description)
                    .font(RQTypography.caption)
                    .foregroundColor(RQColors.textTertiary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
            }
        }
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(RQColors.accent.opacity(isSelected ? 0.5 : 0), lineWidth: 1)
        )
    }

    private func howItWorksCard(step: String, icon: String, title: String, description: String) -> some View {
        HStack(alignment: .top, spacing: RQSpacing.lg) {
            RQIconBadge(systemName: icon, size: 40)

            VStack(alignment: .leading, spacing: RQSpacing.xs) {
                Text(title)
                    .font(RQTypography.headline)
                    .foregroundColor(RQColors.textPrimary)

                Text(description)
                    .font(RQTypography.caption)
                    .foregroundColor(RQColors.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(RQSpacing.lg)
        .rqGlass(radius: 14)
    }
}

// MARK: - Goal Preset Model

struct GoalPreset {
    let icon: String
    let title: String
    let subtitle: String
    let goalType: GoalType
    let exerciseName: String?
    let targetValue: Double
}

// MARK: - Onboarding Enums

enum OnboardingExperienceLevel: String, CaseIterable {
    case beginner
    case intermediate
    case advanced

    var displayName: String {
        rawValue.capitalized
    }

    var description: String {
        switch self {
        case .beginner: return "New to lifting or less than 6 months of consistent training"
        case .intermediate: return "1-3 years of consistent training with solid form"
        case .advanced: return "3+ years of serious training with established strength levels"
        }
    }

    var icon: String {
        switch self {
        case .beginner: return "figure.walk"
        case .intermediate: return "figure.strengthtraining.traditional"
        case .advanced: return "trophy.fill"
        }
    }
}

enum BodySex: String, CaseIterable {
    case male
    case female
    case preferNotToSay = "prefer_not_to_say"

    var displayName: String {
        switch self {
        case .male: return "Male"
        case .female: return "Female"
        case .preferNotToSay: return "Prefer not"
        }
    }
}

enum InjuryType: String, CaseIterable {
    case knee
    case lowerBack = "lower_back"
    case shoulder
    case wrist
    case hip
    case neck

    var displayName: String {
        switch self {
        case .knee: return "Knee"
        case .lowerBack: return "Lower back"
        case .shoulder: return "Shoulder"
        case .wrist: return "Wrist"
        case .hip: return "Hip"
        case .neck: return "Neck"
        }
    }

    var icon: String {
        switch self {
        case .knee: return "figure.walk"
        case .lowerBack: return "figure.strengthtraining.traditional"
        case .shoulder: return "figure.boxing"
        case .wrist: return "hand.raised.fill"
        case .hip: return "figure.run"
        case .neck: return "person.crop.circle"
        }
    }
}

enum TrainingGoal: String, CaseIterable {
    case buildMuscle = "build_muscle"
    case getStronger = "get_stronger"
    case both

    var displayName: String {
        switch self {
        case .buildMuscle: return "Build muscle"
        case .getStronger: return "Get stronger"
        case .both: return "Both"
        }
    }

    var description: String {
        switch self {
        case .buildMuscle: return "Maximize muscle growth with hypertrophy-focused training"
        case .getStronger: return "Increase your 1RM on the big compound lifts"
        case .both: return "A balanced approach combining size and strength"
        }
    }

    var icon: String {
        switch self {
        case .buildMuscle: return "figure.strengthtraining.functional"
        case .getStronger: return "scalemass.fill"
        case .both: return "figure.mixed.cardio"
        }
    }
}
