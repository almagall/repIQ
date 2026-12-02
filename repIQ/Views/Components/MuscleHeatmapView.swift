import SwiftUI
import MuscleMap

/// Displays an anatomically accurate body diagram with muscle groups highlighted
/// based on training volume (sets completed per muscle group).
struct MuscleHeatmapView: View {
    /// Maps muscle group name (lowercase) → sets completed this session
    let muscleVolume: [String: Int]
    var gender: BodyGender = .male

    var body: some View {
        VStack(spacing: RQSpacing.md) {
            // Front + Back diagrams side by side
            HStack(spacing: RQSpacing.sm) {
                figure(side: .front, label: "Front")
                figure(side: .back, label: "Back")
            }

            // Legend
            muscleLegend
        }
    }

    // MARK: - Figure

    private func figure(side: BodySide, label: String) -> some View {
        VStack(spacing: RQSpacing.xxs) {
            GeometryReader { geo in
                let canvas = Self.canvas(gender: gender, side: side)
                let scale = min(geo.size.width / canvas.width, geo.size.height / canvas.height)
                BodyView(gender: gender, side: side)
                    .heatmap(heatmapData, colorScale: Self.colorScale)
                    .bodyStyle(.neon)
                    // MuscleMap centres its canvas, not the figure, and the
                    // male back figure sits well left of its canvas — so the
                    // "Back" label under it looked off-centre.
                    .offset(x: canvas.figureOffset * scale)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 240)
            Text(label)
                .font(RQTypography.caption)
                .foregroundColor(RQColors.textTertiary)
        }
    }

    /// MuscleMap's canvas size per figure, and how far the figure's centre
    /// sits from the canvas centre (canvas units, measured from its path data).
    private static func canvas(gender: BodyGender, side: BodySide) -> (width: CGFloat, height: CGFloat, figureOffset: CGFloat) {
        switch (gender, side) {
        case (.male, .front): return (727, 1280, 13)
        case (.male, .back): return (600, 1300, 73)
        case (.female, .front): return (650, 1450, 0)
        default: return (500, 1430, 0)
        }
    }

    /// The trained muscles in repIQ's blue rather than the package's
    /// yellow-to-red workout scale.
    private static let colorScale = HeatmapColorScale(colors: [
        RQColors.track,
        RQColors.accentDeep,
        RQColors.accentLight,
    ])

    // MARK: - Heatmap Data

    private var heatmapData: [MuscleIntensity] {
        var result: [MuscleIntensity] = []
        for (key, sets) in muscleVolume where sets > 0 {
            // Floor at 0.35 so a single set still reads as trained, not as
            // a faint tint of the untrained grey.
            let intensity = max(0.35, min(Double(sets) / 6.0, 1.0))
            let muscles = muscleMappings[key] ?? []
            for muscle in muscles {
                result.append(MuscleIntensity(muscle: muscle, intensity: intensity))
            }
        }
        return result
    }

    /// Maps repIQ muscle group keys to MuscleMap Muscle cases.
    private let muscleMappings: [String: [Muscle]] = [
        "chest":      [.chest],
        "shoulders":  [.deltoids],
        "biceps":     [.biceps],
        "triceps":    [.triceps],
        "forearms":   [.forearm],
        "abs":        [.abs],
        "back":       [.upperBack, .trapezius, .lowerBack],
        "quads":      [.quadriceps],
        "hamstrings": [.hamstring],
        "glutes":     [.gluteal],
        "calves":     [.calves],
    ]

    // MARK: - Legend

    private var activeMuscles: [(name: String, sets: Int)] {
        muscleVolume.filter { $0.value > 0 }
            .sorted { $0.value > $1.value }
            .map { (name: $0.key.capitalized, sets: $0.value) }
    }

    private var muscleLegend: some View {
        Group {
            if !activeMuscles.isEmpty {
                VStack(alignment: .leading, spacing: RQSpacing.xs) {
                    Text("Muscles trained")
                        .font(RQTypography.label)
                        .foregroundColor(RQColors.textSecondary)

                    FlowLayout(spacing: RQSpacing.xs) {
                        ForEach(activeMuscles, id: \.name) { item in
                            HStack(spacing: 4) {
                                Circle()
                                    .fill(colorForMuscle(item.name.lowercased()))
                                    .frame(width: 8, height: 8)
                                Text("\(item.name) (\(item.sets))")
                                    .font(RQTypography.caption)
                                    .foregroundColor(RQColors.textSecondary)
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(colorForMuscle(item.name.lowercased()).opacity(0.12))
                            .cornerRadius(RQRadius.small)
                        }
                    }
                }
            }
        }
    }

    private func colorForMuscle(_ name: String) -> Color {
        // One accent for every muscle: the chip names the muscle, so a
        // per-muscle rainbow only added noise.
        RQColors.accentLight
    }
}
