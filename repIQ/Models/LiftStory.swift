import Foundation

/// One `progression_log` row, read for a lift's story: what the engine (or a
/// program rule) decided after a session, and the prescription it set.
struct LiftStoryDecisionRow: Decodable, Sendable {
    let workoutDayId: UUID?
    /// The session that produced the row. Nil for rows written before
    /// `20261202_progression_log_session.sql`; those are matched by time.
    let sessionId: UUID?
    let decision: ProgressionDecision
    let targetWeight: Double
    let targetRepsLow: Int
    let targetRepsHigh: Int
    let reasoning: String?
    /// Set only by program rules (5/3/1: the wave the next session runs).
    let programWeek: Int?
    let createdAt: Date

    enum CodingKeys: String, CodingKey {
        case workoutDayId = "workout_day_id"
        case sessionId = "session_id"
        case decision
        case targetWeight = "target_weight"
        case targetRepsLow = "target_reps_low"
        case targetRepsHigh = "target_reps_high"
        case reasoning
        case programWeek = "mesocycle_week"
        case createdAt = "created_at"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        workoutDayId = try c.decodeIfPresent(UUID.self, forKey: .workoutDayId)
        sessionId = try c.decodeIfPresent(UUID.self, forKey: .sessionId)
        decision = ProgressionDecision(rawValue: try c.decode(String.self, forKey: .decision)) ?? .maintain
        targetWeight = try c.decode(Double.self, forKey: .targetWeight)
        targetRepsLow = try c.decode(Int.self, forKey: .targetRepsLow)
        targetRepsHigh = try c.decode(Int.self, forKey: .targetRepsHigh)
        reasoning = try c.decodeIfPresent(String.self, forKey: .reasoning)
        programWeek = try c.decodeIfPresent(Int.self, forKey: .programWeek)
        createdAt = try c.decode(Date.self, forKey: .createdAt)
    }

    init(workoutDayId: UUID?, sessionId: UUID? = nil, decision: ProgressionDecision, targetWeight: Double, targetRepsLow: Int,
         targetRepsHigh: Int, reasoning: String?, programWeek: Int?, createdAt: Date) {
        self.workoutDayId = workoutDayId
        self.sessionId = sessionId
        self.decision = decision
        self.targetWeight = targetWeight
        self.targetRepsLow = targetRepsLow
        self.targetRepsHigh = targetRepsHigh
        self.reasoning = reasoning
        self.programWeek = programWeek
        self.createdAt = createdAt
    }
}

/// Everything the story is built from, as fetched.
struct LiftStoryData: Sendable {
    let sessions: [WorkoutSession]
    /// Working sets only.
    let sets: [WorkoutSet]
    let decisions: [LiftStoryDecisionRow]
    let trainingMaxes: [TrainingMax]
    let dayNames: [UUID: String]
}

/// A lift's history told with the engine's side of it: each session, what it
/// changed for next time and why, training max moves and time away. Built by
/// `LiftStory.build`, which is pure so the matching rules can be tested.
struct LiftStory {
    enum Tone { case advancing, building, holding, backing, neutral }

    struct Decision {
        let headline: String
        let reason: String?
        let tone: Tone
    }

    enum Record {
        case heaviest
        /// More reps at a weight than ever before at that weight.
        case reps(at: Double)
        case mostReps

        var label: String {
            switch self {
            case .heaviest: return "Heaviest yet"
            case .reps(let weight): return "Rep record at \(LiftReport.format(weight))"
            case .mostReps: return "Most reps yet"
            }
        }
    }

    struct Session: Identifiable {
        let id: UUID
        let date: Date
        let dayName: String?
        let sets: [WorkoutSet]
        let record: Record?
        let decision: Decision?
        var graded: Int { sets.filter(\.isGraded).count }
        var hit: Int { sets.filter { $0.hitTarget == true }.count }
    }

    struct TrainingMaxChange: Identifiable {
        let id: UUID
        let date: Date
        let headline: String
        let detail: String?
        let tone: Tone
    }

    enum Event: Identifiable {
        case session(Session)
        case trainingMax(TrainingMaxChange)
        case gap(id: String, date: Date, days: Int)
        /// The program's cycle was restarted (`CycleRestart`).
        case restart(id: String, date: Date, headline: String)

