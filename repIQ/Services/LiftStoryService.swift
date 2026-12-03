import Foundation
import Supabase

/// Reads a lift's whole history across every program and day, for the lift
/// story and the History tab's list of lifts.
struct LiftStoryService: Sendable {
    private let workoutService = WorkoutService()
    private let trainingMaxService = TrainingMaxService()

    /// Pages through a query in PostgREST's 1,000-row steps.
    private func paged<T: Decodable>(_ page: (Int) async throws -> [T]) async throws -> [T] {
        var result: [T] = []
        var offset = 0
        while true {
            let rows = try await page(offset)
            result += rows
            if rows.count < 1000 { return result }
            offset += 1000
        }
    }

    func fetch(userId: UUID, exerciseId: UUID) async throws -> LiftStoryData {
        async let setsTask: [WorkoutSet] = paged { offset in
            try await supabase.from("workout_sets")
                .select("*, workout_sessions!inner(user_id, status)")
                .eq("workout_sessions.user_id", value: userId.uuidString)
                .eq("workout_sessions.status", value: "completed")
                .eq("exercise_id", value: exerciseId.uuidString)
                .eq("set_type", value: "working")
                .order("completed_at", ascending: true)
                .range(from: offset, to: offset + 999)
                .execute()
                .value
        }
        async let decisionsTask: [LiftStoryDecisionRow] = paged { offset in
            try await supabase.from("progression_log")
                .select("workout_day_id, session_id, decision, target_weight, target_reps_low, target_reps_high, reasoning, mesocycle_week, created_at")
                .eq("user_id", value: userId.uuidString)
                .eq("exercise_id", value: exerciseId.uuidString)
                .order("created_at", ascending: true)
                .range(from: offset, to: offset + 999)
                .execute()
                .value
        }
        async let maxesTask = trainingMaxService.fetchHistory(userId: userId, exerciseId: exerciseId)

        let sets = try await setsTask
        let sessionIds = Array(Set(sets.map(\.sessionId)))
        var sessions: [WorkoutSession] = []
        for start in stride(from: 0, to: sessionIds.count, by: 100) {
            let chunk = sessionIds[start..<min(start + 100, sessionIds.count)]
            sessions += try await supabase.from("workout_sessions")
                .select()
                .in("id", values: chunk.map(\.uuidString))
                .execute()
                .value as [WorkoutSession]
        }
        let dayIds = Array(Set(sessions.compactMap(\.workoutDayId)))
        let dayNames = (try? await workoutService.fetchWorkoutDayNames(ids: dayIds)) ?? [:]

        return LiftStoryData(
            sessions: sessions,
            sets: sets,
            decisions: try await decisionsTask,
            trainingMaxes: (try? await maxesTask) ?? [],
            dayNames: dayNames
        )
    }

    // MARK: - Every lift logged

    struct LiftSummary: Identifiable, Sendable {
        let exerciseId: UUID
        let name: String
        let lastDate: Date
        let sessionCount: Int
        var id: UUID { exerciseId }
    }

    func fetchLifts(userId: UUID) async throws -> [LiftSummary] {
        struct Row: Decodable {
            struct Session: Decodable { let started_at: Date }
            let exercise_id: UUID
            let session_id: UUID
            let workout_sessions: Session
        }
        let rows: [Row] = try await paged { offset in
            try await supabase.from("workout_sets")
                .select("exercise_id, session_id, workout_sessions!inner(user_id, status, started_at)")
                .eq("workout_sessions.user_id", value: userId.uuidString)
                .eq("workout_sessions.status", value: "completed")
                .eq("set_type", value: "working")
                .order("id")
                .range(from: offset, to: offset + 999)
                .execute()
                .value
        }

        var sessionsByLift: [UUID: [UUID: Date]] = [:]
        for row in rows {
            sessionsByLift[row.exercise_id, default: [:]][row.session_id] = row.workout_sessions.started_at
        }
        let names = try await ExerciseLibraryService()
            .fetchExerciseNamesAndMuscleGroups(Array(sessionsByLift.keys)).names

        return sessionsByLift.compactMap { id, sessions in
            guard let name = names[id], let last = sessions.values.max() else { return nil }
            return LiftSummary(exerciseId: id, name: name, lastDate: last, sessionCount: sessions.count)
        }
        .sorted { ($0.lastDate, $1.name) > ($1.lastDate, $0.name) }
    }
}
