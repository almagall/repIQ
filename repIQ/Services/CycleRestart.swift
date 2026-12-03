import Foundation

/// A journal row queued in `SyncOutbox`. `id` is the row id, so a replayed
/// insert is a no-op; `createdAt` is when the decision was made, which is
/// what orders it against the rows sessions write.
struct ProgressionRowDraft: Codable, Sendable {
    let id: UUID
    let userId: UUID
    let exerciseId: UUID
    let workoutDayId: UUID
    let target: ProgressionTarget
    let createdAt: Date
}

/// Restarting a program's cycle on every day at once: each 5/3/1 lift's next
/// session runs the 5s week, optionally from a training max lowered 10% (the
/// book's reset). Time off often spans the whole program, and easing back in
/// one day at a time left the other days mid-cycle.
///
/// The restart is one journal row per (lift, day) naming the 5s week next —
/// `decision == .wave` with `programWeek == 0`. A completed session never
/// writes that pair (a finished 5s/3s/5-3-1 week names the next wave; a
/// finished deload week writes a verdict), so it identifies a restart without
/// a schema change, and older clients read it as "5s week next", which is
/// right. Pure, so the plan can be tested and shown before it's applied.
enum CycleRestart {
    /// The book's reset.
    static let loweredFactor = 0.9

    // MARK: - What can be lowered

    /// Everything the restart can lower 10%, as fetched: each 5/3/1 lift's
    /// training max, and every other lift's next target on each day.
    struct Inputs {
        let days: [WorkoutDay]
        let trainingMaxes: [UUID: Double]
        /// Latest target per exercise, per day.
        let targets: [UUID: [UUID: ProgressionTarget]]
    }

    /// A 5/3/1 lift has one training max however many days it's on, so it's
    /// chosen once; any other lift keeps a target per day, so it's chosen
    /// per day.
    static func trainingMaxKey(_ exerciseId: UUID) -> String { "tm-\(exerciseId)" }
    static func targetKey(day: UUID, exercise: UUID) -> String { "t-\(day)-\(exercise)" }

    struct Choice: Identifiable {
        enum Kind {
            case trainingMax(current: Double, lowered: Double)
            case target(current: ProgressionTarget, lowered: ProgressionTarget)
            /// Listed so the lifter sees why it can't be picked.
            case unavailable(String)
        }
        let key: String
        let exerciseId: UUID
        let name: String
        let kind: Kind
        var id: String { key }
        var isAvailable: Bool { if case .unavailable = kind { return false } else { return true } }
    }

    struct DayChoices: Identifiable {
        let dayId: UUID
        let name: String
        let choices: [Choice]
        var id: UUID { dayId }
        var availableKeys: Set<String> { Set(choices.filter(\.isAvailable).map(\.key)) }
    }

    /// Every lift in the program, by day, with what lowering it would do.
    static func choices(_ inputs: Inputs) -> [DayChoices] {
        inputs.days.sorted { $0.sortOrder < $1.sortOrder }.map { day in
            let choices = (day.exercises ?? []).sorted { $0.sortOrder < $1.sortOrder }.map { item -> Choice in
                let name = item.exercise?.name ?? "Lift"
                let equipment = item.exercise?.equipment ?? "barbell"
                if item.progressionRule == .wave531 {
                    let key = trainingMaxKey(item.exerciseId)
                    guard let tm = inputs.trainingMaxes[item.exerciseId], tm > 0 else {
                        return Choice(key: key, exerciseId: item.exerciseId, name: name, kind: .unavailable("No training max yet"))
                    }
                    return Choice(key: key, exerciseId: item.exerciseId, name: name,
                                  kind: .trainingMax(current: tm, lowered: loweredTrainingMax(tm, equipment: equipment)))
                }
                let key = targetKey(day: day.id, exercise: item.exerciseId)
                guard let target = inputs.targets[day.id]?[item.exerciseId] else {
                    return Choice(key: key, exerciseId: item.exerciseId, name: name, kind: .unavailable("No target yet"))
                }
                guard let lowered = easedTarget(target, equipment: equipment) else {
                    let reason = target.targetWeight > 0 ? "Already at the lightest step" : "Bodyweight"
                    return Choice(key: key, exerciseId: item.exerciseId, name: name, kind: .unavailable(reason))
                }
                return Choice(key: key, exerciseId: item.exerciseId, name: name, kind: .target(current: target, lowered: lowered))
            }
            return DayChoices(dayId: day.id, name: day.name, choices: choices)
        }
    }

    static func loweredTrainingMax(_ tm: Double, equipment: String) -> Double {
        WaveProgression.round(tm * loweredFactor, equipment: equipment)
    }