        var id: String {
            switch self {
            case .session(let s): return "s-\(s.id)"
            case .trainingMax(let t): return "t-\(t.id)"
            case .gap(let id, _, _): return id
            case .restart(let id, _, _): return id
            }
        }

        var date: Date {
            switch self {
            case .session(let s): return s.date
            case .trainingMax(let t): return t.date
            case .gap(_, let date, _): return date
            case .restart(_, let date, _): return date
            }
        }
    }

    struct Month: Identifiable {
        let start: Date
        let events: [Event]
        var id: Date { start }
    }

    struct NextTarget: Identifiable {
        let dayId: UUID
        let dayName: String
        let text: String
        var id: UUID { dayId }
    }

    /// First and latest estimated max (reps for a bodyweight lift).
    struct Change {
        let from: Double
        let to: Double
        let isReps: Bool
        var percent: Double { from > 0 ? (to - from) / from * 100 : 0 }
    }

    let months: [Month]
    let nextTargets: [NextTarget]
    let days: [(id: UUID, name: String)]
    let firstDate: Date?
    let sessionCount: Int
    let heaviest: (weight: Double, reps: Int)?
    let targetsHit: (hit: Int, graded: Int)
    let change: Change?

    var isEmpty: Bool { sessionCount == 0 }

    /// Time off worth calling out. A weekly lift misses one session at 14
    /// days, which is ordinary; three weeks is a break.
    static let gapDays = 21

    // MARK: - Build

    static func build(_ data: LiftStoryData, dayFilter: UUID? = nil, calendar: Calendar = .current) -> LiftStory {
        let setsBySession = Dictionary(grouping: data.sets, by: \.sessionId)
        let allSessions = data.sessions
            .filter { setsBySession[$0.id]?.isEmpty == false }
            .sorted { $0.startedAt < $1.startedAt }
        let isBodyweight = data.sets.allSatisfy { $0.weight <= 0 }

        let decisionBySession = matchDecisions(data.decisions, to: allSessions)
        let records = recordsBySession(allSessions, setsBySession: setsBySession, isBodyweight: isBodyweight)

        let dayIds = Set(allSessions.compactMap(\.workoutDayId))
        let days = dayIds.compactMap { id in data.dayNames[id].map { (id: id, name: $0) } }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        let showDayNames = days.count > 1 && dayFilter == nil

        let sessions = allSessions.filter { dayFilter == nil || $0.workoutDayId == dayFilter }
        var events: [Event] = []
        var previous: WorkoutSession?
        for session in sessions {
            let sets = (setsBySession[session.id] ?? []).sorted { $0.setNumber < $1.setNumber }
            events.append(.session(Session(
                id: session.id,
                date: session.startedAt,
                dayName: showDayNames ? session.workoutDayId.flatMap { data.dayNames[$0] } : nil,
                sets: sets,
                record: records[session.id],
                decision: decisionBySession[session.id].map(describe)
            )))
            if let previous {
                let gap = calendar.dateComponents(
                    [.day], from: calendar.startOfDay(for: previous.startedAt), to: calendar.startOfDay(for: session.startedAt)
                ).day ?? 0
                if gap >= gapDays {
                    // Just before the session that ended it, so it reads under it.
                    events.append(.gap(id: "g-\(session.id)", date: session.startedAt.addingTimeInterval(-1), days: gap))
                }
            }
            previous = session
        }
        events += trainingMaxChanges(
            data.trainingMaxes, sessions: allSessions, dayFilter: dayFilter,
            restarts: data.decisions.filter(isRestart)
        ).map(Event.trainingMax)
        // A restart writes a row per day, and one chosen mid-workout writes
        // its day's row again when the workout finishes: one event per date.
        var seenRestarts: Set<Date> = []
        for row in data.decisions.sorted(by: { $0.createdAt < $1.createdAt })
        where isRestart(row) && (dayFilter == nil || row.workoutDayId == dayFilter) {
            guard seenRestarts.insert(calendar.startOfDay(for: row.createdAt)).inserted else { continue }
            events.append(.restart(
                id: "r-\(row.createdAt.timeIntervalSince1970)",
                date: row.createdAt,
                headline: CycleRestart.isEase(reasoning: row.reasoning)
                    ? "Cycle restarted · lowered to \(prescription(row))"
                    : "Cycle restarted · next: \(waveText(row))"
            ))
        }
        events.sort { $0.date > $1.date }

        let grouped = Dictionary(grouping: events) {
            calendar.date(from: calendar.dateComponents([.year, .month], from: $0.date)) ?? $0.date
        }
        let months = grouped.map { Month(start: $0.key, events: $0.value) }.sorted { $0.start > $1.start }

        let filteredSets = sessions.flatMap { setsBySession[$0.id] ?? [] }
        let heaviestSet = isBodyweight ? nil : filteredSets.max {
            ($0.weight, $0.reps) < ($1.weight, $1.reps)
        }

        return LiftStory(
            months: months,
            nextTargets: nextTargets(data.decisions, dayNames: data.dayNames, dayFilter: dayFilter, dayIds: dayIds),
            days: days,
            firstDate: sessions.first?.startedAt,
            sessionCount: sessions.count,
            heaviest: heaviestSet.map { ($0.weight, $0.reps) },
            targetsHit: (filteredSets.filter { $0.hitTarget == true }.count, filteredSets.filter(\.isGraded).count),
            // First to latest only within one day: across days the rep ranges
            // differ (a 5/3/1 top set vs its 5×10 BBB), so the ends aren't
            // the same kind of session.
            change: Set(sessions.compactMap(\.workoutDayId)).count == 1
                ? change(sessions, setsBySession: setsBySession, isBodyweight: isBodyweight)
                : nil
        )
    }

