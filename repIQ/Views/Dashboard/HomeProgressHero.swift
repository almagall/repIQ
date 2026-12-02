import SwiftUI

/// Home's headline: how many regularly-trained lifts are moving up, as a
/// glowing ring with fine "signal" lines either side, and the split below.
/// Same verdict the Progress tab leads with (`fetchProgressionRate`).
struct HomeProgressHero: View {
    let verdict: ProgressionVerdict

    var body: some View {
        VStack(spacing: RQSpacing.md) {
            HStack {
                HStack(spacing: 6) {
                    Circle().fill(RQColors.accentLight).frame(width: 6, height: 6)
                    Text("Progress")
                        .font(RQTypography.footnote)
                        .foregroundColor(RQColors.accentInk)
                }
                Spacer()
                Text("Last 4 weeks")
                    .font(RQTypography.caption)
                    .foregroundColor(RQColors.textSecondary)
            }

            ZStack {
                SignalLines()
                    .stroke(RQColors.accent.opacity(0.28), style: StrokeStyle(lineWidth: 0.8, dash: [2, 3]))
                    .frame(height: 70)

                ZStack {
                    Circle().stroke(RQColors.track, lineWidth: 10)
                    Circle()
                        .trim(from: 0, to: max(verdict.progressingShare, 0.02))
                        .stroke(
                            AngularGradient(colors: [RQColors.accentDeep, RQColors.accentLight], center: .center),
                            style: StrokeStyle(lineWidth: 10, lineCap: .round)
                        )
                        .rotationEffect(.degrees(-90))
                        .rqGlow(radius: 10, opacity: 0.6)
                    VStack(spacing: 0) {
                        Text("\(Int((verdict.progressingShare * 100).rounded()))%")
                            .font(RQFont.outfit(36, .light, relativeTo: .largeTitle))
                            .foregroundColor(RQColors.textPrimary)
                        Text("moving up")
                            .font(RQTypography.caption)
                            .foregroundColor(RQColors.textSecondary)
                    }
                }
                .frame(width: 140, height: 140)
            }
            .padding(.vertical, RQSpacing.xs)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(verdict.movingUp) of \(verdict.total) lifts moving up")

            HStack(spacing: 0) {
                stat(icon: "arrow.up.right", tint: RQColors.stateAdvancing, value: verdict.movingUp, label: "Up")
                divider
                stat(icon: "equal", tint: RQColors.stateHolding, value: verdict.holding, label: "Holding")
                divider
                stat(icon: "arrow.down.right", tint: RQColors.stateBacking, value: verdict.deloading, label: "Eased")
            }
        }
        .padding(RQSpacing.lg)
        .rqGlass(radius: 24)
    }

    private var divider: some View {
        Rectangle().fill(RQColors.glassDivider).frame(width: 1, height: 34)
    }

    private func stat(icon: String, tint: Color, value: Int, label: String) -> some View {
        VStack(spacing: 2) {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(tint)
            Text("\(value)")
                .font(RQTypography.statValue)
                .monospacedDigit()
                .foregroundColor(RQColors.textPrimary)
            Text(label)
                .font(RQTypography.caption)
                .foregroundColor(RQColors.textSecondary)
        }
        .frame(maxWidth: .infinity)
    }
}

/// Three gentle waves on each side of the ring, leaving the middle clear.
private struct SignalLines: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        let mid = rect.midY
        let side = rect.width * 0.28
        for offset in [-10.0, 0, 10] {
            for (start, end) in [(rect.minX, rect.minX + side), (rect.maxX - side, rect.maxX)] {
                path.move(to: CGPoint(x: start, y: mid + offset))
                let quarter = (end - start) / 4
                path.addQuadCurve(to: CGPoint(x: start + quarter * 2, y: mid + offset),
                                  control: CGPoint(x: start + quarter, y: mid + offset - 18))
                path.addQuadCurve(to: CGPoint(x: end, y: mid + offset),
                                  control: CGPoint(x: start + quarter * 3, y: mid + offset + 18))
            }
        }
        return path
    }
}
