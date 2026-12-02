import SwiftUI

struct DashboardView: View {
    @State private var viewModel = DashboardViewModel()
    @State private var goalViewModel = GoalViewModel()
    @State private var templateListViewModel = TemplateListViewModel()
    @State private var showTemplatePicker = false
    @State private var showCreateTemplate = false
    @State private var showProgramBrowser = false
    @State private var showNewTemplateOptions = false
    @State private var showCalendarView = false
    @State private var calendarMonth = Date()
    @State private var showRepSheet = false
    @AppStorage("hasSeenWelcomeCard") private var hasSeenWelcomeCard = false

    @Environment(WorkoutCoordinator.self) private var workoutCoordinator

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: RQSpacing.lg) {
                    header

                    if !hasSeenWelcomeCard && !templateListViewModel.templates.isEmpty && viewModel.totalSessionCount == 0 {
                        welcomeCard
                    }

                    // Monthly Rep Sheet banner (1st–14th, prior month ready & unviewed)
                    if viewModel.shouldShowWrappedBanner, let wrapped = viewModel.priorMonthWrapped {
                        RepSheetBannerCard(wrapped: wrapped) {
                            showRepSheet = true
                        }
                    }

                    // "Am I progressing?" answered before "train now".
                    if let verdict = viewModel.progressionVerdict, !verdict.isBaseline {
                        HomeProgressHero(verdict: verdict)
                    }

                    if let next = UpNext.pick(templates: viewModel.templates, lastSession: viewModel.recentSession) {
                        upNextCard(template: next.template, day: next.day)
                    } else if viewModel.templates.isEmpty, !viewModel.isLoading {
                        templatesSection
                    }

                    activityCard

                    goalsCard
                }
                .padding(.horizontal, RQSpacing.screenHorizontal)
                .padding(.top, RQSpacing.sm)
                .padding(.bottom, RQSpacing.xxxl)
            }
            .rqScreenBackground()
            .toolbar(.hidden, for: .navigationBar)
            .task {
                await viewModel.loadDashboard()
                await goalViewModel.loadGoals()
                await templateListViewModel.loadTemplates()
            }
            .onReceive(NotificationCenter.default.publisher(for: .workoutDataChanged)) { _ in
                Task { await viewModel.loadDashboard() }
            }
            .refreshable {
                await viewModel.loadDashboard()
                await goalViewModel.loadGoals()
                await templateListViewModel.loadTemplates()
            }
            .sheet(isPresented: $showTemplatePicker) {
                templatePickerSheet
            }
            .confirmationDialog("New template", isPresented: $showNewTemplateOptions, titleVisibility: .visible) {
                Button("Custom template") {
                    showCreateTemplate = true
                }
                Button("Browse programs") {
                    showProgramBrowser = true
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Create your own template or choose from proven workout programs.")
            }
            .navigationDestination(isPresented: $showCreateTemplate) {
                TemplateEditorView(viewModel: TemplateEditorViewModel())
            }
            .navigationDestination(isPresented: $showProgramBrowser) {
                ProgramBrowserView(onProgramCreated: {
                    showProgramBrowser = false
                    Task { await templateListViewModel.loadTemplates() }
                })
            }
            .navigationDestination(isPresented: $showRepSheet) {
                RepSheetView()
                    .onDisappear {
                        // Banner clears once viewed_at is persisted server-side; refresh
                        // the dashboard state so it disappears immediately on return.
                        Task { await viewModel.loadDashboard() }
                    }
            }
        }
    }

    // MARK: - My Templates Section

    // MARK: - Header

    private var greeting: String {
        switch Calendar.current.component(.hour, from: Date()) {
        case 5..<12: return "Good morning"
        case 12..<17: return "Good afternoon"
        default: return "Good evening"
        }
    }

    private var header: some View {
        HStack(spacing: RQSpacing.md) {
            VStack(alignment: .leading, spacing: 2) {
                Text(greeting)
                    .font(RQTypography.footnote)
                    .foregroundColor(RQColors.textSecondary)
                Text(UpNext.pick(templates: viewModel.templates, lastSession: viewModel.recentSession).map { "\($0.day.name) day" } ?? "Ready to train")
                    .font(RQTypography.title1)
                    .foregroundColor(RQColors.textPrimary)
            }
            Spacer()
            NavigationLink {
                TemplateManagementView(viewModel: templateListViewModel)
            } label: {
                RQCircleIcon(systemName: "square.stack", size: 38)
            }
            .accessibilityLabel("Templates")
        }
        .padding(.top, RQSpacing.sm)
    }

    // MARK: - Up next

    private func upNextCard(template: Template, day: WorkoutDay) -> some View {
        HStack(spacing: RQSpacing.md) {
            RQIconBadge(systemName: "figure.strengthtraining.traditional", size: 40)
            VStack(alignment: .leading, spacing: 2) {
                Text("Up next · \(template.name)")
                    .font(RQTypography.caption)
                    .foregroundColor(RQColors.accentInk)
                    .lineLimit(1)
                Text(day.name)
                    .font(RQTypography.title3)
                    .foregroundColor(RQColors.textPrimary)
                Text(UpNext.summary(day))
                    .font(RQTypography.caption)
                    .foregroundColor(RQColors.textSecondary)
                    .lineLimit(1)
            }
            Spacer(minLength: RQSpacing.sm)
            Button("Start") {
                workoutCoordinator.startWorkout(template: template, day: day, date: Date())
            }
            .buttonStyle(.rqPrimaryCompact)
        }
        .padding(RQSpacing.md)
        .rqGlass(radius: 22)
    }

    // MARK: - Goals

    private var goalsCard: some View {
        NavigationLink {
            GoalSettingView()
        } label: {
            VStack(alignment: .leading, spacing: RQSpacing.md) {
                HStack {
                    Text("Goals")
                        .font(RQTypography.headline)
                        .foregroundColor(RQColors.textPrimary)
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(RQColors.textTertiary)
                }
                if goalViewModel.activeGoals.isEmpty {
                    Text("Set a goal to track a lift, a rep target or how often you train.")
                        .font(RQTypography.footnote)
                        .foregroundColor(RQColors.textSecondary)
                        .multilineTextAlignment(.leading)
                } else {
                    ForEach(goalViewModel.activeGoals.prefix(3)) { goal in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text(goal.exerciseName ?? goal.goalType.displayName)
                                    .font(RQTypography.callout)
                                    .foregroundColor(RQColors.textPrimary)
                                    .lineLimit(1)
                                Spacer()
                                if let days = goal.daysRemaining {
                                    Text(days < 0 ? "Overdue" : "\(days)d left")
                                        .font(RQTypography.caption)
                                        .foregroundColor(days < 0 ? RQColors.stateBacking : RQColors.textTertiary)
                                }
                                Text("\(Int(goal.progress * 100))%")
                                    .font(RQTypography.footnote)
                                    .monospacedDigit()
                                    .foregroundColor(RQColors.accentInk)
                            }
                            RQBar(fraction: goal.progress)
                        }
                    }
                }
            }
            .padding(RQSpacing.lg)
            .rqGlass(radius: 22)
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var templatesSection: some View {
        if templateListViewModel.templates.isEmpty && !templateListViewModel.isLoading {
            // Empty state — no templates yet
            RQCard {
                VStack(spacing: RQSpacing.md) {
                    Image(systemName: "rectangle.stack.badge.plus")
                        .font(.system(size: 28))
                        .foregroundColor(RQColors.textTertiary)

                    Text("No templates yet")
                        .font(RQTypography.headline)
                        .foregroundColor(RQColors.textPrimary)

                    Text("Create a custom template or browse proven programs")
                        .font(RQTypography.caption)
                        .foregroundColor(RQColors.textTertiary)
                        .multilineTextAlignment(.center)

                    Button {
                        showNewTemplateOptions = true
                    } label: {
                        Text("Get started")
                            .font(RQTypography.caption)
                            .fontWeight(.bold)
                            .foregroundColor(RQColors.background)
                            .padding(.horizontal, RQSpacing.xl)
                            .padding(.vertical, RQSpacing.sm)
                            .background(RQColors.accent)
                            .cornerRadius(RQRadius.medium)
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, RQSpacing.md)
            }
        } else {
            // Single card linking to full template management
            NavigationLink {
                TemplateManagementView(viewModel: templateListViewModel)
            } label: {
                RQCard {
                    HStack {
                        VStack(alignment: .leading, spacing: RQSpacing.xs) {
                            Text("Templates")
                                .font(RQTypography.label)
                                .foregroundColor(RQColors.textSecondary)

                            let count = templateListViewModel.templates.count
                            Text("\(count) template\(count == 1 ? "" : "s")")
                                .font(RQTypography.numbers)
                                .foregroundColor(RQColors.textPrimary)

                            Text("View & manage your templates")
                                .font(RQTypography.caption)
                                .foregroundColor(RQColors.textTertiary)
                        }
                        Spacer()
                        Image(systemName: "rectangle.stack.fill")
                            .font(.system(size: 24))
                            .foregroundColor(RQColors.accent)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(RQColors.textTertiary)
                    }
                }
            }
        }
    }

    // MARK: - Activity Card (Week / Calendar toggle)

    private var activityCard: some View {
        RQCard {
            VStack(spacing: RQSpacing.md) {
                HStack {
                    Text("This week")
                        .font(RQTypography.headline)
                        .foregroundColor(RQColors.textPrimary)

                    Spacer()

                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            showCalendarView.toggle()
                            if showCalendarView { calendarMonth = Date() }
                        }
                    } label: {
                        Image(systemName: showCalendarView ? "list.bullet" : "calendar")
                            .font(.system(size: 14))
                            .foregroundColor(RQColors.accent)
                    }
                }

                if showCalendarView {
                    calendarView
                } else {
                    weekView
                }
            }
        }
    }

    // MARK: - Week View

    private var weekView: some View {
        let dayLabels = ["S", "M", "T", "W", "T", "F", "S"]
        let calendarIndices = [0, 1, 2, 3, 4, 5, 6]
        let today = Calendar.current.component(.weekday, from: Date()) - 1
        let trainedCount = viewModel.weeklyTrainingDays.count

        return VStack(spacing: RQSpacing.md) {
            HStack {
                Text("\(trainedCount) day\(trainedCount == 1 ? "" : "s") trained this week")
                    .font(RQTypography.caption)
                    .foregroundColor(RQColors.textTertiary)
                Spacer()
            }

            HStack(spacing: 0) {
                ForEach(0..<7, id: \.self) { i in
                    let dayIndex = calendarIndices[i]
                    let trained = viewModel.weeklyTrainingDays.contains(dayIndex)
                    let isToday = dayIndex == today

                    VStack(spacing: RQSpacing.xs) {
                        Text(dayLabels[i])
                            .font(RQFont.outfit(11, .medium))
                            .foregroundColor(isToday ? RQColors.textPrimary : RQColors.textTertiary)

                        Circle()
                            .fill(trained ? RQColors.accent : RQColors.surfaceTertiary)
                            .frame(width: 28, height: 28)
                            .overlay(
                                Circle()
                                    .stroke(isToday ? RQColors.accent : Color.clear, lineWidth: 2)
                            )
                    }
                    .frame(maxWidth: .infinity)
                }
            }
        }
    }

    // MARK: - Calendar View

    private var calendarView: some View {
        let calendar = Calendar.current
        let monthFormatter: DateFormatter = {
            let f = DateFormatter()
            f.dateFormat = "MMMM yyyy"
            return f
        }()

        return VStack(spacing: RQSpacing.md) {
            // Month navigation
            HStack {
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        calendarMonth = calendar.date(byAdding: .month, value: -1, to: calendarMonth) ?? calendarMonth
                    }
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(RQColors.accent)
                }

                Spacer()

                Text(monthFormatter.string(from: calendarMonth))
                    .font(RQTypography.headline)
                    .foregroundColor(RQColors.textPrimary)

                Spacer()

                // Only allow forward if not current month
                let isCurrentMonth = calendar.isDate(calendarMonth, equalTo: Date(), toGranularity: .month)
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        calendarMonth = calendar.date(byAdding: .month, value: 1, to: calendarMonth) ?? calendarMonth
                    }
                } label: {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(isCurrentMonth ? RQColors.textTertiary.opacity(0.3) : RQColors.accent)
                }
                .disabled(isCurrentMonth)
            }

            // Day headers
            let dayHeaders = ["S", "M", "T", "W", "T", "F", "S"]
            HStack(spacing: 0) {
                ForEach(0..<7, id: \.self) { i in
                    Text(dayHeaders[i])
                        .font(RQFont.outfit(10, .medium))
                        .foregroundColor(RQColors.textTertiary)
                        .frame(maxWidth: .infinity)
                }
            }

            // Calendar grid
            let days = calendarDays(for: calendarMonth)
            let today = calendar.startOfDay(for: Date())

            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: 7), spacing: RQSpacing.xs) {
                ForEach(days, id: \.self) { date in
                    if let date {
                        let isTrainingDay = viewModel.allTrainingDates.contains(calendar.startOfDay(for: date))
                        let isToday = calendar.startOfDay(for: date) == today
                        let dayNum = calendar.component(.day, from: date)

                        Text("\(dayNum)")
                            .font(RQFont.outfit(12, isToday ? .semibold : .regular))
                            .foregroundColor(isToday ? .white : (isTrainingDay ? RQColors.accent : RQColors.textTertiary))
                            .frame(width: 28, height: 28)
                            .background(
                                Circle()
                                    .fill(isToday ? RQColors.accent : (isTrainingDay ? RQColors.accent.opacity(0.15) : Color.clear))
                            )
                            .frame(maxWidth: .infinity)
                    } else {
                        Text("")
                            .frame(width: 28, height: 28)
                            .frame(maxWidth: .infinity)
                    }
                }
            }

            // Monthly summary
            let monthDates = viewModel.allTrainingDates.filter {
                calendar.isDate($0, equalTo: calendarMonth, toGranularity: .month)
            }
            Text("\(monthDates.count) workout\(monthDates.count == 1 ? "" : "s") this month")
                .font(RQTypography.caption)
                .foregroundColor(RQColors.textTertiary)
        }
    }

    /// Returns an array of optional dates for the calendar grid.
    /// `nil` entries represent empty cells before the first day of the month.
    private func calendarDays(for month: Date) -> [Date?] {
        let calendar = Calendar.current
        guard let range = calendar.range(of: .day, in: .month, for: month),
              let firstOfMonth = calendar.date(from: calendar.dateComponents([.year, .month], from: month)) else {
            return []
        }

        let firstWeekday = calendar.component(.weekday, from: firstOfMonth) - 1 // 0=Sun
        var days: [Date?] = Array(repeating: nil, count: firstWeekday)

        for day in range {
            if let date = calendar.date(byAdding: .day, value: day - 1, to: firstOfMonth) {
                days.append(date)
            }
        }

        return days
    }

    // MARK: - Welcome Card

    private var welcomeCard: some View {
        RQCard {
            VStack(alignment: .leading, spacing: RQSpacing.md) {
                HStack {
                    Image(systemName: "hand.wave.fill")
                        .font(.system(size: 20))
                        .foregroundColor(RQColors.accent)

                    Text("Your program is ready")
                        .font(RQTypography.headline)
                        .foregroundColor(RQColors.textPrimary)

                    Spacer()

                    Button {
                        withAnimation(.easeOut(duration: 0.2)) {
                            hasSeenWelcomeCard = true
                        }
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundColor(RQColors.textTertiary)
                            .frame(width: 24, height: 24)
                            .background(RQColors.surfaceTertiary)
                            .clipShape(Circle())
                    }
                }

                Text("Tap Start Workout to begin your first session. Your first few workouts help the app learn your strength levels — after that, you will get personalized targets.")
                    .font(RQTypography.caption)
                    .foregroundColor(RQColors.textSecondary)

                Button {
                    hasSeenWelcomeCard = true
                    if !viewModel.templates.isEmpty {
                        showTemplatePicker = true
                    }
                } label: {
                    Text("Start first workout")
                        .font(RQTypography.caption)
                        .fontWeight(.bold)
                        .foregroundColor(.black)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, RQSpacing.sm)
                        .background(RQColors.accent)
                        .cornerRadius(RQRadius.medium)
                }
            }
        }
    }

    // MARK: - Template Picker Sheet (with inline day selection via NavigationStack push)

    @ViewBuilder
    private var templatePickerSheet: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: RQSpacing.md) {
                    ForEach(viewModel.templates) { template in
                        NavigationLink(value: template) {
                            RQCard {
                                HStack {
                                    VStack(alignment: .leading, spacing: RQSpacing.xs) {
                                        Text(template.name)
                                            .font(RQTypography.headline)
                                            .foregroundColor(RQColors.textPrimary)
                                        Text("\(template.workoutDays?.count ?? 0) days")
                                            .font(RQTypography.caption)
                                            .foregroundColor(RQColors.textSecondary)
                                    }
                                    Spacer()
                                    Image(systemName: "chevron.right")
                                        .font(.system(size: 14))
                                        .foregroundColor(RQColors.textTertiary)
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, RQSpacing.screenHorizontal)
                .padding(.top, RQSpacing.lg)
            }
            .rqScreenBackground()
            .navigationTitle("Select template")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel") {
                        showTemplatePicker = false
                    }
                    .foregroundColor(RQColors.textSecondary)
                }
            }
            .navigationDestination(for: Template.self) { template in
                WorkoutDayPickerView(template: template) { day, date in
                    showTemplatePicker = false
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                        workoutCoordinator.startWorkout(template: template, day: day, date: date)
                    }
                }
            }
        }
    }
}