    /// Rows carry the session that produced them. Rows written before that
    /// column existed are matched by time: a row is written when a session is
    /// finalized, so it belongs to the latest session on its day *created*
    /// before it. Creation time, not the workout's date: a backdated workout
    /// is dated in the past but created, and finalized, now. An inferred
    /// match never takes a session that has a stored row. When two rows land
    /// on one session the later one wins, as it does for the next prescription.
    static func matchDecisions(_ rows: [LiftStoryDecisionRow], to sessions: [WorkoutSession]) -> [UUID: LiftStoryDecisionRow] {
        let known = Set(sessions.map(\.id))
        var result: [UUID: LiftStoryDecisionRow] = [:]
        var linked: Set<UUID> = []
        let rows = rows.filter { !isRestart($0) }
        for row in rows.sorted(by: { $0.createdAt < $1.createdAt }) {
            guard let id = row.sessionId, known.contains(id) else { continue }
            result[id] = row
            linked.insert(id)
        }

        let byDay = Dictionary(grouping: sessions.filter { $0.workoutDayId != nil }, by: { $0.workoutDayId! })
            .mapValues { $0.sorted { $0.createdAt < $1.createdAt } }
        for row in rows.sorted(by: { $0.createdAt < $1.createdAt }) where row.sessionId == nil {
            guard let dayId = row.workoutDayId,
                  let owner = byDay[dayId]?.last(where: { $0.createdAt <= row.createdAt }),
                  !linked.contains(owner.id) else { continue }
            result[owner.id] = row
        }
        return result
    }

    /// Records are the lift's, not a day's: judged across every session.
    /// The same rules as the logger's inline PRs: heaviest weight ever, or
    /// more reps at a weight than ever before at that exact weight — which
    /// needs an earlier mark there, so a first session at a lighter weight
    /// (a BBB day beside the heavy one) isn't a record over anything.
    /// (An e1RM comparison isn't used: across 5- and 15-rep sets it calls
    /// 155 × 13 a better set than 155 × 15.)
    private static func recordsBySession(
        _ sessions: [WorkoutSession], setsBySession: [UUID: [WorkoutSet]], isBodyweight: Bool
    ) -> [UUID: Record] {
        var result: [UUID: Record] = [:]
        var earlier: [WorkoutSet] = []
        for session in sessions {
            let sets = setsBySession[session.id] ?? []
            if !earlier.isEmpty {
                if isBodyweight {
                    let best = earlier.map(\.reps).max() ?? 0
                    if (sets.map(\.reps).max() ?? 0) > best { result[session.id] = .mostReps }
                } else if (sets.map(\.weight).max() ?? 0) > (earlier.map(\.weight).max() ?? 0) + 0.001 {
                    result[session.id] = .heaviest
                } else {
                    let records = sets.filter { set in
                        let mark = earlier.filter { abs($0.weight - set.weight) < 0.001 }.map(\.reps).max()
                        return mark.map { set.reps > $0 } ?? false
                    }
                    if let best = records.max(by: { ($0.weight, $0.reps) < ($1.weight, $1.reps) }) {
                        result[session.id] = .reps(at: best.weight)
                    }
                }
            }
            earlier += sets
        }
        return result
    }

