import SwiftUI

/// Dashboard banner that appears on the 1st–14th of a new month when the
/// prior month's Rep Sheet is ready and unviewed. Tapping deep-links into the
/// Spotify-style story flow.
struct RepSheetBannerCard: View {
    let wrapped: RepSheet
    var onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: RQSpacing.md) {
                RQIconBadge(systemName: "sparkles", size: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Your \(monthLabel(wrapped.monthStart)) Rep Sheet")
                        .font(RQTypography.caption)
                        .foregroundColor(RQColors.accentInk)
                    Text("Ready to view")
                        .font(RQTypography.headline)
                        .foregroundColor(RQColors.textPrimary)
                    Text("\(wrapped.totalSessions) workouts · \(wrapped.totalPRs) PRs")
                        .font(RQTypography.caption)
                        .foregroundColor(RQColors.textSecondary)
                        .lineLimit(1)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(RQColors.textTertiary)
            }
            .padding(RQSpacing.md)
            .rqGlass(radius: 22, highlighted: true)
        }
        .buttonStyle(.plain)
    }

    private func monthLabel(_ date: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = "MMMM"
        return f.string(from: date)
    }
}
