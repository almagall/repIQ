import SwiftUI

struct MainTabView: View {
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

    var body: some View {
        // The system TabView keeps each tab's navigation state; its own bar is
        // hidden in favour of RQTabBar, which can hold the centre start button.
        TabView(selection: $selectedTab) {
            DashboardView()
                .toolbar(.hidden, for: .tabBar)
                .tag(RQTabBar.Tab.home)

            ProgressTabView()
                .toolbar(.hidden, for: .tabBar)
                .tag(RQTabBar.Tab.progress)

            NavigationStack { WorkoutHistoryView() }
                .toolbar(.hidden, for: .tabBar)
                .tag(RQTabBar.Tab.history)

            ProfileView()
                .toolbar(.hidden, for: .tabBar)
                .tag(RQTabBar.Tab.you)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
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
        .alert("Resume Workout?", isPresented: $showRecoveryAlert) {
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
