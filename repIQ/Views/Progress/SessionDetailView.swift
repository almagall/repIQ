import SwiftUI

struct SessionDetailView: View {
    @Bindable var viewModel: ProgressDashboardViewModel
    let sessionId: UUID

    @State private var isEditing = false
    @State private var editedSets: [UUID: EditableSet] = [:]
    @State private var editedDate: Date = Date()
    @State private var isSaving = false
    @State private var showSummary = false
    @State private var editError: String?

    private let workoutService = WorkoutService()

    struct EditableSet {
        var weight: String
        var reps: String
        var rpe: String
    }

    var body: some View {
        ScrollView {
            if viewModel.isLoadingDetail {
                ProgressView()
                    .progressViewStyle(CircularProgressViewStyle(tint: RQColors.accent))
                    .frame(maxWidth: .infinity, minHeight: 300)
            } else if let detail = viewModel.sessionDetail {
                VStack(spacing: RQSpacing.xl) {
                    // Workout date (editable in edit mode)
                    if isEditing {
                        RQCard {
                            VStack(alignment: .leading, spacing: RQSpacing.md) {
                                Text("Workout date")
                                    .font(RQTypography.label)
                                    .foregroundColor(RQColors.textSecondary)

                                DatePicker("", selection: $editedDate, in: ...Date(), displayedComponents: [.date, .hourAndMinute])
                                    .datePickerStyle(.compact)
                                    .tint(RQColors.accent)
                                    .labelsHidden()
                            }
                        }
                    }

                    // Stats row
                    HStack(spacing: RQSpacing.lg) {
                        statCard(
                            label: "Duration",
                            value: formatDuration(detail.session.durationSeconds ?? 0),
                            icon: "clock"
                        )
                        statCard(
                            label: "Sets",
                            value: "\(detail.totalSets)",
                            icon: "number"
                        )
                        statCard(
                            label: "Volume",
                            value: formatVolume(detail.totalVolume),
                            icon: "scalemass"
                        )
                    }

                    // Exercise Breakdown
                    if !detail.setsByExercise.isEmpty {
                        VStack(alignment: .leading, spacing: RQSpacing.md) {
                            Text("Exercise breakdown")
                                .font(RQTypography.label)
                                .foregroundColor(RQColors.textSecondary)

                            ForEach(detail.setsByExercise, id: \.exerciseId) { group in
                                exerciseCard(exerciseId: group.exerciseId, name: group.name, sets: group.sets)
                            }
                        }
                    }
                }
                .padding(.horizontal, RQSpacing.screenHorizontal)
                .padding(.top, RQSpacing.lg)
                .padding(.bottom, RQSpacing.xxxl)
            }
        }
        .rqScreenBackground()
        .navigationTitle("Session detail")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarColorScheme(.dark, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                if isEditing {
                    Button {
                        Task { await saveEdits() }
                    } label: {
                        if isSaving {
                            ProgressView()
                                .progressViewStyle(CircularProgressViewStyle(tint: RQColors.accent))
                        } else {
                            Text("Save")
                                .fontWeight(.semibold)
                                .foregroundColor(RQColors.accent)
                        }
                    }
                    .disabled(isSaving)
                } else {
                    Menu {
                        Button {
                            showSummary = true
                        } label: {
                            Label("View summary", systemImage: "chart.bar.doc.horizontal")
                        }

                        Button {
                            enterEditMode()
                        } label: {
                            Label("Edit workout", systemImage: "pencil")
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                            .foregroundColor(RQColors.textSecondary)
                    }
                }
            }

            if isEditing {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        isEditing = false
                        editedSets = [:]
                    }
                    .foregroundColor(RQColors.textSecondary)
                }
            }
        }
        .task {
            await viewModel.loadSessionDetail(sessionId: sessionId)
        }
        .alert("Couldn't save", isPresented: Binding(
            get: { editError != nil },
            set: { if !$0 { editError = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(editError ?? "")
        }
        .fullScreenCover(isPresented: $showSummary) {
            if let detail = viewModel.sessionDetail {
                let name = viewModel.templateName(for: detail.session) ?? ""
                let day = viewModel.dayName(for: detail.session) ?? ""
                WorkoutSummaryView(summary: detail.buildSummaryData(workoutName: name, dayName: day)) {
                    showSummary = false
                }
            }
        }
    }

    // MARK: - Edit Mode

    private func enterEditMode() {
        guard let detail = viewModel.sessionDetail else { return }
        editedSets = [:]
        editedDate = detail.session.startedAt
        for set in detail.sets {
            editedSets[set.id] = EditableSet(
                weight: formatWeight(set.weight),
                reps: "\(set.reps)",
                rpe: set.rpe.map { formatRPE($0) } ?? ""
            )
        }
        isEditing = true
    }

    private func saveEdits() async {
        guard let detail = viewModel.sessionDetail else { return }

        // Validate everything before writing anything: a cleared field used
        // to save as 0, silently wiping the set.
        var changes: [(id: UUID, weight: Double, reps: Int, rpe: Double?)] = []
        for set in detail.sets {
            guard let edited = editedSets[set.id] else { continue }
            let weightText = edited.weight.replacingOccurrences(of: ",", with: ".")
            let rpeText = edited.rpe.trimmingCharacters(in: .whitespaces)
            guard let weight = Double(weightText), weight >= 0,
                  let reps = Int(edited.reps), reps >= 0 else {
                editError = "Set \(set.setNumber) needs a weight and a rep count."
                return
            }
            var rpe: Double?
            if !rpeText.isEmpty {
                guard let value = Double(rpeText.replacingOccurrences(of: ",", with: ".")),
                      (1...10).contains(value) else {
                    editError = "RPE on set \(set.setNumber) must be between 1 and 10."
                    return
                }
                rpe = value.rounded()
            }
            if weight != set.weight || reps != set.reps || rpe != set.rpe {
                changes.append((set.id, weight, reps, rpe))
            }
        }
        let dateChanged = abs(editedDate.timeIntervalSince(detail.session.startedAt)) >= 60

        isSaving = true
        var failed = false
        if dateChanged {
            do {
                try await workoutService.moveSession(detail.session, to: editedDate)
                // Keep the Apple Health copy, if there is one, on the same day.
                let length = detail.session.durationSeconds.map(TimeInterval.init)
                    ?? detail.session.completedAt.map { $0.timeIntervalSince(detail.session.startedAt) } ?? 3600
                await HealthKitService.shared.moveWorkout(
                    sessionId: detail.session.id, start: editedDate, end: editedDate.addingTimeInterval(max(length, 60))
                )
            } catch { failed = true }
        }
        for change in changes {
            do {
                try await workoutService.updateSet(id: change.id, weight: change.weight, reps: change.reps, rpe: change.rpe)
            } catch {
                failed = true
            }
        }

        await viewModel.loadSessionDetail(sessionId: sessionId)
        if dateChanged || !changes.isEmpty {
            NotificationCenter.default.post(name: .workoutDataChanged, object: nil)
        }
        isSaving = false
        if failed {
            // Stay in edit mode so nothing typed is lost; the reload above
            // shows which values actually landed.
            editError = "Some changes couldn't be saved. Check your connection and try again."
        } else {
            isEditing = false
            editedSets = [:]
        }
    }

    // MARK: - Stat Card

    private func statCard(label: String, value: String, icon: String) -> some View {
        RQCard {
            VStack(spacing: RQSpacing.sm) {
                Image(systemName: icon)
                    .font(.system(size: 20))
                    .foregroundColor(RQColors.accent)

                Text(value)
                    .font(RQTypography.headline)
                    .foregroundColor(RQColors.textPrimary)

                Text(label)
                    .font(RQTypography.label)
                    .foregroundColor(RQColors.textSecondary)
            }
            .frame(maxWidth: .infinity)
        }
    }

    // MARK: - Exercise Card

    private func exerciseCard(exerciseId: UUID, name: String, sets: [WorkoutSet]) -> some View {
        RQCard {
            VStack(alignment: .leading, spacing: RQSpacing.md) {
                // Exercise header; the name opens the lift's story.
                HStack {
                    NavigationLink {
                        LiftStoryView(exerciseId: exerciseId, exerciseName: name)
                    } label: {
                        HStack(spacing: 4) {
                            Text(name)
                                .font(RQTypography.headline)
                                .foregroundColor(RQColors.textPrimary)
                            Image(systemName: "chevron.right")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundColor(RQColors.textTertiary)
                        }
                    }
                    .buttonStyle(.plain)
                    .disabled(isEditing)

                    Spacer()

                    let exerciseVolume = sets.reduce(0.0) { $0 + $1.volume }
                    VStack(alignment: .trailing, spacing: RQSpacing.xxs) {
                        Text(formatVolume(exerciseVolume))
                            .font(RQTypography.numbersSmall)
                            .foregroundColor(RQColors.accent)
                        Text("volume")
                            .font(RQTypography.caption)
                            .foregroundColor(RQColors.textTertiary)
                    }
                }

                Divider().background(RQColors.surfaceTertiary)

                // Column headers
                HStack(spacing: RQSpacing.sm) {
                    Text("Set")
                        .frame(width: 30, alignment: .center)
                    Text("Type")
                        .frame(width: 40, alignment: .center)
                    Text(WeightUnit.current.symbol)
                        .frame(width: 56, alignment: .center)
                    Text("Reps")
                        .frame(width: 40, alignment: .center)
                    Text("RPE")
                        .frame(width: 40, alignment: .center)
                    Spacer()
                }
                .font(RQTypography.caption)
                .foregroundColor(RQColors.textTertiary)

                // Set rows
                ForEach(sets) { set in
                    if isEditing {
                        editableSetRow(set)
                    } else {
                        setRow(set)
                    }
                }
            }
        }
    }

    // MARK: - Set Row (Read-only)

    private func setRow(_ set: WorkoutSet) -> some View {
        HStack(spacing: RQSpacing.sm) {
            Text("\(set.setNumber)")
                .font(RQTypography.numbersSmall)
                .foregroundColor(RQColors.textPrimary)
                .frame(width: 30, alignment: .center)

            Text(set.setType.shortName)
                .font(RQTypography.caption)
                .foregroundColor(colorForSetType(set.setType))
                .frame(width: 40, alignment: .center)

            Text(formatWeight(set.weight))
                .font(RQTypography.numbersSmall)
                .foregroundColor(RQColors.textPrimary)
                .frame(width: 56, alignment: .center)

            Text("\(set.reps)")
                .font(RQTypography.numbersSmall)
                .foregroundColor(RQColors.textPrimary)
                .frame(width: 40, alignment: .center)

            Text(set.rpe.map { formatRPE($0) } ?? "—")
                .font(RQTypography.numbersSmall)
                .foregroundColor(set.rpe != nil ? RQColors.textSecondary : RQColors.textTertiary)
                .frame(width: 40, alignment: .center)

            Spacer()

            if set.isPR {
                Text("PR")
                    .font(RQTypography.caption)
                    .fontWeight(.bold)
                    .foregroundColor(RQColors.warning)
            }
        }
        .padding(.vertical, RQSpacing.xxs)
    }

    // MARK: - Set Row (Editable)

    private func editableSetRow(_ set: WorkoutSet) -> some View {
        HStack(spacing: RQSpacing.sm) {
            Text("\(set.setNumber)")
                .font(RQTypography.numbersSmall)
                .foregroundColor(RQColors.textPrimary)
                .frame(width: 30, alignment: .center)

            Text(set.setType.shortName)
                .font(RQTypography.caption)
                .foregroundColor(colorForSetType(set.setType))
                .frame(width: 40, alignment: .center)

            // Editable weight
            TextField("0", text: editBinding(for: set.id, keyPath: \.weight))
                .font(RQTypography.numbersSmall)
                .foregroundColor(RQColors.textPrimary)
                .multilineTextAlignment(.center)
                .keyboardType(.decimalPad)
                .frame(width: 56)
                .padding(.vertical, 4)
                .background(RQColors.surfaceTertiary)
                .cornerRadius(RQRadius.small)

            // Editable reps
            TextField("0", text: editBinding(for: set.id, keyPath: \.reps))
                .font(RQTypography.numbersSmall)
                .foregroundColor(RQColors.textPrimary)
                .multilineTextAlignment(.center)
                .keyboardType(.numberPad)
                .frame(width: 40)
                .padding(.vertical, 4)
                .background(RQColors.surfaceTertiary)
                .cornerRadius(RQRadius.small)

            // Editable RPE
            TextField("—", text: editBinding(for: set.id, keyPath: \.rpe))
                .font(RQTypography.numbersSmall)
                .foregroundColor(RQColors.textSecondary)
                .multilineTextAlignment(.center)
                .keyboardType(.decimalPad)
                .frame(width: 40)
                .padding(.vertical, 4)
                .background(RQColors.surfaceTertiary)
                .cornerRadius(RQRadius.small)

            Spacer()

            if set.isPR {
                Text("PR")
                    .font(RQTypography.caption)
                    .fontWeight(.bold)
                    .foregroundColor(RQColors.warning)
            }
        }
        .padding(.vertical, RQSpacing.xxs)
    }

    private func editBinding(for setId: UUID, keyPath: WritableKeyPath<EditableSet, String>) -> Binding<String> {
        Binding(
            get: { editedSets[setId]?[keyPath: keyPath] ?? "" },
            set: { editedSets[setId]?[keyPath: keyPath] = $0 }
        )
    }

    // MARK: - Helpers

    private func colorForSetType(_ type: SetType) -> Color {
        switch type {
        case .warmup: return RQColors.warmup
        case .working: return RQColors.working
        case .cooldown: return RQColors.cooldown
        case .drop: return RQColors.dropSet
        case .failure: return RQColors.failure
        }
    }

    private func formatDuration(_ seconds: Int) -> String {
        let hours = seconds / 3600
        let minutes = (seconds % 3600) / 60
        if hours > 0 {
            return "\(hours)h \(minutes)m"
        }
        return "\(minutes)m"
    }

    private func formatVolume(_ volume: Double) -> String {
        if volume >= 1000 {
            return String(format: "%.1fk", volume / 1000)
        }
        return String(format: "%.0f", volume)
    }

    private func formatWeight(_ weight: Double) -> String {
        weight.truncatingRemainder(dividingBy: 1) == 0
            ? String(format: "%.0f", weight)
            : String(format: "%.1f", weight)
    }

    private func formatRPE(_ value: Double) -> String {
        value.truncatingRemainder(dividingBy: 1) == 0
            ? String(format: "%.0f", value)
            : String(format: "%.1f", value)
    }
}
