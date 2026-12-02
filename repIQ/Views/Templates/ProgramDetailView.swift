import SwiftUI

struct ProgramDetailView: View {
    @Environment(\.rqTabBarInset) private var tabBarInset
    let program: ProgramDefinition
    var onProgramCreated: () -> Void = {}
    @State private var viewModel = ProgramBrowserViewModel()
    @State private var showSuccess = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(spacing: RQSpacing.lg) {
                // Program header
                RQCard {
                    VStack(alignment: .leading, spacing: RQSpacing.md) {
                        Text(program.name)
                            .font(RQTypography.title2)
                            .foregroundColor(RQColors.textPrimary)

                        Text(program.description)
                            .font(RQTypography.subheadline)
                            .foregroundColor(RQColors.textSecondary)

                        HStack(spacing: RQSpacing.md) {
                            statItem(value: "\(program.daysPerWeek)", label: "Days a week")
                            statItem(value: program.difficulty.displayName, label: "Level")
                            statItem(value: "\(totalExerciseCount)", label: "Exercises")
                        }
                    }
                }

                // Workout days
                VStack(alignment: .leading, spacing: RQSpacing.md) {
                    Text("Workout days")
                        .font(RQTypography.label)
                        .foregroundColor(RQColors.textSecondary)

                    ForEach(program.days) { day in
                        dayCard(day)
                    }
                }
            }
            .padding(.horizontal, RQSpacing.screenHorizontal)
            .padding(.top, RQSpacing.lg)
            .padding(.bottom, RQSpacing.md)
        }
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: RQSpacing.xs) {
                if let error = viewModel.errorMessage {
                    Text(error)
                        .font(RQTypography.caption)
                        .foregroundColor(RQColors.error)
                }

                RQButton(
                    title: "Use this program",
                    isLoading: viewModel.isMaterializing
                ) {
                    Task {
                        await viewModel.materializeProgram(program)
                    }
                }
            }
            .padding(.horizontal, RQSpacing.screenHorizontal)
            .padding(.top, RQSpacing.md)
            .padding(.bottom, RQSpacing.sm + tabBarInset)
            .rqScreenBackground()
        }
        .rqScreenBackground()
        .navigationTitle(program.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarColorScheme(.dark, for: .navigationBar)
        .overlay {
            if showSuccess {
                successOverlay
                    .transition(.opacity)
            }
        }
        .onChange(of: viewModel.materializedTemplate != nil) {
            if viewModel.materializedTemplate != nil {
                withAnimation(.easeInOut(duration: 0.3)) {
                    showSuccess = true
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                    onProgramCreated()
                }
            }
        }
    }

    private var totalExerciseCount: Int {
        Set(program.days.flatMap { $0.exercises.map(\.exerciseName) }).count
    }

    private func statItem(value: String, label: String) -> some View {
        VStack(spacing: RQSpacing.xxs) {
            Text(value)
                .font(RQTypography.headline)
                .foregroundColor(RQColors.textPrimary)
            Text(label)
                .font(RQTypography.label)
                .foregroundColor(RQColors.textTertiary)
        }
        .frame(maxWidth: .infinity)
    }

    private var successOverlay: some View {
        ZStack {
            RQColors.background.opacity(0.95)
                .ignoresSafeArea()

            VStack(spacing: RQSpacing.lg) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 64))
                    .foregroundColor(RQColors.success)

                VStack(spacing: RQSpacing.xs) {
                    Text("Program added!")
                        .font(RQTypography.title2)
                        .foregroundColor(RQColors.textPrimary)

                    Text(program.name)
                        .font(RQTypography.subheadline)
                        .foregroundColor(RQColors.textSecondary)
                }
            }
        }
    }

    private func dayCard(_ day: ProgramDayDefinition) -> some View {
        RQCard {
            VStack(alignment: .leading, spacing: RQSpacing.md) {
                VStack(alignment: .leading, spacing: RQSpacing.xxs) {
                    Text(day.name)
                        .font(RQTypography.headline)
                        .foregroundColor(RQColors.textPrimary)
                    if !day.description.isEmpty {
                        Text(day.description)
                            .font(RQTypography.caption)
                            .foregroundColor(RQColors.textTertiary)
                    }
                }

                ForEach(day.exercises) { exercise in
                    HStack(spacing: RQSpacing.md) {
                        Text("\(exercise.targetSets)")
                            .font(RQTypography.numbersSmall)
                            .foregroundColor(RQColors.accentInk)
                            .frame(width: 30, height: 30)
                            .background(Circle().fill(RQColors.accent.opacity(0.12)))

                        VStack(alignment: .leading, spacing: RQSpacing.xxs) {
                            Text(exercise.exerciseName)
                                .font(RQTypography.body)
                                .foregroundColor(RQColors.textPrimary)
                            HStack(spacing: RQSpacing.sm) {
                                Text(exercise.trainingMode.displayName)
                                    .font(RQTypography.caption)
                                    .foregroundColor(
                                        exercise.trainingMode == .hypertrophy
                                            ? RQColors.hypertrophy
                                            : RQColors.strength
                                    )
                                Text(schemeSummary(mode: exercise.trainingMode, scheme: exercise.setScheme, rule: exercise.progressionRule, repCap: exercise.repCap))
                                    .font(RQTypography.caption)
                                    .foregroundColor(RQColors.textTertiary)
                            }
                        }
                        Spacer()
                    }
                }
            }
        }
    }
}
