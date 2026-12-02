import SwiftUI
import Supabase

/// Estimated max for one of your top lifts over a chosen period — the
/// long-range "am I getting stronger" picture that the targets below don't
/// show. e1RM from each session's best working set (Epley), so it's most
/// meaningful for lower-rep work; bodyweight-only lifts are left out.
struct StrengthChartCard: View {
    enum Period: String, CaseIterable, Identifiable {
        case fourWeeks = "4 weeks", threeMonths = "3 months", year = "1 year"
        var id: String { rawValue }
        var days: Int {
            switch self {
            case .fourWeeks: return 28
            case .threeMonths: return 91
            case .year: return 365
            }
        }
    }

    @State private var period: Period = .threeMonths
    @State private var lifts: [TopLiftTrajectory] = []
    @State private var selected: TopLiftTrajectory?
    @State private var history: [ExerciseSessionSnapshot] = []
    @State private var isLoading = true

    private let analytics = AnalyticsService()

    private var points: [ExerciseSessionSnapshot] {
        let cutoff = Calendar.current.date(byAdding: .day, value: -period.days, to: Date()) ?? .distantPast
        return history.filter { $0.date >= cutoff && $0.estimated1RM > 0 }.sorted { $0.date < $1.date }
    }

    var body: some View {
        Group {
            if lifts.isEmpty && isLoading {
                // Hold the card's space while the first load runs (it reads
                // every working set), so the page doesn't jump when it lands.
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .fill(RQColors.glassFill)
                    .frame(height: 370)
                    .overlay(ProgressView().tint(RQColors.textTertiary))
            } else if lifts.isEmpty {
                // Nothing loggable yet: no empty chart. A zero-height view, not
                // EmptyView — SwiftUI never runs `.task` on an EmptyView.
                Color.clear.frame(height: 0)
            } else {
                VStack(alignment: .leading, spacing: RQSpacing.md) {
                    periodPicker
                    VStack(alignment: .leading, spacing: RQSpacing.md) {
                        liftPicker
                        header
                        chart
                    }
                    .padding(RQSpacing.lg)
                    .rqGlass(radius: 22)
                }
            }
        }
        .task { await loadLifts() }
        .onChange(of: selected?.id) { _, _ in Task { await loadHistory() } }
    }

    // MARK: - Pieces

