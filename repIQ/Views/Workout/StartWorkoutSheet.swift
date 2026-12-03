import SwiftUI
import Supabase

/// What the tab bar's start button opens. The day after your last session
/// in your current program sits on top as a one-tap start; every other day
/// and template is below, with a date picker for logging a past workout.
struct StartWorkoutSheet: View {
    let onStart: (Template, WorkoutDay, Date) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var templates: [Template] = []
    @State private var lastSession: WorkoutSession?
    @State private var isLoading = true
    /// Each 5/3/1 day's next week, per template — so the lifter sees what
    /// a day will ask before starting it.
    @State private var weeks: [UUID: [UUID: Int]] = [:]
    @State private var restartTemplate: Template?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: RQSpacing.lg) {
                    if let (template, day) = upNext {
                        upNextCard(template: template, day: day)
                    }

                    ForEach(templates) { template in
                        VStack(alignment: .leading, spacing: RQSpacing.sm) {
                            HStack {
                                Text(template.name)
                                    .font(RQTypography.footnote)
                                    .foregroundColor(RQColors.textSecondary)
                                Spacer()
                                if weeks[template.id]?.isEmpty == false {
                                    Button {
                                        restartTemplate = template
                                    } label: {
                                        Label("Restart cycle", systemImage: "arrow.counterclockwise")
                                            .font(RQTypography.footnote)
                                            .foregroundColor(RQColors.accentInk)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(.horizontal, RQSpacing.xs)
                            VStack(spacing: 0) {
                                ForEach(Array((template.workoutDays ?? []).enumerated()), id: \.element.id) { index, day in
                                    if index > 0 {
                                        Rectangle().fill(RQColors.glassDivider).frame(height: 1)
                                    }
                                    Button {
                                        start(template, day, Date())
                                    } label: {
                                        dayRow(day, week: weeks[template.id]?[day.id])
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(.horizontal, RQSpacing.md)
                            .rqGlass(radius: 20)
                        }
                    }

                    if !templates.isEmpty {
                        NavigationLink {
                            pastWorkoutPicker
                        } label: {
                            Label("Log a past workout", systemImage: "calendar")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.rqOutline)
                    } else if !isLoading {
                        Text("Create a template or add a program in Templates to start training.")
                            .font(RQTypography.footnote)
                            .foregroundColor(RQColors.textSecondary)
                            .frame(maxWidth: .infinity)
                            .padding(.top, RQSpacing.xl)
                    }
                }
                .padding(.horizontal, RQSpacing.screenHorizontal)
                .padding(.vertical, RQSpacing.md)
            }
            .rqScreenBackground()
            .navigationTitle("Start workout")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel") { dismiss() }
                        .foregroundColor(RQColors.textSecondary)
                }
            }
            .overlay {
                if isLoading && templates.isEmpty {
                    ProgressView().tint(RQColors.accent)
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationBackground(RQColors.surfacePrimary)
        .task { await load() }
        .sheet(item: $restartTemplate, onDismiss: { Task { await loadWeeks() } }) { template in
            CycleRestartSheet(template: template)
        }
    }

    // MARK: - Pieces

    private func upNextCard(template: Template, day: WorkoutDay) -> some View {
        VStack(alignment: .leading, spacing: RQSpacing.md) {
            HStack(spacing: RQSpacing.md) {
                RQIconBadge(systemName: "figure.strengthtraining.traditional", size: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Up next · \(template.name)")
                        .font(RQTypography.caption)
                        .foregroundColor(RQColors.accentInk)
                    Text(day.name)
                        .font(RQTypography.title2)
                        .foregroundColor(RQColors.textPrimary)
                    if let week = weeks[template.id]?[day.id] {
                        Text(CycleRestart.weekLabel(week))
                            .font(RQTypography.caption)
                            .foregroundColor(RQColors.accentInk)
                    }
                    Text(daySummary(day))
                        .font(RQTypography.footnote)
                        .foregroundColor(RQColors.textSecondary)
                }
            }
            Button("Start \(day.name)") { start(template, day, Date()) }
                .buttonStyle(.rqPrimary)
        }
        .padding(RQSpacing.lg)
        .rqGlass(radius: 22, highlighted: true)
    }

    private func dayRow(_ day: WorkoutDay, week: Int?) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: RQSpacing.xs) {
                    Text(day.name)
                        .font(RQTypography.callout)
                        .foregroundColor(RQColors.textPrimary)
                    if let week {
                        RQTag(
                            text: CycleRestart.weekLabel(week),
                            tint: WaveProgression.wave(at: week).isDeload ? RQColors.stateHolding : RQColors.accentLight
                        )
                    }
                }
                Text(daySummary(day))
                    .font(RQTypography.caption)
                    .foregroundColor(RQColors.textSecondary)
                    .lineLimit(1)
            }
            Spacer()
            Image(systemName: "play.fill")
                .font(.system(size: 11))
                .foregroundColor(RQColors.accentInk)
        }
        .padding(.vertical, RQSpacing.md)
        .contentShape(Rectangle())
    }

    private var pastWorkoutPicker: some View {
        ScrollView {
            VStack(spacing: RQSpacing.md) {
                ForEach(templates) { template in
                    NavigationLink {
                        WorkoutDayPickerView(template: template) { day, date in
                            start(template, day, date)
                        }
                        .rqScreenBackground()
                    } label: {
                        HStack {
                            Text(template.name).font(RQTypography.callout).foregroundColor(RQColors.textPrimary)
                            Spacer()
                            Image(systemName: "chevron.right").foregroundColor(RQColors.textTertiary)
                        }
                        .padding(RQSpacing.md)
                        .rqGlass(radius: 18)
                    }
                }
            }
            .padding(RQSpacing.screenHorizontal)
        }
        .rqScreenBackground()
        .navigationTitle("Log a past workout")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func daySummary(_ day: WorkoutDay) -> String { UpNext.summary(day) }

    private func start(_ template: Template, _ day: WorkoutDay, _ date: Date) {
        dismiss()
        // Let the sheet finish closing before the workout cover presents.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
            onStart(template, day, date)
        }
    }

    // MARK: - Up next

    private var upNext: (Template, WorkoutDay)? {
        UpNext.pick(templates: templates, lastSession: lastSession).map { ($0.template, $0.day) }
    }

    private func load() async {
        defer { isLoading = false }
        guard let userId = supabase.auth.currentUser?.id else { return }
        if let cached = OfflineCache.loadTemplates(userId: userId) { templates = cached }
        if let fresh = try? await TemplateService().fetchTemplates(userId: userId) {
            templates = fresh
            OfflineCache.saveTemplates(fresh, userId: userId)
        }
        lastSession = try? await WorkoutService().fetchRecentSessions(userId: userId, limit: 1).first
        await loadWeeks()
    }

    private func loadWeeks() async {
        guard let userId = supabase.auth.currentUser?.id else { return }
        let service = CycleRestartService()
        for template in templates {
            weeks[template.id] = await service.weeks(userId: userId, template: template)
        }
    }
}