    /// The Progress tab's measure: best e1RM from sets of 12 reps or fewer,
    /// falling back to all sets when there are none.
    private static func reliableE1RM(_ sets: [WorkoutSet]) -> Double {
        let reliable = sets.filter { $0.reps > 0 && $0.reps <= 12 }
        return (reliable.isEmpty ? sets : reliable).map(\.estimated1RM).max() ?? 0
    }

    private static func change(_ sessions: [WorkoutSession], setsBySession: [UUID: [WorkoutSet]], isBodyweight: Bool) -> Change? {
        let values = sessions.map { session -> Double in
            let sets = setsBySession[session.id] ?? []
            return isBodyweight ? Double(sets.map(\.reps).max() ?? 0) : reliableE1RM(sets)
        }.filter { $0 > 0 }
        guard values.count >= 2, let first = values.first, let last = values.last else { return nil }
        return Change(from: first, to: last, isReps: isBodyweight)
    }

    // MARK: - Wording

    /// A program-wide restart, not a session's output: it stands on its own
    /// in the story instead of overwriting the decision before it.
    static func isRestart(_ row: LiftStoryDecisionRow) -> Bool {
        CycleRestart.isRestart(decision: row.decision, programWeek: row.programWeek)
            || CycleRestart.isEase(reasoning: row.reasoning)
    }

    /// "5s week · 170 × 5+".
    static func waveText(_ row: LiftStoryDecisionRow) -> String {
        let wave = WaveProgression.wave(at: row.programWeek ?? 0)
        return "\(wave.name) week · \(prescription(row))\(wave.isDeload ? "" : "+")"
    }

    static func prescription(_ row: LiftStoryDecisionRow) -> String {
        // A spread is the pre-rewrite engine's range; the live engine writes
        // one rep goal, and the logger prescribes the low end (see clampedTarget).
        let reps = min(row.targetRepsLow, row.targetRepsHigh)
        return row.targetWeight > 0 ? "\(LiftReport.format(row.targetWeight)) × \(reps)" : "\(reps) reps"
    }

    static func describe(_ row: LiftStoryDecisionRow) -> Decision {
        let target = prescription(row)
        if row.programWeek != nil {
            let next = waveText(row)
            guard row.decision.isVerdict else {
                return Decision(headline: "Next: \(next)", reason: nil, tone: .neutral)
            }
            let tone: Tone = row.decision == .increaseWeight ? .advancing : row.decision == .maintain ? .holding : .backing
            return Decision(headline: "Cycle done · next: \(next)", reason: nil, tone: tone)
        }

        // Legacy rows carry the removed model's prose; don't present it as the
        // live engine's reasoning.
        let isLegacy = row.targetRepsLow != row.targetRepsHigh
        let reason = isLegacy ? nil : row.reasoning?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        switch row.decision {
        case .increaseWeight:
            return Decision(headline: row.targetWeight > 0 ? "Raised to \(target)" : "Ready for added weight", reason: reason, tone: .advancing)
        case .increaseReps:
            return Decision(headline: "Next: \(target), building reps", reason: reason, tone: .building)
        case .maintain:
            return Decision(headline: "Holding at \(target)", reason: reason, tone: .holding)
        case .deload:
            // A performance deload is offered, not applied; the next session
            // shows whether it was taken.
            return Decision(headline: "Suggested easing back to \(target)", reason: reason, tone: .backing)
        case .deloadVolume:
            return Decision(headline: "Fewer reps next: \(target)", reason: reason, tone: .backing)
        case .wave:
            return Decision(headline: "Next: \(target)", reason: reason, tone: .neutral)
        }
    }

