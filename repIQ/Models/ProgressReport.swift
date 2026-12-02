import Foundation

/// The Progress tab, as one report for one program over one period: a
/// verdict, up to three things to do, three numbers, and the lifts.
/// Built by `ProgressReportService`; every sentence it shows comes from a
/// fixed rule over logged sets, the engine's journal and training maxes.
struct ProgressReport {
    enum Period: Int, CaseIterable, Identifiable, Sendable {
        case fourWeeks = 28, threeMonths = 91, year = 365
        var id: Int { rawValue }
        var title: String {
            switch self {
            case .fourWeeks: return "4 weeks"
            case .threeMonths: return "3 months"
            case .year: return "1 year"
            }
        }
        /// "over 4 weeks", "this year" style phrasing for sentences.
        var phrase: String {
            switch self {
            case .fourWeeks: return "in 4 weeks"
            case .threeMonths: return "in 3 months"
            case .year: return "this year"
            }
        }
    }

    let template: Template
    let period: Period
    let lifts: [LiftReport]
    let insights: [Insight]
    /// Average change in estimated strength across lifts trained at least
    /// twice in the period (training max for 5/3/1 lifts). Nil without data.
    let strengthChange: Double?
    let sessionsDone: Int
    let sessionsPlanned: Int
    let prs: [PRMention]
    let setsHit: Int
    let setsGraded: Int

    var trainedLifts: [LiftReport] { lifts.filter { $0.periodSessions.count > 0 } }
    var untrainedLifts: [LiftReport] { lifts.filter { $0.periodSessions.isEmpty } }
    var movingUp: Int { trainedLifts.filter { $0.status == .movingUp }.count }
    /// Lifts with enough sessions in the period to judge a direction.
    var judged: [LiftReport] { trainedLifts.filter { $0.periodSessions.count >= 2 || $0.isWave } }

    struct PRMention: Sendable {
        let exerciseName: String
        let date: Date
    }
}

/// One thing worth saying, with at most one thing to do about it.
struct Insight: Identifiable {
    enum Kind: Int, Comparable {
        // Lower sorts first: problems before news.
        case stalled, missedDay, paused, slowing, goalBehind, deloadNext, easier, ready, goalOnTrack, prs
        static func < (a: Kind, b: Kind) -> Bool { a.rawValue < b.rawValue }
    }
    enum Tone { case warning, info, good }
    enum Action {
        case openLift(LiftReport)
        case startDay(WorkoutDay)
    }

    let id = UUID()
    let kind: Kind
    let tone: Tone
    let tag: String
    let title: String
    let detail: String
    let action: Action?
    let actionTitle: String?
}

/// One lift on one workout day (the same lift on two days is two reports:
/// the engine keeps their histories apart).
struct LiftReport: Identifiable {
    struct Session: Identifiable {
        let id: UUID
        let date: Date
        let sets: [WorkoutSet]
        var bestWeight: Double { sets.map(\.weight).max() ?? 0 }
        /// Most reps done at the session's best weight.
        var repsAtBest: Int { sets.filter { $0.weight == bestWeight }.map(\.reps).max() ?? 0 }
        var bestE1RM: Double {
            let reliable = sets.filter { $0.reps > 0 && $0.reps <= 12 }
            return (reliable.isEmpty ? sets : reliable).map(\.estimated1RM).max() ?? 0
        }
        /// Average RPE logged at the best weight; nil when none was logged.
        var rpeAtBest: Double? {
            let values = sets.filter { $0.weight == bestWeight }.compactMap(\.rpe)
            return values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
        }
        var graded: Int { sets.filter(\.isGraded).count }
        var hit: Int { sets.filter { $0.hitTarget == true }.count }
        var totalReps: Int { sets.reduce(0) { $0 + $1.reps } }
    }

    enum Status: Equatable {
        case movingUp, holding, stalled, easedBack
        case wave(index: Int)
        case new, notLately
    }

    /// What changed across the period, in the terms that are true for it.
    enum Change {
        /// Best weight moved; reps at it on each side, since a lighter weight
        /// for more reps can still be a stronger session.
        case weight(from: Double, fromReps: Int, to: Double, toReps: Int)
        case reps(from: Int, to: Int, at: Double)
        case trainingMax(from: Double, to: Double)
        case flat(at: Double)
        case notEnough
    }

