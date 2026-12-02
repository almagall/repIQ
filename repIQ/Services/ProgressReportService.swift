import Foundation
import Supabase

/// Builds a `ProgressReport` for one program over one period. Reads the
/// program's sessions and sets (this period and the one before, for pace),
/// the engine's journal, 5/3/1 training maxes, PR rows and weight goals,
/// then turns them into a verdict and ranked insights with fixed rules.
struct ProgressReportService {

    func fetch(userId: UUID, template: Template, period: ProgressReport.Period) async throws -> ProgressReport {
        let days = (template.workoutDays ?? []).sorted { $0.sortOrder < $1.sortOrder }
        let dayIds = days.map(\.id)
        let now = Date()
        let calendar = Calendar.current
        let periodStart = calendar.date(byAdding: .day, value: -period.rawValue, to: now) ?? now
        let windowStart = calendar.date(byAdding: .day, value: -period.rawValue * 2, to: now) ?? now
        let iso = ISO8601DateFormatter()

        guard !dayIds.isEmpty else {
            return ProgressReport(template: template, period: period, lifts: [], insights: [], strengthChange: nil,
                                  sessionsDone: 0, sessionsPlanned: 0, prs: [], setsHit: 0, setsGraded: 0)
        }

        // Every completed session on the program (dates only), for rhythm
        // and the planned count; sets only for the window.
        let allSessions: [WorkoutSession] = try await supabase.from("workout_sessions")
            .select()
            .eq("user_id", value: userId.uuidString)
            .eq("status", value: "completed")
            .in("workout_day_id", values: dayIds.map(\.uuidString))
            .order("started_at", ascending: true)
            .execute()
            .value
        let windowSessions = allSessions.filter { $0.startedAt >= windowStart }
        let sessionById = Dictionary(uniqueKeysWithValues: windowSessions.map { ($0.id, $0) })
        let sets = try await fetchSets(sessionIds: windowSessions.map(\.id))

        // Engine journal, newest first.
        struct Row: Decodable {
            let exercise_id: UUID
            let workout_day_id: UUID?
            let decision: String
            let target_weight: Double?
            let target_reps_low: Int?
            let reasoning: String?
            let mesocycle_week: Int?
        }
        let rows: [Row] = try await supabase.from("progression_log")
            .select("exercise_id, workout_day_id, decision, target_weight, target_reps_low, reasoning, mesocycle_week")
            .eq("user_id", value: userId.uuidString)
            .in("workout_day_id", values: dayIds.map(\.uuidString))
            .order("created_at", ascending: false)
            .limit(1000)
            .execute()
            .value
        let rowsByKey = Dictionary(grouping: rows) { "\($0.exercise_id)-\($0.workout_day_id?.uuidString ?? "")" }

        let exerciseIds = Array(Set(days.flatMap { $0.exercises ?? [] }.map(\.exerciseId)))
        let waveIds = Array(Set(days.flatMap { $0.exercises ?? [] }.filter { $0.progressionRule == .wave531 }.map(\.exerciseId)))
        var trainingMaxes: [UUID: [TrainingMax]] = [:]
        if !waveIds.isEmpty {
            let all: [TrainingMax] = try await supabase.from("training_maxes")
                .select()
                .eq("user_id", value: userId.uuidString)
                .in("exercise_id", values: waveIds.map(\.uuidString))
                .order("created_at", ascending: true)
                .execute()
                .value
            trainingMaxes = Dictionary(grouping: all, by: \.exerciseId)
        }

        // Lifts
        var lifts: [LiftReport] = []
        for day in days {
            for dayExercise in (day.exercises ?? []).sorted(by: { $0.sortOrder < $1.sortOrder }) {
                let liftSets = sets.filter {
                    $0.exerciseId == dayExercise.exerciseId && sessionById[$0.sessionId]?.workoutDayId == day.id
                }
                let sessions = Dictionary(grouping: liftSets, by: \.sessionId).compactMap { id, sets -> LiftReport.Session? in
                    guard let session = sessionById[id] else { return nil }
                    return .init(id: id, date: session.startedAt, sets: sets.sorted { $0.setNumber < $1.setNumber })
                }.sorted { $0.date < $1.date }

                let key = "\(dayExercise.exerciseId)-\(day.id.uuidString)"
                let liftRows = rowsByKey[key] ?? []
                let engineRows = liftRows.filter { $0.decision != ProgressionDecision.wave.rawValue }
                var holdStreak = 0
                if let first = engineRows.first {
                    for row in engineRows {
                        guard row.decision == ProgressionDecision.maintain.rawValue,
                              row.target_weight == first.target_weight, row.target_reps_low == first.target_reps_low else { break }
                        holdStreak += 1
                    }
                }
                let latest = liftRows.first
                lifts.append(LiftReport(
                    exerciseId: dayExercise.exerciseId,
                    day: day,
                    exerciseName: dayExercise.exercise?.name ?? "Exercise",
                    rule: dayExercise.progressionRule,
                    mode: dayExercise.trainingMode,
                    sessions: sessions,
                    periodStart: periodStart,
                    trainingMaxes: trainingMaxes[dayExercise.exerciseId] ?? [],
                    nextWeight: latest?.target_weight,
                    nextReps: latest?.target_reps_low,
                    nextReasoning: latest?.reasoning,
                    lastDecision: engineRows.first.flatMap { ProgressionDecision(rawValue: $0.decision) },
                    holdStreak: holdStreak,
                    waveIndex: latest.map { ($0.mesocycle_week ?? 0) % WaveProgression.waves.count }
                ))
            }
        }

        // Numbers
        let periodSessions = allSessions.filter { $0.startedAt >= periodStart }
        let firstEver = allSessions.first?.startedAt ?? now
        let plannedFrom = max(periodStart, firstEver)
        let weeks = max(1.0, now.timeIntervalSince(plannedFrom) / (7 * 86_400))
        let planned = Int((Double(days.count) * weeks).rounded())

        let periodSets = sets.filter { (sessionById[$0.sessionId]?.startedAt ?? .distantPast) >= periodStart }
        let graded = periodSets.filter(\.isGraded)
        let hit = graded.filter { $0.hitTarget == true }.count

        let changes = lifts.compactMap { lift -> Double? in
            guard lift.periodSessions.count >= 2 || lift.isWave else { return nil }
            return lift.periodStrengthChange
        }
        let strengthChange = changes.isEmpty ? nil : changes.reduce(0, +) / Double(changes.count)

        let prs = try await fetchPRs(userId: userId, exerciseIds: exerciseIds, since: periodStart, lifts: lifts, iso: iso)
        let goals = (try? await GoalService().fetchActiveGoals(userId: userId)) ?? []

        let insights = InsightRules.build(
            lifts: lifts, days: days, allSessions: allSessions, prs: prs, goals: goals, period: period, now: now
        )

        return ProgressReport(
            template: template, period: period, lifts: lifts, insights: insights,
            strengthChange: strengthChange, sessionsDone: periodSessions.count, sessionsPlanned: max(planned, periodSessions.count),
            prs: prs, setsHit: hit, setsGraded: graded.count
        )
    }