    /// Marks a target lowered by a restart, so the time-off prompt doesn't
    /// lower it again and the lift story shows it as part of the restart.
    static let easeReasoning = "Lowered 10% when the cycle was restarted. Progression picks up from what you lift."

    static func isEase(reasoning: String?) -> Bool { reasoning == easeReasoning }

    /// The next target 10% lighter, rounded down onto the load grid; nil for
    /// a bodyweight target or one already at the lightest step.
    static func easedTarget(_ target: ProgressionTarget, equipment: String) -> ProgressionTarget? {
        guard target.targetWeight > 0 else { return nil }
        let weight = WeightUnit.current.loadGrid(for: equipment).down(target.targetWeight * loweredFactor)
        guard weight > 0, weight < target.targetWeight else { return nil }
        // One rep goal: a legacy spread collapses to its low end, as the logger does.
        let reps = min(target.targetRepsLow, target.targetRepsHigh)
        return ProgressionTarget(
            exerciseId: target.exerciseId, trainingMode: target.trainingMode, targetWeight: weight,
            targetRepsLow: reps, targetRepsHigh: reps, targetRPE: target.targetRPE,
            decision: .maintain, reasoning: easeReasoning
        )
    }

    // MARK: - The plan

    struct Lift: Identifiable {
        let exerciseId: UUID
        let name: String
        let equipment: String
        /// Days of the program this lift runs 5/3/1 on.
        let days: [(id: UUID, name: String)]
        let trainingMax: Double
        let newTrainingMax: Double
        var id: UUID { exerciseId }
        var lowersTrainingMax: Bool { newTrainingMax < trainingMax }
    }

    /// A lift other than 5/3/1 whose next target on a day is lowered.
    struct Ease: Identifiable {
        let dayId: UUID
        let dayName: String
        let exerciseId: UUID
        let name: String
        let from: ProgressionTarget
        let to: ProgressionTarget
        var id: String { targetKey(day: dayId, exercise: exerciseId) }
    }

    struct Plan {
        /// Every 5/3/1 lift with a TM: all restart, lowered or not.
        let lifts: [Lift]
        let eases: [Ease]
        /// 5/3/1 lifts with no training max yet: they'll start at the 5s week
        /// anyway once one is set, so there's nothing to restart.
        let skippedNames: [String]
        var isEmpty: Bool { lifts.isEmpty }
    }

    /// Whether a journal row is a restart rather than a session's output.
    static func isRestart(decision: ProgressionDecision, programWeek: Int?) -> Bool {
        decision == .wave && programWeek == 0
    }

    /// The restart, lowering the lifts whose keys are in `lowering`.
    static func plan(_ inputs: Inputs, lowering: Set<String>) -> Plan {
        let days = choices(inputs)
        var lifts: [Lift] = []
        var skipped: [String] = []
        var seen: Set<UUID> = []
        for sourceDay in inputs.days.sorted(by: { $0.sortOrder < $1.sortOrder }) {
            for item in (sourceDay.exercises ?? []).sorted(by: { $0.sortOrder < $1.sortOrder })
            where item.progressionRule == .wave531 && seen.insert(item.exerciseId).inserted {
                let name = item.exercise?.name ?? "Lift"
                let equipment = item.exercise?.equipment ?? "barbell"
                guard let tm = inputs.trainingMaxes[item.exerciseId], tm > 0 else {
                    skipped.append(name)
                    continue
                }
                let waveDays = inputs.days.sorted { $0.sortOrder < $1.sortOrder }.filter { day in
                    (day.exercises ?? []).contains { $0.exerciseId == item.exerciseId && $0.progressionRule == .wave531 }
                }
                let lower = lowering.contains(trainingMaxKey(item.exerciseId))
                lifts.append(Lift(
                    exerciseId: item.exerciseId, name: name, equipment: equipment,
                    days: waveDays.map { (id: $0.id, name: $0.name) },
                    trainingMax: tm, newTrainingMax: lower ? loweredTrainingMax(tm, equipment: equipment) : tm
                ))
            }
        }
        let eases = days.flatMap { day in
            day.choices.compactMap { choice -> Ease? in
                guard lowering.contains(choice.key), case .target(let from, let to) = choice.kind else { return nil }
                return Ease(dayId: day.dayId, dayName: day.name, exerciseId: choice.exerciseId, name: choice.name, from: from, to: to)
            }
        }
        return Plan(lifts: lifts, eases: eases, skippedNames: skipped)
    }