    let exerciseId: UUID
    let day: WorkoutDay
    let exerciseName: String
    let rule: ProgressionRule
    let mode: TrainingMode
    /// Oldest first; covers the period and the one before it (for "slowing").
    let sessions: [Session]
    let periodStart: Date
    let trainingMaxes: [TrainingMax]
    let nextWeight: Double?
    let nextReps: Int?
    let nextReasoning: String?
    let lastDecision: ProgressionDecision?
    /// How many of the latest engine rows in a row held the same target.
    let holdStreak: Int
    let waveIndex: Int?

    var id: String { "\(exerciseId)-\(day.id)" }
    var isWave: Bool { rule == .wave531 }
    var periodSessions: [Session] { sessions.filter { $0.date >= periodStart } }
    var priorSessions: [Session] { sessions.filter { $0.date < periodStart } }
    var lastTrained: Date? { sessions.last?.date }

    var change: Change {
        if isWave {
            let inPeriod = trainingMaxes.filter { $0.createdAt >= periodStart }
            let before = trainingMaxes.last { $0.createdAt < periodStart }
            guard let last = trainingMaxes.last else { return .notEnough }
            let first = before ?? inPeriod.first ?? last
            return first.value == last.value ? .flat(at: last.value) : .trainingMax(from: first.value, to: last.value)
        }
        let s = periodSessions
        guard let first = s.first, let last = s.last, s.count >= 2 else { return .notEnough }
        if abs(last.bestWeight - first.bestWeight) >= 0.01 {
            return .weight(from: first.bestWeight, fromReps: first.repsAtBest, to: last.bestWeight, toReps: last.repsAtBest)
        }
        if last.repsAtBest != first.repsAtBest {
            return .reps(from: first.repsAtBest, to: last.repsAtBest, at: last.bestWeight)
        }
        return .flat(at: last.bestWeight)
    }

    /// Relative change in estimated strength over a list of sessions.
    static func strengthChange(_ s: [Session]) -> Double? {
        guard let first = s.first?.bestE1RM, let last = s.last?.bestE1RM, s.count >= 2, first > 0 else { return nil }
        return (last - first) / first
    }

    var periodStrengthChange: Double? {
        if isWave {
            // Only cycle verdicts measure strength. A reset is the program
            // restarting lighter on purpose (a missed + set, or time off),
            // and reading it as lost strength would paint a by-the-book
            // restart red.
            // No verdict in the period means mid-cycle, not flat: nil, so
            // the tab says "on schedule" rather than implying a stall.
            var growth = 1.0
            var verdicts = 0
            for (previous, row) in zip(trainingMaxes, trainingMaxes.dropFirst())
            where row.createdAt >= periodStart && row.source != .reset && previous.value > 0 {
                growth *= row.value / previous.value
                verdicts += 1
            }
            return verdicts > 0 ? growth - 1 : nil
        }
        return Self.strengthChange(periodSessions)
    }

    /// When the best working weight last went past everything before it.
    var lastRaised: Date? {
        var best = 0.0
        var raised: Date?
        for session in sessions {
            if session.bestWeight > best + 0.01 {
                if best > 0 { raised = session.date }
                best = session.bestWeight
            }
        }
        return raised
    }

    var status: Status {
        if isWave { return .wave(index: waveIndex ?? 0) }
        if periodSessions.isEmpty { return .notLately }
        if periodSessions.count < 2 { return .new }
        if holdStreak >= 3 { return .stalled }
        if lastDecision == .deload || lastDecision == .deloadVolume { return .easedBack }
        // The same measure as the tab's strength number, so a row can't
        // say "holding" under a headline its own gain helped raise.
        if case let .reps(from, to, _) = change { return to > from ? .movingUp : .holding }
        guard let change = periodStrengthChange else { return .holding }
        return change >= 0.01 ? .movingUp : .holding
    }

    var nextTarget: String? {
        guard let reps = nextReps, reps > 0 else { return nil }
        guard let weight = nextWeight, weight > 0 else { return "\(reps) reps" }
        return "\(Self.format(weight)) × \(reps)"
    }

    static func format(_ w: Double) -> String {
        w.truncatingRemainder(dividingBy: 1) == 0 ? String(format: "%.0f", w) : String(format: "%.1f", w)
    }
}
