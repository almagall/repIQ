import Foundation
import Supabase

/// Builds and applies a program-wide cycle restart (`CycleRestart`). Writes
/// go through `SyncOutbox`, so a restart chosen in a gym with no signal
/// still happens, and lands after any workout still waiting to sync — a
/// queued finalization can't overwrite it with the old wave.
struct CycleRestartService {
    private let trainingMaxService = TrainingMaxService()

    /// The welcome-back prompt's plan: every 5/3/1 TM lowered, or none.
    func plan(userId: UUID, days: [WorkoutDay], lowerTrainingMax: Bool) async -> CycleRestart.Plan {
        let maxes = await trainingMaxes(userId: userId, days: days)
        return CycleRestart.plan(days: days, trainingMaxes: maxes, lowerTrainingMax: lowerTrainingMax)
    }

    /// What the restart sheet offers to lower: every 5/3/1 TM and every other
    /// lift's next target on each day. From the server, else the offline copy.
    func inputs(userId: UUID, days: [WorkoutDay]) async -> CycleRestart.Inputs {
        let maxes = await trainingMaxes(userId: userId, days: days)
        var targets: [UUID: [UUID: ProgressionTarget]] = [:]
        let progression = ProgressionService()
        for day in days {
            let ids = (day.exercises ?? []).filter { $0.progressionRule != .wave531 }.map(\.exerciseId)
            guard !ids.isEmpty else { continue }
            if !SyncOutbox.shared.hasPendingProgramChange,
               let fetched = try? await progression.fetchLatestTargets(userId: userId, exerciseIds: ids, workoutDayId: day.id) {
                targets[day.id] = fetched
            } else if let cached = OfflineCache.loadDayContext(userId: userId, dayId: day.id) {
                targets[day.id] = cached.targets.filter { ids.contains($0.key) }
            }
        }
        return CycleRestart.Inputs(days: days, trainingMaxes: maxes, targets: targets)
    }

    private func trainingMaxes(userId: UUID, days: [WorkoutDay]) async -> [UUID: Double] {
        let waveIds = Array(Set(days.flatMap { $0.exercises ?? [] }
            .filter { $0.progressionRule == .wave531 }
            .map(\.exerciseId)))
        guard !waveIds.isEmpty else { return [:] }
        if !SyncOutbox.shared.hasPendingProgramChange,
           let latest = try? await trainingMaxService.fetchLatest(userId: userId, exerciseIds: waveIds) {
            return latest.mapValues(\.value)
        }
        var maxes: [UUID: Double] = [:]
        for day in days {
            guard let cached = OfflineCache.loadDayContext(userId: userId, dayId: day.id) else { continue }
            for (id, tm) in cached.trainingMaxes where maxes[id] == nil && waveIds.contains(id) { maxes[id] = tm.value }
        }
        return maxes
    }

    /// Where each 5/3/1 day of a template is in its cycle, for the start
    /// sheet. From the server, else each day's offline copy. A restart still
    /// waiting in the queue is already in the offline copy, so it's read
    /// from there rather than the server, which doesn't have it yet.
    func weeks(userId: UUID, template: Template) async -> [UUID: Int] {
        let days = template.workoutDays ?? []
        let waveIds = Array(Set(days.flatMap { $0.exercises ?? [] }.filter { $0.progressionRule == .wave531 }.map(\.exerciseId)))
        guard !waveIds.isEmpty else { return [:] }
        if !SyncOutbox.shared.hasPendingProgramChange,
           let rows: [CycleRestart.JournalRow] = try? await supabase.from("progression_log")
            .select("exercise_id, workout_day_id, mesocycle_week, created_at")
            .eq("user_id", value: userId.uuidString)
            .in("workout_day_id", values: days.map(\.id.uuidString))
            .in("exercise_id", values: waveIds.map(\.uuidString))
            .order("created_at", ascending: false)
            .limit(1000)
            .execute()
            .value {
            return CycleRestart.weekByDay(days: days, rows: rows)
        }
        var result: [UUID: Int] = [:]
        for day in days {
            guard let lift = (day.exercises ?? []).first(where: { $0.progressionRule == .wave531 }) else { continue }
            let cached = OfflineCache.loadDayContext(userId: userId, dayId: day.id)
            result[day.id] = cached?.waveContexts[lift.exerciseId]?.waveIndex ?? 0
        }
        return result
    }

    /// Queues the restart and updates each day's offline copy to match, so
    /// the next start prescribes it even before the queue drains.
    func apply(_ plan: CycleRestart.Plan, userId: UUID, at date: Date = Date(), skippingTargetsOn skippedDay: UUID? = nil) {
        let drafts = CycleRestart.drafts(for: plan, userId: userId, at: date, skippingTargetsOn: skippedDay)
        for draft in drafts.trainingMaxes { SyncOutbox.shared.enqueue(.insertTrainingMax(draft)) }
        for draft in drafts.rows { SyncOutbox.shared.enqueue(.insertProgressionRow(draft)) }

        let lowered = Dictionary(uniqueKeysWithValues: drafts.trainingMaxes.map {
            ($0.exerciseId, TrainingMax(id: $0.id, userId: userId, exerciseId: $0.exerciseId,
                                        value: $0.value, source: $0.source, createdAt: $0.createdAt))
        })
        let rowsByDay = Dictionary(grouping: drafts.rows, by: \.workoutDayId)
        let dayIds = Set(rowsByDay.keys).union(plan.lifts.flatMap { $0.days.map(\.id) })
        for dayId in dayIds {
            guard var cached = OfflineCache.loadDayContext(userId: userId, dayId: dayId) else { continue }
            // A lowered TM also reaches days that read it without running the
            // wave (BBB's 5×10 seeds from it).
            for (exerciseId, tm) in lowered where cached.trainingMaxes[exerciseId] != nil {
                cached.trainingMaxes[exerciseId] = tm
            }
            for row in rowsByDay[dayId] ?? [] {
                cached.targets[row.exerciseId] = row.target
                if CycleRestart.isRestart(decision: row.target.decision, programWeek: row.target.programWeek),
                   let lift = plan.lifts.first(where: { $0.exerciseId == row.exerciseId }) {
                    cached.waveContexts[row.exerciseId] = WaveContext(
                        trainingMax: lift.newTrainingMax, waveIndex: 0, pendingReview: nil, restartedCycle: true
                    )
                }
            }
            OfflineCache.saveDayContext(cached, userId: userId, dayId: dayId)
        }
        Task { await SyncOutbox.shared.flush() }
    }
}