    /// The welcome-back prompt's simple form: every 5/3/1 TM lowered or none,
    /// other lifts handled by that session's own ease.
    static func plan(days: [WorkoutDay], trainingMaxes: [UUID: Double], lowerTrainingMax: Bool) -> Plan {
        let inputs = Inputs(days: days, trainingMaxes: trainingMaxes, targets: [:])
        let keys = lowerTrainingMax ? Set(trainingMaxes.keys.map(trainingMaxKey)) : []
        return plan(inputs, lowering: keys)
    }

    /// The 5s-week prescription a restarted lift's next session reads.
    static func target(for lift: Lift) -> ProgressionTarget {
        target(exerciseId: lift.exerciseId, trainingMax: lift.newTrainingMax,
               equipment: lift.equipment, lowered: lift.lowersTrainingMax)
    }

    static func target(exerciseId: UUID, trainingMax: Double, equipment: String, lowered: Bool) -> ProgressionTarget {
        let wave = WaveProgression.wave(at: 0)
        let sets = WaveProgression.prescribe(trainingMax: trainingMax, waveIndex: 0, equipment: equipment)
        let top = sets.last!
        let steps = sets.enumerated().map { i, set in
            "\(WaveProgression.format(set.weight)) × \(set.reps)\(i == sets.count - 1 && !wave.isDeload ? "+" : "")"
        }
        let tm = lowered
            ? "Training max lowered 10% to \(WaveProgression.format(trainingMax))."
            : "Training max stays at \(WaveProgression.format(trainingMax))."
        return ProgressionTarget(
            exerciseId: exerciseId,
            trainingMode: .strength,
            targetWeight: top.weight,
            targetRepsLow: top.reps,
            targetRepsHigh: top.reps,
            targetRPE: TrainingMode.strength.targetRPE,
            decision: .wave,
            reasoning: "Cycle restarted on every day. 5s week next: \(steps.joined(separator: ", ")). \(tm)",
            programWeek: 0
        )
    }

    // MARK: - Where each day is

    /// One `progression_log` row, as read for cycle status.
    struct JournalRow: Decodable, Sendable {
        let exercise_id: UUID
        let workout_day_id: UUID?
        let mesocycle_week: Int?
        let created_at: Date
    }

    /// The wave each 5/3/1 day runs next: the latest row of its first 5/3/1
    /// lift names it. A lift with no row yet starts at the 5s week; a day
    /// with no 5/3/1 lift has no entry.
    static func weekByDay(days: [WorkoutDay], rows: [JournalRow]) -> [UUID: Int] {
        var latest: [String: JournalRow] = [:]
        for row in rows {
            guard let day = row.workout_day_id else { continue }
            let key = "\(row.exercise_id)-\(day)"
            if let current = latest[key], current.created_at >= row.created_at { continue }
            latest[key] = row
        }
        var result: [UUID: Int] = [:]
        for day in days {
            guard let lift = (day.exercises ?? []).sorted(by: { $0.sortOrder < $1.sortOrder })
                .first(where: { $0.progressionRule == .wave531 }) else { continue }
            result[day.id] = latest["\(lift.exerciseId)-\(day.id)"]?.mesocycle_week ?? 0
        }
        return result
    }

    /// "Week 3 of 4 · 5/3/1".
    static func weekLabel(_ index: Int) -> String {
        "Week \(index + 1) of \(WaveProgression.waves.count) · \(WaveProgression.wave(at: index).name)"
    }

    /// What to queue, in order: training maxes first, so a row naming the 5s
    /// week never lands ahead of the TM it was computed from. `skippingTargetsOn`
    /// leaves out lowered targets for a day whose workout is in progress — that
    /// workout writes its own row when it finishes, and lowers today's sets
    /// in place instead.
    static func drafts(
        for plan: Plan, userId: UUID, at date: Date = Date(), skippingTargetsOn skippedDay: UUID? = nil
    ) -> (trainingMaxes: [TrainingMaxDraft], rows: [ProgressionRowDraft]) {
        let maxes = plan.lifts.filter(\.lowersTrainingMax).map {
            TrainingMaxDraft(
                id: UUID(), userId: userId, exerciseId: $0.exerciseId,
                value: $0.newTrainingMax, source: .reset, createdAt: date
            )
        }
        let rows = plan.lifts.flatMap { lift in
            lift.days.map { day in
                ProgressionRowDraft(
                    id: UUID(), userId: userId, exerciseId: lift.exerciseId, workoutDayId: day.id,
                    target: target(for: lift), createdAt: date
                )
            }
        }
        let eased = plan.eases.filter { $0.dayId != skippedDay }.map {
            ProgressionRowDraft(
                id: UUID(), userId: userId, exerciseId: $0.exerciseId, workoutDayId: $0.dayId,
                target: $0.to, createdAt: date
            )
        }
        return (maxes, rows + eased)
    }
}
