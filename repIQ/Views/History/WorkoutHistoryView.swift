import SwiftUI
import Supabase

struct WorkoutHistoryView: View {
    @State private var sessions: [WorkoutSession] = []
    @State private var isLoading = true
    @State private var progressViewModel = ProgressDashboardViewModel()
    @State private var isExportingCSV = false
    @State private var csvData: String?
    @State private var showCSVShare = false
    @State private var exportError: String?

    @State private var dayNames: [UUID: String] = [:]

    private let workoutService = WorkoutService()
    private let exportService = ExportService()

    var body: some View {
        Group {
            if isLoading && sessions.isEmpty {
                ProgressView()
                    .progressViewStyle(CircularProgressViewStyle(tint: RQColors.accent))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if sessions.isEmpty && pendingWorkouts.isEmpty {
                ScrollView {
                    EmptyStateView(
                        icon: "clock.arrow.circlepath",
                        title: "No workouts yet",
                        message: "Complete your first workout to see your history here."
                    )
                }
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: RQSpacing.lg) {
                        monthStrip

                        liftsLink

                        if !pendingWorkouts.isEmpty {
                            pendingSection
                        }

                        ForEach(weekGroups, id: \.title) { group in
                            VStack(alignment: .leading, spacing: RQSpacing.sm) {
                                Text(group.title)
                                    .font(RQTypography.footnote)
                                    .foregroundColor(RQColors.textSecondary)
                                    .padding(.leading, RQSpacing.xs)
                                VStack(spacing: 0) {
                                    ForEach(Array(group.sessions.enumerated()), id: \.element.id) { index, session in
                                        if index > 0 {
                                            Rectangle().fill(RQColors.glassDivider).frame(height: 1)
                                        }
                                        NavigationLink {
                                            SessionDetailView(viewModel: progressViewModel, sessionId: session.id)
                                        } label: {
                                            sessionRow(session, highlight: index == 0 && group.title == weekGroups.first?.title)
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                                .padding(.horizontal, RQSpacing.md)
                                .rqGlass(radius: 20)
                            }
                        }
                    }
                    .padding(.horizontal, RQSpacing.screenHorizontal)
                    .padding(.top, RQSpacing.sm)
                    .padding(.bottom, RQSpacing.xxxl)
                }
            }
        }
        .rqScreenBackground()
        .navigationTitle("History")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarColorScheme(.dark, for: .navigationBar)
        .task {
            await loadSessions()
        }
        .onReceive(NotificationCenter.default.publisher(for: .workoutDataChanged)) { _ in
            Task { await loadSessions() }
        }
        .refreshable {
            await loadSessions()
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    Task { await exportCSV() }
                } label: {
                    if isExportingCSV {
                        ProgressView()
                            .progressViewStyle(CircularProgressViewStyle(tint: RQColors.accent))
                            .scaleEffect(0.8)
                    } else {
                        Image(systemName: "square.and.arrow.up")
                            .foregroundColor(RQColors.accent)
                    }
                }
                .disabled(isExportingCSV || sessions.isEmpty)
            }
        }
        .sheet(isPresented: $showCSVShare) {
            if let csvData {
                let url = saveToTemp(data: Data(csvData.utf8), filename: "repiq-export.csv")
                ShareSheet(items: [url])
            }
        }
    }

    private func exportCSV() async {
        isExportingCSV = true
        exportError = nil
        do {
            guard let userId = supabase.auth.currentUser?.id else { return }
            csvData = try await exportService.generateCSV(userId: userId)
            showCSVShare = true
        } catch {
            exportError = "Failed to generate CSV."
        }
        isExportingCSV = false
    }

