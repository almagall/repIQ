import Foundation
import Supabase

struct TrainingMaxService: Sendable {

    /// The current (latest) training max per exercise, for the ones that have one.
    func fetchLatest(userId: UUID, exerciseIds: [UUID]) async throws -> [UUID: TrainingMax] {
        guard !exerciseIds.isEmpty else { return [:] }
        let rows: [TrainingMax] = try await supabase.from("training_maxes")
            .select()
            .eq("user_id", value: userId.uuidString)
            .in("exercise_id", values: exerciseIds.map(\.uuidString))
            .order("created_at", ascending: false)
            .execute()
            .value

        var result: [UUID: TrainingMax] = [:]
        for row in rows where result[row.exerciseId] == nil {
            result[row.exerciseId] = row
        }
        return result
    }

    /// Every TM ever set for a lift, oldest first — the TM line on a chart.
    func fetchHistory(userId: UUID, exerciseId: UUID) async throws -> [TrainingMax] {
        try await supabase.from("training_maxes")
            .select()
            .eq("user_id", value: userId.uuidString)
            .eq("exercise_id", value: exerciseId.uuidString)
            .order("created_at", ascending: true)
            .execute()
            .value
    }

    @discardableResult
    func insert(userId: UUID, exerciseId: UUID, value: Double, source: TrainingMax.Source) async throws -> TrainingMax {
        struct Row: Encodable {
            let user_id: String
            let exercise_id: String
            let value: Double
            let source: String
        }
        return try await supabase.from("training_maxes")
            .insert(Row(user_id: userId.uuidString, exercise_id: exerciseId.uuidString, value: value, source: source.rawValue))
            .select()
            .single()
            .execute()
            .value
    }

    /// A TM the lifter set mid-workout, sent through `SyncOutbox`. Keyed by
    /// the client id so a replay doesn't append a second row.
    func insert(_ draft: TrainingMaxDraft) async throws {
        struct Row: Encodable {
            let id: UUID
            let user_id: String
            let exercise_id: String
            let value: Double
            let source: String
            let created_at: String
        }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        try await supabase.from("training_maxes")
            .upsert(
                Row(
                    id: draft.id, user_id: draft.userId.uuidString, exercise_id: draft.exerciseId.uuidString,
                    value: draft.value, source: draft.source.rawValue,
                    created_at: formatter.string(from: draft.createdAt)
                ),
                onConflict: "id",
                returning: .minimal,
                ignoreDuplicates: true
            )
            .execute()
    }

    struct OneRepMaxEstimate: Codable, Sendable {
        let oneRepMax: Double
        let weight: Double
        let reps: Int
    }

    /// Best Epley e1RM across every completed working set of this lift, so the
    /// TM card can open prefilled instead of asking cold.
    func estimateOneRepMax(userId: UUID, exerciseId: UUID) async throws -> OneRepMaxEstimate? {
        struct SetRow: Decodable {
            let weight: Double
            let reps: Int
        }
        let rows: [SetRow] = try await supabase.from("workout_sets")
            .select("weight, reps, workout_sessions!inner(user_id, status)")
            .eq("workout_sessions.user_id", value: userId.uuidString)
            .eq("workout_sessions.status", value: "completed")
            .eq("exercise_id", value: exerciseId.uuidString)
            .eq("set_type", value: "working")
            .gt("weight", value: 0)
            .gt("reps", value: 0)
            .execute()
            .value

        func e1rm(_ row: SetRow) -> Double { row.weight * (1.0 + Double(row.reps) / 30.0) }
        guard let best = rows.max(by: { e1rm($0) < e1rm($1) }) else { return nil }
        return OneRepMaxEstimate(oneRepMax: e1rm(best), weight: best.weight, reps: best.reps)
    }
}
