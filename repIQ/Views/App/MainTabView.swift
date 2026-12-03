import SwiftUI

struct MainTabView: View {
    @State private var visitedTabs: Set<RQTabBar.Tab> = [.home]
    @State private var bottomBarHeight: CGFloat = 0
    let workoutCoordinator: WorkoutCoordinator

    @Environment(\.scenePhase) private var scenePhase

    @State private var selectedTab: RQTabBar.Tab = .home
    @State private var showStartSheet = false
    @State private var showRecoveryAlert = false
    @State private var recoveredState: SavedWorkoutState?

    /// Binding for the full-screen cover. Reads `coordinator.isExpanded`.
    /// On dismiss (set to false), the cover becomes hidden — but if the workout is
    /// still active (just minimized), we DON'T tear down the view model.
    private var expandedBinding: Binding<Bool> {
        Binding(
            get: { workoutCoordinator.isExpanded },
            set: { newValue in
                if !newValue && workoutCoordinator.isExpanded {
                    // System or programmatic dismiss — collapse rather than fully end
                    workoutCoordinator.minimize()
                }
            }
        )
    }

    @ViewBuilder
    private func tabRoot(_ tab: RQTabBar.Tab) -> some View {
        switch tab {
        case .home: DashboardView()
        case .progress: ProgressTabView()
        case .history: NavigationStack { WorkoutHistoryView() }
        case .settings: ProfileView()
        }
    }

    var body: some View {
        // The system TabView keeps each tab's navigation state; its own bar is
        // hidden in favour of RQTabBar, which can hold the centre start button.
        // RQTabBar floats over the tabs. Screens inside a tab's
        // NavigationStack lay out to the screen bottom regardless of any
        // SwiftUI inset applied outside the stack (its UIKit scroll views
        // never see it), so the bar's measured height is handed down two
        // ways: as a bottom content margin for every scroll view, and as
        // `rqTabBarInset` for the few screens that pin a button to the bottom.
        // A plain container rather than a TabView with its bar hidden; tabs
        // are kept alive once visited, so each keeps its navigation state.
        ZStack(alignment: .bottom) {
            ZStack {
                ForEach(RQTabBar.Tab.allCases, id: \.self) { tab in
                    if visitedTabs.contains(tab) {
                        tabRoot(tab)
                            .contentMargins(.bottom, bottomBarHeight + RQSpacing.lg, for: .scrollContent)
                            .environment(\.rqTabBarInset, bottomBarHeight)
                            .environment(\.rqTabIsActive, selectedTab == tab)
                            .opacity(selectedTab == tab ? 1 : 0)
                            .allowsHitTesting(selectedTab == tab)
                            .accessibilityHidden(selectedTab != tab)
                    }
                }
            }
            .onChange(of: selectedTab) { _, tab in visitedTabs.insert(tab) }

            VStack(spacing: 0) {
                if workoutCoordinator.isMinimized, let vm = workoutCoordinator.activeViewModel {
                    WorkoutMiniBar(viewModel: vm) {
                        workoutCoordinator.expand()
                    }
                    .padding(.horizontal, RQSpacing.md)
                    .padding(.vertical, 6)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }
                RQTabBar(
                    selection: $selectedTab,
                    workoutActive: workoutCoordinator.activeViewModel != nil
                ) {
                    if workoutCoordinator.activeViewModel != nil {
                        workoutCoordinator.expand()
                    } else {
                        showStartSheet = true
                    }
                }
            }
            .animation(.easeInOut(duration: 0.25), value: workoutCoordinator.isMinimized)
            .background(GeometryReader { geo in
                Color.clear.preference(key: BottomBarHeightKey.self, value: geo.size.height)
            })
            .ignoresSafeArea(.keyboard, edges: .bottom)
        }
        .onPreferenceChange(BottomBarHeightKey.self) { height in
            bottomBarHeight = height
        }
        .sheet(isPresented: $showStartSheet) {
            StartWorkoutSheet { template, day, date in
                workoutCoordinator.startWorkout(template: template, day: day, date: date)
            }
        }
        .tint(RQColors.accent)
        .environment(workoutCoordinator)
        .fullScreenCover(isPresented: expandedBinding) {
            if let vm = workoutCoordinator.activeViewModel {
                ActiveWorkoutView(viewModel: vm) {
                    // Full dismiss path (Finish / Abandon)
                    workoutCoordinator.dismissWorkout()
                    recoveredState = nil
                }
                .environment(workoutCoordinator)
            }
        }
        // Observed here rather than in ActiveWorkoutView: the cover leaves the
        // hierarchy when the workout is minimized, so a backgrounded mini-bar
        // workout would otherwise only be as fresh as the last 30s autosave tick.
        .onChange(of: scenePhase) { _, newPhase in
            if newPhase == .background || newPhase == .inactive {
                workoutCoordinator.activeViewModel?.saveWorkoutState()
            }
            // Coming back from the gym: the path monitor only fires on a
            // change it saw while the app was running.
            if newPhase == .active {
                Task { await SyncOutbox.shared.flush() }
                // A weigh-in on a smart scale since last time.
                Task { await HealthKitService.shared.syncBodyWeightIfEnabled() }
            }
        }
        .task {
            // Anything a previous run left queued — a workout finished in a
            // dead zone and the app closed before signal came back.
            Task { await SyncOutbox.shared.flush() }

            // Check for recoverable workout on app launch
            if WorkoutAutoSave.hasRecoverableState,
               let state = WorkoutAutoSave.load() {
                if Date().timeIntervalSince(state.savedAt) < 4 * 3600 {
                    recoveredState = state
                    showRecoveryAlert = true
                } else {
                    WorkoutAutoSave.clear()
                }
            }
        }
        .alert("Resume workout?", isPresented: $showRecoveryAlert) {
            Button("Resume") {
                if let state = recoveredState {
                    workoutCoordinator.startRecoveredWorkout(state: state)
                    recoveredState = nil
                }
            }
            Button("Discard", role: .destructive) {
                recoveredState = nil
                WorkoutAutoSave.clear()
            }
        } message: {
            if let state = recoveredState {
                Text("You have an unfinished \(state.dayName.isEmpty ? "workout" : state.dayName) from \(state.savedAt.relativeDisplay). Would you like to pick up where you left off?")
            }
        }
    }
}

private struct BottomBarHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

extension EnvironmentValues {
    /// Height of RQTabBar (plus the mini-bar) over the current tab. A screen
    /// that pins content to the bottom adds it below that content; scroll
    /// views already get it as a content margin.
    @Entry var rqTabBarInset: CGFloat = 0
    /// Whether this tab is the one on screen. Tabs stay alive once visited,
    /// so a screen that summarises training reloads when it comes back.
    @Entry var rqTabIsActive: Bool = true
}
