import SwiftUI
import Supabase

/// Every lift the user has logged, most recent first, searchable — "when did
/// I last squat?" — each opening its story.
struct LiftIndexView: View {
    @State private var lifts: [LiftStoryService.LiftSummary] = []
    @State private var isLoading = true
    @State private var failed = false
    @State private var query = ""

    private let service = LiftStoryService()

    private var filtered: [LiftStoryService.LiftSummary] {
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return lifts }
        return lifts.filter { $0.name.localizedCaseInsensitiveContains(trimmed) }
    }

    var body: some View {
        Group {
            if isLoading && lifts.isEmpty {
                ProgressView()
                    .progressViewStyle(CircularProgressViewStyle(tint: RQColors.accent))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if lifts.isEmpty {
                ScrollView {
                    EmptyStateView(
                        icon: failed ? "wifi.exclamationmark" : "dumbbell",
                        title: failed ? "Couldn't load your lifts" : "No lifts yet",
                        message: failed ? "Check your connection and pull to try again." : "Finish a workout and its lifts show up here."
                    )
                }
            } else {
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(Array(filtered.enumerated()), id: \.element.id) { index, lift in
                            if index > 0 {
                                Rectangle().fill(RQColors.glassDivider).frame(height: 1)
                            }
                            NavigationLink {
                                LiftStoryView(exerciseId: lift.exerciseId, exerciseName: lift.name)
                            } label: {
                                row(lift)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, RQSpacing.md)
                    .rqGlass(radius: 20)
                    .padding(.horizontal, RQSpacing.screenHorizontal)
                    .padding(.top, RQSpacing.sm)
                    .padding(.bottom, RQSpacing.xxxl)
                }
            }
        }
        .rqScreenBackground()
        .navigationTitle("Lifts")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarColorScheme(.dark, for: .navigationBar)
        .searchable(text: $query, prompt: "Find a lift")
        .task { await load() }
        .refreshable { await load() }
    }

    private func load() async {
        guard let userId = supabase.auth.currentUser?.id else {
            isLoading = false
            return
        }
        isLoading = true
        do {
            lifts = try await service.fetchLifts(userId: userId)
            failed = false
        } catch {
            failed = true
        }
        isLoading = false
    }

    private func row(_ lift: LiftStoryService.LiftSummary) -> some View {
        HStack(spacing: RQSpacing.md) {
            VStack(alignment: .leading, spacing: 2) {
                Text(lift.name)
                    .font(RQTypography.callout)
                    .foregroundColor(RQColors.textPrimary)
                Text("\(lastText(lift.lastDate)) · \(lift.sessionCount) session\(lift.sessionCount == 1 ? "" : "s")")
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

    private func lastText(_ date: Date) -> String {
        let calendar = Calendar.current
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: Date())).day ?? 0
        switch days {
        case ..<1: return "Today"
        case 1: return "Yesterday"
        case 2..<7: return "\(days) days ago"
        default: return date.formatted(.dateTime.month(.abbreviated).day().year(calendar.isDate(date, equalTo: Date(), toGranularity: .year) ? .omitted : .defaultDigits))
        }
    }
}