    /// A TM entered in the logger is set during a session, before its sets;
    /// a cycle verdict is written when the session is finalized. Each is
    /// placed beside the session it belongs to (the latest one *created*
    /// before it, so backdated workouts line up) rather than at its own
    /// timestamp, which would put a TM set mid-workout above that workout.
    /// With a day filter, only changes made during that day's sessions show:
    /// the TM belongs to the 5/3/1 day, not to a BBB day that reads it.
    /// A TM written by a cycle restart sits at the restart itself, and under
    /// a day filter shows when that day was part of the restart.
    static func trainingMaxChanges(
        _ rows: [TrainingMax], sessions: [WorkoutSession] = [], dayFilter: UUID? = nil,
        restarts: [LiftStoryDecisionRow] = []
    ) -> [TrainingMaxChange] {
        let byCreation = sessions.sorted { $0.createdAt < $1.createdAt }
        let sorted = rows.sorted { $0.createdAt < $1.createdAt }
        var result: [TrainingMaxChange] = []
        var previous: Double?
        for row in sorted {
            let value = LiftReport.format(row.value)
            let from = previous.map { LiftReport.format($0) }
            let headline: String, detail: String?, tone: Tone
            switch row.source {
            case .manual, .estimated:
                headline = from.map { "Training max changed \($0) → \(value)" } ?? "Training max set at \(value)"
                detail = row.source == .estimated && previous == nil ? "From your best logged set" : nil
                tone = .neutral
            case .bump:
                headline = "Training max raised \(from ?? "") → \(value)"
                detail = nil
                tone = .advancing
            case .hold:
                headline = "Training max held at \(value)"
                detail = "The cycle's + sets didn't clear it"
                tone = .holding
            case .reset:
                headline = "Training max lowered \(from ?? "") → \(value)"
                detail = "Restarting lighter"
                tone = .backing
            case .recalibrated:
                headline = "Training max reset \(from ?? "") → \(value)"
                detail = "Matched to what your + sets showed"
                tone = .advancing
            }
            var date = row.createdAt
            let restartRows = restarts.filter { abs($0.createdAt.timeIntervalSince(row.createdAt)) < 1 }
            if !restartRows.isEmpty {
                previous = row.value
                if let dayFilter, !restartRows.contains(where: { $0.workoutDayId == dayFilter }) { continue }
                // Just under the restart's own line.
                date = row.createdAt.addingTimeInterval(-0.5)
                result.append(TrainingMaxChange(id: row.id, date: date, headline: headline, detail: "Part of the cycle restart", tone: tone))
                continue
            }
            let owner = byCreation.last(where: { $0.createdAt <= row.createdAt })
            if let owner {
                let setInLogger = row.source == .manual || row.source == .estimated
                date = owner.startedAt.addingTimeInterval(setInLogger ? -1 : 1)
            }
            previous = row.value
            if let dayFilter, owner?.workoutDayId != dayFilter { continue }
            result.append(TrainingMaxChange(id: row.id, date: date, headline: headline, detail: detail, tone: tone))
        }
        return result
    }

    private static func nextTargets(
        _ rows: [LiftStoryDecisionRow], dayNames: [UUID: String], dayFilter: UUID?, dayIds: Set<UUID>
    ) -> [NextTarget] {
        var latest: [UUID: LiftStoryDecisionRow] = [:]
        for row in rows {
            guard let day = row.workoutDayId, dayIds.contains(day), dayFilter == nil || day == dayFilter else { continue }
            if let current = latest[day], current.createdAt >= row.createdAt { continue }
            latest[day] = row
        }
        return latest.compactMap { day, row in
            guard let name = dayNames[day] else { return nil }
            var text = prescription(row)
            if let week = row.programWeek {
                let wave = WaveProgression.wave(at: week)
                text = "\(wave.name) week · \(text)\(wave.isDeload ? "" : "+")"
            }
            return NextTarget(dayId: day, dayName: name, text: text)
        }
        .sorted { $0.dayName.localizedStandardCompare($1.dayName) == .orderedAscending }
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