    /// PostgREST caps a response at 1,000 rows, so page through.
    private func fetchSets(sessionIds: [UUID]) async throws -> [WorkoutSet] {
        guard !sessionIds.isEmpty else { return [] }
        var result: [WorkoutSet] = []
        for chunk in stride(from: 0, to: sessionIds.count, by: 100).map({ Array(sessionIds[$0..<min($0 + 100, sessionIds.count)]) }) {
            var offset = 0
            while true {
                let page: [WorkoutSet] = try await supabase.from("workout_sets")
                    .select()
                    .in("session_id", values: chunk.map(\.uuidString))
                    .eq("set_type", value: "working")
                    .range(from: offset, to: offset + 999)
                    .execute()
                    .value
                result += page
                if page.count < 1000 { break }
                offset += 1000
            }
        }
        return result
    }

    private func fetchPRs(userId: UUID, exerciseIds: [UUID], since: Date, lifts: [LiftReport], iso: ISO8601DateFormatter) async throws -> [ProgressReport.PRMention] {
        guard !exerciseIds.isEmpty else { return [] }
        struct Row: Decodable { let exercise_id: UUID; let session_id: UUID?; let achieved_at: Date }
        let rows: [Row] = (try? await supabase.from("personal_records")
            .select("exercise_id, session_id, achieved_at")
            .eq("user_id", value: userId.uuidString)
            .in("exercise_id", values: exerciseIds.map(\.uuidString))
            .in("record_type", values: ["weight", "estimated_1rm"])
            .gte("achieved_at", value: iso.string(from: since))
            .order("achieved_at", ascending: false)
            .execute()
            .value) ?? []
        // One mention per lift per session: a weight PR and an e1RM PR from
        // the same set are one achievement.
        var seen = Set<String>()
        let names = Dictionary(lifts.map { ($0.exerciseId, $0.exerciseName) }, uniquingKeysWith: { a, _ in a })
        return rows.compactMap { row in
            let key = "\(row.exercise_id)-\(row.session_id?.uuidString ?? "\(row.achieved_at)")"
            guard seen.insert(key).inserted, let name = names[row.exercise_id] else { return nil }
            return .init(exerciseName: name, date: row.achieved_at)
        }
    }
}

