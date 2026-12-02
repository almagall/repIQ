import SwiftUI

/// The app's tab bar: four destinations and a raised start button in the
/// middle, so starting a workout is one tap from any tab. Drawn by hand — the
/// system bar can't hold a centre action, and on iOS 26 it floats as its own
/// glass, which fights the screen gradient.
struct RQTabBar: View {
    enum Tab: Int, CaseIterable {
        case home, progress, history, settings

        var title: String {
            switch self {
            case .home: return "Home"
            case .progress: return "Progress"
            case .history: return "History"
            case .settings: return "Settings"
            }
        }

        var icon: String {
            switch self {
            case .home: return "house"
            case .progress: return "chart.line.uptrend.xyaxis"
            case .history: return "clock.arrow.circlepath"
            case .settings: return "gearshape"
            }
        }
    }

    @Binding var selection: Tab
    /// True while a workout is running: the centre button resumes it rather
    /// than starting another.
    let workoutActive: Bool
    let onStart: () -> Void

    var body: some View {
        HStack(spacing: 0) {
            tabButton(.home)
            tabButton(.progress)
            startButton
            tabButton(.history)
            tabButton(.settings)
        }
        .padding(.top, 8)
        .padding(.bottom, 2)
        .background(
            RQColors.tabBar
                .overlay(alignment: .top) { Rectangle().fill(Color.white.opacity(0.05)).frame(height: 1) }
                .ignoresSafeArea(edges: .bottom)
        )
    }

    private func tabButton(_ tab: Tab) -> some View {
        let isSelected = selection == tab
        return Button {
            selection = tab
        } label: {
            VStack(spacing: 3) {
                Image(systemName: tab.icon)
                    .font(.system(size: 18, weight: isSelected ? .semibold : .regular))
                    .frame(height: 22)
                Text(tab.title)
                    .font(RQFont.outfit(10, isSelected ? .medium : .regular, relativeTo: .caption2))
            }
            .foregroundStyle(isSelected ? RQColors.textPrimary : RQColors.textTertiary)
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var startButton: some View {
        Button(action: onStart) {
            Image(systemName: workoutActive ? "dumbbell.fill" : "plus")
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(RQColors.onAccent)
                .frame(width: 52, height: 52)
                .background(
                    Circle().fill(LinearGradient(colors: [RQColors.accentDeep, RQColors.accentLight], startPoint: .topLeading, endPoint: .bottomTrailing))
                )
                .rqGlow(radius: 14, opacity: 0.5)
                .offset(y: -12)
        }
        .buttonStyle(.plain)
        .frame(maxWidth: .infinity)
        .accessibilityLabel(workoutActive ? "Resume workout" : "Start workout")
    }
}
