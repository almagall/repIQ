import SwiftUI

struct PRCelebrationView: View {
    let celebration: PRCelebration
    let onDismiss: () -> Void

    var body: some View {
        VStack(spacing: RQSpacing.lg) {
            // Icon — stays gold
            RQIconBadge(systemName: celebration.prType.icon, size: 56)
                .rqGlow(RQColors.accent, radius: 14, opacity: 0.4)
                .padding(.top, RQSpacing.md)

            // Title — brand blue
            Text(celebration.prType.label)
                .font(RQTypography.title1)
                .foregroundColor(RQColors.textPrimary)

            // Exercise name
            Text(celebration.exerciseName)
                .font(RQTypography.headline)
                .foregroundColor(RQColors.textSecondary)

            // Delta + percentage badge
            if let delta = celebration.delta {
                HStack(spacing: RQSpacing.sm) {
                    Text(delta)
                        .font(RQTypography.headline)
                        .foregroundColor(RQColors.success)

                    if let pct = celebration.percentImprovement, pct > 0 {
                        RQTag(text: String(format: "+%.1f%%", pct), tint: RQColors.stateAdvancing)
                    }
                }
            }

            // New vs Previous comparison
            VStack(spacing: RQSpacing.md) {
                // New PR
                VStack(spacing: RQSpacing.xxs) {
                    Text("New")
                        .font(RQTypography.label)
                        .foregroundColor(RQColors.stateAdvancing)
                    Text(celebration.newValue)
                        .font(RQTypography.numbers)
                        .foregroundColor(RQColors.textPrimary)

                    // Estimated 1RM inline under new value
                    if let est1RM = celebration.estimated1RM {
                        HStack(spacing: RQSpacing.xs) {
                            Text("Est. 1RM")
                                .font(RQTypography.caption)
                                .foregroundColor(RQColors.textTertiary)
                            Text("\(formatWeight(est1RM)) \(WeightUnit.current.displayName)")
                                .font(RQTypography.caption)
                                .fontWeight(.semibold)
                                .foregroundColor(RQColors.accentInk)
                        }
                        .padding(.top, RQSpacing.xxs)
                    }
                }

                Image(systemName: "arrow.up")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundColor(RQColors.success)

                // Previous PR
                VStack(spacing: RQSpacing.xxs) {
                    Text("Previous")
                        .font(RQTypography.label)
                        .foregroundColor(RQColors.textTertiary)
                    Text(celebration.previousValue)
                        .font(RQTypography.numbersSmall)
                        .foregroundColor(RQColors.textSecondary)

                    if let date = celebration.previousDate {
                        let days = Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: date), to: Calendar.current.startOfDay(for: celebration.asOf)).day ?? 0
                        let ago = days == 0 ? "Same day" : days == 1 ? "The day before" : "\(days) days before"
                        Text("\(ago) · \(date.formatted(.dateTime.month(.abbreviated).day().year()))")
                            .font(RQTypography.caption)
                            .foregroundColor(RQColors.textTertiary)
                    }
                }
            }
            .padding(RQSpacing.lg)
            .frame(maxWidth: .infinity)
            .rqGlass(radius: 18)

            Button("Continue") { onDismiss() }
                .buttonStyle(.rqPrimary)
        }
        .padding(RQSpacing.xl)
        .background(RQScreenBackground())
        .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 28, style: .continuous).strokeBorder(RQColors.glassStroke, lineWidth: 1))
        .shadow(color: .black.opacity(0.4), radius: 20, y: 10)
        .padding(.horizontal, RQSpacing.xl)
    }

    private func formatWeight(_ weight: Double) -> String {
        weight.truncatingRemainder(dividingBy: 1) == 0
            ? String(format: "%.0f", weight)
            : String(format: "%.1f", weight)
    }
}