    private func saveToTemp(data: Data, filename: String) -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(filename)
        try? data.write(to: url)
        return url
    }

    private func loadSessions() async {
        isLoading = true
        do {
            // The stored session: `auth.session` refreshes over the network and
            // throws offline, which left History blank in a gym with no signal.
            guard let userId = supabase.auth.currentUser?.id else {
                isLoading = false
                return
            }
            sessions = try await workoutService.fetchAllSessions(userId: userId)
                .sorted { $0.startedAt > $1.startedAt }
            let ids = Array(Set(sessions.compactMap(\.workoutDayId)))
            dayNames = (try? await workoutService.fetchWorkoutDayNames(ids: ids)) ?? [:]
        } catch {
            // Silently handle
        }
        isLoading = false
    }

    // MARK: - Month strip

    private var trainedDays: Set<Date> {
        Set(sessions.map { Calendar.current.startOfDay(for: $0.startedAt) }
            + pendingWorkouts.map { Calendar.current.startOfDay(for: $0.date) })
    }

    /// This month at a glance: one cell per day, lit where you trained.
    private var monthStrip: some View {
        let calendar = Calendar.current
        let today = Date()
        let monthStart = calendar.date(from: calendar.dateComponents([.year, .month], from: today)) ?? today
        let dayCount = calendar.range(of: .day, in: .month, for: today)?.count ?? 30
        // Columns follow the locale's first weekday, like Home's week strip.
        let leading = (calendar.component(.weekday, from: monthStart) - calendar.firstWeekday + 7) % 7
        let symbols = calendar.veryShortStandaloneWeekdaySymbols
        let headers = (0..<7).map { symbols[(calendar.firstWeekday - 1 + $0) % 7] }
        let trained = trainedDays
        let monthSessions = sessions.filter { $0.startedAt >= monthStart }.count
            + pendingWorkouts.filter { $0.date >= monthStart }.count

        return VStack(alignment: .leading, spacing: RQSpacing.sm) {
            HStack {
                Text(monthStart.formatted(.dateTime.month(.wide)))
                    .font(RQTypography.headline)
                    .foregroundColor(RQColors.textPrimary)
                Spacer()
                Text("\(monthSessions) session\(monthSessions == 1 ? "" : "s")")
                    .font(RQTypography.caption)
                    .foregroundColor(RQColors.textSecondary)
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 5), count: 7), spacing: 5) {
                // Three ForEach blocks share one grid, so each gets its own id
                // space; plain Int ids collide and SwiftUI merges the cells.
                ForEach(headers.indices.map { "h\($0)" }, id: \.self) { key in
                    Text(headers[Int(key.dropFirst())!])
                        .font(RQTypography.caption)
                        .foregroundColor(RQColors.textTertiary)
                }
                ForEach((0..<leading).map { "l\($0)" }, id: \.self) { _ in Color.clear.frame(height: 18) }
                ForEach((0..<dayCount).map { $0 }, id: \.self) { offset in
                    let day = calendar.date(byAdding: .day, value: offset, to: monthStart) ?? monthStart
                    let isTrained = trained.contains(calendar.startOfDay(for: day))
                    let isToday = calendar.isDateInToday(day)
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(isTrained ? AnyShapeStyle(LinearGradient(colors: [RQColors.accentDeep, RQColors.accentLight], startPoint: .topLeading, endPoint: .bottomTrailing)) : AnyShapeStyle(RQColors.track))
                        .frame(height: 18)
                        .overlay(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .strokeBorder(isToday ? RQColors.textPrimary.opacity(0.6) : .clear, lineWidth: 1)
                        )
                        .shadow(color: isTrained ? RQColors.accent.opacity(0.4) : .clear, radius: 4)
                }
            }
        }
        .padding(RQSpacing.md)
        .rqGlass(radius: 20)
    }

    // MARK: - Lifts

    private var liftsLink: some View {
        NavigationLink {
            LiftIndexView()
        } label: {
            HStack(spacing: RQSpacing.md) {
                RQIconBadge(systemName: "book.pages")
                VStack(alignment: .leading, spacing: 2) {
                    Text("Your lifts")
                        .font(RQTypography.callout)
                        .foregroundColor(RQColors.textPrimary)
                    Text("Every lift, and how it got where it is")
                        .font(RQTypography.caption)
                        .foregroundColor(RQColors.textSecondary)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(RQColors.textTertiary)
            }
            .padding(RQSpacing.md)
            .rqGlass(radius: 20)
        }
        .buttonStyle(.plain)
    }

    // MARK: - Waiting to sync

    /// A workout finished without signal: its completion is still queued in
    /// `SyncOutbox`, so the server doesn't list it yet. Shown from the
    /// finalization's snapshot so it doesn't look lost.
    private struct PendingWorkout: Identifiable {
        let id: UUID
        let name: String
        let date: Date
        let durationSeconds: Int
    }

    private var pendingWorkouts: [PendingWorkout] {
        let entries = SyncOutbox.shared.entries
        var snapshots: [UUID: SavedWorkoutState] = [:]
        for entry in entries {
            if case .finalize(let pending) = entry.operation { snapshots[pending.sessionId] = pending.workout }
        }
        let known = Set(sessions.map(\.id))
        return entries.compactMap { entry in
            guard case .completeSession(let id, let duration, let completedAt) = entry.operation,
                  !known.contains(id) else { return nil }
            let snapshot = snapshots[id]
            return PendingWorkout(
                id: id,
                name: snapshot?.dayName ?? "Workout",
                date: snapshot?.workoutDate ?? snapshot?.startTime ?? completedAt,
                durationSeconds: duration
            )
        }
        .sorted { $0.date > $1.date }
    }

    private var pendingSection: some View {
        VStack(alignment: .leading, spacing: RQSpacing.sm) {
            Text("Waiting to sync")
                .font(RQTypography.footnote)
                .foregroundColor(RQColors.textSecondary)
                .padding(.leading, RQSpacing.xs)
            VStack(spacing: 0) {
                ForEach(Array(pendingWorkouts.enumerated()), id: \.element.id) { index, workout in
                    if index > 0 {
                        Rectangle().fill(RQColors.glassDivider).frame(height: 1)
                    }
                    HStack(spacing: RQSpacing.md) {
                        RQIconBadge(systemName: "icloud.and.arrow.up", tint: RQColors.textSecondary)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(workout.name)
                                .font(RQTypography.callout)
                                .foregroundColor(RQColors.textPrimary)
                            Text(workout.date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
                                 + " · \(max(1, workout.durationSeconds / 60)) min · saved on your phone")
                                .font(RQTypography.caption)
                                .foregroundColor(RQColors.textSecondary)
                        }
                        Spacer()
                    }
                    .padding(.vertical, RQSpacing.md)
                }
            }
            .padding(.horizontal, RQSpacing.md)
            .rqGlass(radius: 20)
        }
    }

    // MARK: - Week groups

    private struct WeekGroup {
        let title: String
        let sessions: [WorkoutSession]
    }

    private var weekGroups: [WeekGroup] {
        let calendar = Calendar.current
        guard let thisWeek = calendar.dateInterval(of: .weekOfYear, for: Date()) else {
            return [WeekGroup(title: "All workouts", sessions: sessions)]
        }
        let lastWeekStart = calendar.date(byAdding: .day, value: -7, to: thisWeek.start) ?? thisWeek.start
        var this: [WorkoutSession] = [], last: [WorkoutSession] = [], earlier: [WorkoutSession] = []
        for session in sessions {
            let date = session.startedAt
            if date >= thisWeek.start { this.append(session) }
            else if date >= lastWeekStart { last.append(session) }
            else { earlier.append(session) }
        }
        return [("This week", this), ("Last week", last), ("Earlier", earlier)]
            .filter { !$0.1.isEmpty }
            .map { WeekGroup(title: $0.0, sessions: $0.1) }
    }

    private func sessionRow(_ session: WorkoutSession, highlight: Bool) -> some View {
        let date = session.startedAt
        let name = session.workoutDayId.flatMap { dayNames[$0] } ?? "Workout"
        var detail = date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
        if let duration = session.durationSeconds { detail += " · \(max(1, duration / 60)) min" }

        return HStack(spacing: RQSpacing.md) {
            RQIconBadge(systemName: "dumbbell", tint: highlight ? RQColors.accentLight : RQColors.textSecondary)
            VStack(alignment: .leading, spacing: 2) {
                Text(name)
                    .font(RQTypography.callout)
                    .foregroundColor(RQColors.textPrimary)
                Text(detail)
                    .font(RQTypography.caption)
                    .foregroundColor(RQColors.textSecondary)
            }
            Spacer()
            Image(systemName: "chevron.right")
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(RQColors.textTertiary)
        }
        .padding(.vertical, RQSpacing.md)
        .contentShape(Rectangle())
    }
}