    private var periodPicker: some View {
        HStack(spacing: 0) {
            ForEach(Period.allCases) { option in
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) { period = option }
                } label: {
                    Text(option.rawValue)
                        .font(RQTypography.footnote)
                        .foregroundColor(period == option ? RQColors.accentInk : RQColors.textSecondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .background(Capsule().fill(period == option ? RQColors.accent.opacity(0.18) : .clear))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(Capsule().fill(RQColors.glassFill))
        .overlay(Capsule().strokeBorder(RQColors.glassStroke, lineWidth: 1))
    }

    private var liftPicker: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: RQSpacing.sm) {
                ForEach(lifts) { lift in
                    let isOn = lift.id == selected?.id
                    Button {
                        selected = lift
                    } label: {
                        Text(lift.exerciseName)
                            .font(RQTypography.caption)
                            .foregroundColor(isOn ? RQColors.accentInk : RQColors.textSecondary)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(Capsule().fill(isOn ? RQColors.accent.opacity(0.15) : .clear))
                            .overlay(Capsule().strokeBorder(isOn ? RQColors.accentLight : Color.white.opacity(0.1), lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    @ViewBuilder
    private var header: some View {
        let latest = points.last?.estimated1RM
        let first = points.first?.estimated1RM
        VStack(alignment: .leading, spacing: 2) {
            Text("Estimated max")
                .font(RQTypography.caption)
                .foregroundColor(RQColors.textSecondary)
            HStack(alignment: .firstTextBaseline, spacing: RQSpacing.sm) {
                Text(latest.map { formatWeight($0) } ?? "—")
                    .font(RQFont.outfit(30, .light, relativeTo: .largeTitle))
                    .foregroundColor(RQColors.textPrimary)
                Text(WeightUnit.current.symbol)
                    .font(RQTypography.footnote)
                    .foregroundColor(RQColors.textSecondary)
                Spacer()
                if let latest, let first, first > 0, points.count >= 2 {
                    let change = (latest - first) / first * 100
                    RQTag(
                        text: String(format: "%@%.0f%%", change >= 0 ? "+" : "−", abs(change)),
                        tint: change > 0.5 ? RQColors.stateAdvancing : change < -0.5 ? RQColors.stateBacking : RQColors.stateHolding
                    )
                }
            }
        }
    }

    @ViewBuilder
    private var chart: some View {
        if points.count >= 2 {
            GlowLineChart(values: points.map(\.estimated1RM))
                .frame(height: 120)
                .accessibilityLabel("Estimated max over \(period.rawValue)")
        } else if !isLoading {
            Text(points.isEmpty
                 ? "No \(selected?.exerciseName ?? "sessions") logged in this period."
                 : "Log \(selected?.exerciseName ?? "this lift") once more to see a trend.")
                .font(RQTypography.footnote)
                .foregroundColor(RQColors.textSecondary)
                .frame(maxWidth: .infinity, minHeight: 80)
        }
    }

    // MARK: - Data

    private func loadLifts() async {
        guard let userId = supabase.auth.currentUser?.id else { isLoading = false; return }
        let all = (try? await analytics.fetchTopLiftsTrajectory(userId: userId, limit: 5)) ?? []
        // One chip per exercise, weighted lifts only.
        var seen = Set<UUID>()
        lifts = all.filter { !$0.isBodyweightOnly && seen.insert($0.exerciseId).inserted }
        if selected == nil { selected = lifts.first }
        await loadHistory()
    }

    private func loadHistory() async {
        guard let userId = supabase.auth.currentUser?.id, let selected else { isLoading = false; return }
        isLoading = true
        history = (try? await analytics.fetchExerciseHistory(userId: userId, exerciseId: selected.exerciseId)) ?? []
        isLoading = false
    }

    private func formatWeight(_ w: Double) -> String {
        w.truncatingRemainder(dividingBy: 1) == 0 ? String(format: "%.0f", w) : String(format: "%.1f", w)
    }
}

/// A smooth line with a soft fill below and a glow, scaled to its own range.
struct GlowLineChart: View {
    let values: [Double]

    var body: some View {
        GeometryReader { geo in
            let rect = CGRect(origin: .zero, size: geo.size).insetBy(dx: 4, dy: 8)
            let line = path(in: rect)
            ZStack {
                // Two faint gridlines for scale without numbers.
                ForEach([0.33, 0.66], id: \.self) { f in
                    Path { p in
                        p.move(to: CGPoint(x: rect.minX, y: rect.minY + rect.height * f))
                        p.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + rect.height * f))
                    }
                    .stroke(RQColors.track, lineWidth: 0.6)
                }
                area(line: line, rect: rect)
                    .fill(LinearGradient(colors: [RQColors.accent.opacity(0.35), RQColors.accent.opacity(0)], startPoint: .top, endPoint: .bottom))
                line.stroke(RQColors.accent, lineWidth: 4).blur(radius: 5).opacity(0.6)
                line.stroke(RQColors.accentLight, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                if let last = points(in: rect).last {
                    Circle()
                        .fill(RQColors.textPrimary)
                        .overlay(Circle().stroke(RQColors.accent, lineWidth: 2))
                        .frame(width: 9, height: 9)
                        .position(last)
                        .rqGlow(radius: 6, opacity: 0.7)
                }
            }
        }
    }

    private func points(in rect: CGRect) -> [CGPoint] {
        guard let lo = values.min(), let hi = values.max() else { return [] }
        let span = max(hi - lo, 1)
        return values.enumerated().map { i, v in
            let x = rect.minX + rect.width * CGFloat(i) / CGFloat(max(values.count - 1, 1))
            let y = rect.maxY - rect.height * CGFloat((v - lo) / span)
            return CGPoint(x: x, y: y)
        }
    }

    private func path(in rect: CGRect) -> Path {
        let pts = points(in: rect)
        var p = Path()
        guard let first = pts.first else { return p }
        p.move(to: first)
        for i in 1..<pts.count {
            let prev = pts[i - 1], cur = pts[i]
            let mid = (cur.x - prev.x) / 2
            p.addCurve(to: cur, control1: CGPoint(x: prev.x + mid, y: prev.y), control2: CGPoint(x: cur.x - mid, y: cur.y))
        }
        return p
    }

    private func area(line: Path, rect: CGRect) -> Path {
        var p = line
        let pts = points(in: rect)
        guard let first = pts.first, let last = pts.last else { return p }
        p.addLine(to: CGPoint(x: last.x, y: rect.maxY + 8))
        p.addLine(to: CGPoint(x: first.x, y: rect.maxY + 8))
        p.closeSubpath()
        return p
    }
}