/// The rules behind "Do this next". Each returns at most one card per
/// subject; the report keeps the three most important.
enum InsightRules {
    static func build(
        lifts: [LiftReport],
        days: [WorkoutDay],
        allSessions: [WorkoutSession],
        prs: [ProgressReport.PRMention],
        goals: [Goal],
        period: ProgressReport.Period,
        now: Date
    ) -> [Insight] {
        var cards: [Insight] = []
        let calendar = Calendar.current
        func daysSince(_ date: Date) -> Int {
            calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)).day ?? 0
        }

        // Paused: nothing on the program for two weeks.
        if let last = allSessions.last?.startedAt, daysSince(last) >= 14 {
            let next = days.first
            cards.append(Insight(
                kind: .paused, tone: .info, tag: "Paused",
                title: "No sessions in \(daysSince(last)) days",
                detail: "Your next workout will offer to ease you back in, so the first session back isn't a shock.",
                action: next.map { .startDay($0) }, actionTitle: next.map { "Start \($0.name)" }
            ))
        } else {
            // Missed day: one day of the program falling behind the others.
            let lastByDay = Dictionary(grouping: allSessions, by: \.workoutDayId).compactMapValues { $0.map(\.startedAt).max() }
            let mostRecent = allSessions.last?.startedAt
            let overdue = days.compactMap { day -> (WorkoutDay, Int)? in
                guard let last = lastByDay[day.id], let mostRecent, last < mostRecent else { return nil }
                let gap = daysSince(last)
                // Past two months the day has left the rotation; calling
                // it overdue would nag about a choice already made.
                return (10...60).contains(gap) ? (day, gap) : nil
            }.max { $0.1 < $1.1 }
            if let (day, gap) = overdue {
                cards.append(Insight(
                    kind: .missedDay, tone: .info, tag: "Overdue",
                    title: "\(day.name) hasn't been trained in \(gap) days",
                    detail: "The other days have moved on without it. Those lifts only progress when the day gets done.",
                    action: .startDay(day), actionTitle: "Start \(day.name)"
                ))
            }
        }

        for lift in lifts where !lift.isWave {
            // Stalled: the same target three sessions running.
            if lift.status == .stalled, let target = lift.nextTarget {
                let advice = lift.mode == .hypertrophy
                    ? "Try for one more rep on your last set, or take a lighter week to reset."
                    : "A lighter week usually breaks this. Logging RPE also helps the engine read it."
                cards.append(Insight(
                    kind: .stalled, tone: .warning, tag: "Stalled",
                    title: "\(lift.exerciseName) held at \(target) for \(lift.holdStreak) sessions",
                    detail: advice, action: .openLift(lift), actionTitle: "See \(lift.exerciseName)"
                ))
                continue
            }

            // Slowing: this period's gain under half the last one's.
            if let now = LiftReport.strengthChange(lift.periodSessions),
               let before = LiftReport.strengthChange(lift.priorSessions),
               before >= 0.02, now < before / 2 {
                cards.append(Insight(
                    kind: .slowing, tone: .warning, tag: "Slowing",
                    title: "\(lift.exerciseName) is progressing more slowly",
                    detail: "\(percent(before)) in the \(period.title) before, \(percent(now)) in the last \(period.title). Sleep, food or a lighter week usually restore the pace.",
                    action: .openLift(lift), actionTitle: "See \(lift.exerciseName)"
                ))
                continue
            }

            // Easier at the same weight: logged effort dropping.
            let atWeight = lift.periodSessions
            if let first = atWeight.first, let last = atWeight.last, atWeight.count >= 2,
               abs(first.bestWeight - last.bestWeight) < 0.01,
               let rpeBefore = first.rpeAtBest, let rpeNow = last.rpeAtBest, rpeBefore - rpeNow >= 1 {
                cards.append(Insight(
                    kind: .easier, tone: .good, tag: "Easier",
                    title: "\(LiftReport.format(last.bestWeight)) on \(lift.exerciseName) feels easier",
                    detail: "Effort dropped from RPE \(Int(rpeBefore.rounded())) to \(Int(rpeNow.rounded())) at the same weight. That's strength the bar hasn't shown yet.",
                    action: .openLift(lift), actionTitle: nil
                ))
                continue
            }

            // Ready to move up next session.
            if lift.lastDecision == .increaseWeight, let target = lift.nextTarget,
               let last = lift.lastTrained, daysSince(last) <= 10 {
                cards.append(Insight(
                    kind: .ready, tone: .good, tag: "Going up",
                    title: "\(lift.exerciseName) goes up to \(target) next time",
                    detail: "You hit every set last session.",
                    action: nil, actionTitle: nil
                ))
            }
        }

        // 5/3/1: deload week next.
        let deloadNext = lifts.filter { $0.isWave && $0.waveIndex == 3 }
        if !deloadNext.isEmpty {
            cards.append(Insight(
                kind: .deloadNext, tone: .info, tag: "5/3/1",
                title: "Deload week next for \(listed(deloadNext.map(\.exerciseName)))",
                detail: "Light on purpose. When it's done the cycle closes and the training max goes up.",
                action: nil, actionTitle: nil
            ))
        }

        // Weight goals: projection at the current pace.
        for goal in goals where goal.goalType == .weight {
            guard let exerciseId = goal.exerciseId,
                  let lift = lifts.first(where: { $0.exerciseId == exerciseId && !$0.periodSessions.isEmpty }),
                  let first = lift.periodSessions.first, let last = lift.periodSessions.last,
                  lift.periodSessions.count >= 2 else { continue }
            let value: (LiftReport.Session) -> Double = { goal.isEstimated1RM ? $0.bestE1RM : $0.bestWeight }
            let current = value(last)
            guard current < goal.targetValue else { continue }
            let weeks = max(last.date.timeIntervalSince(first.date) / (7 * 86_400), 1)
            let perWeek = (current - value(first)) / weeks
            let name = goal.exerciseName ?? lift.exerciseName
            guard perWeek > 0 else {
                cards.append(Insight(
                    kind: .goalBehind, tone: .warning, tag: "Goal",
                    title: "\(name) \(LiftReport.format(goal.targetValue)) isn't getting closer",
                    detail: "No gain toward it \(period.phrase). The lift needs to start moving again first.",
                    action: .openLift(lift), actionTitle: "See \(lift.exerciseName)"
                ))
                continue
            }
            let eta = calendar.date(byAdding: .day, value: Int((goal.targetValue - current) / perWeek * 7), to: now) ?? now
            let etaText = eta.formatted(.dateTime.month(.abbreviated).day())
            let behind = goal.targetDate.map { eta > $0 } ?? false
            cards.append(Insight(
                kind: behind ? .goalBehind : .goalOnTrack, tone: behind ? .warning : .good, tag: "Goal",
                title: "\(name) \(LiftReport.format(goal.targetValue)) around \(etaText)",
                detail: behind
                    ? "At your current pace you'd get there after your target date."
                    : "At your current pace of \(LiftReport.format((perWeek * 10).rounded() / 10)) a week.",
                action: .openLift(lift), actionTitle: nil
            ))
        }

        if !prs.isEmpty {
            let names = Array(NSOrderedSet(array: prs.map(\.exerciseName))) as? [String] ?? []
            cards.append(Insight(
                kind: .prs, tone: .good, tag: "PRs",
                title: "\(prs.count) PR\(prs.count == 1 ? "" : "s") \(period.phrase)",
                detail: listed(Array(names.prefix(3))) + (names.count > 3 ? " and more." : "."),
                action: nil, actionTitle: nil
            ))
        }

        return Array(cards.sorted { $0.kind < $1.kind }.prefix(3))
    }

    static func percent(_ value: Double) -> String {
        let p = Int((value * 100).rounded())
        return p > 0 ? "+\(p)%" : "\(p)%"
    }

    static func listed(_ names: [String]) -> String {
        switch names.count {
        case 0: return ""
        case 1: return names[0]
        default: return names.dropLast().joined(separator: ", ") + " and " + names.last!
        }
    }
}
