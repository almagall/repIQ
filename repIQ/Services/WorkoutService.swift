import Foundation
import Supabase

struct WorkoutService: Sendable {

    // MARK: - Session Queries

    func fetchRecentSessions(userId: UUID, limit: Int = 5) async throws -> [WorkoutSession] {
        try await supabase.from("workout_sessions")
            .select()
            .eq("user_id", value: userId.uuidString)
            .eq("status", value: "completed")
            .order("completed_at", ascending: false)
            .limit(limit)
            .execute()
            .value
    }

    func fetchWeeklySetCount(userId: UUID) async throws -> Int {
        let calendar = Calendar.current
        let startOfWeek = calendar.dateInterval(of: .weekOfYear, for: Date())?.start ?? Date()
        let formatter = ISO8601DateFormatter()

        let sets: [WorkoutSet] = try await supabase.from("workout_sets")
            .select("*, workout_sessions!inner(user_id)")
            .eq("workout_sessions.user_id", value: userId.uuidString)
            .gte("completed_at", value: formatter.string(from: startOfWeek))
            .eq("set_type", value: "working")
            .execute()
            .value

        return sets.count
    }

    /// Fetches all completed workout sessions for the user, ordered by completion date.
    func fetchAllSessions(userId: UUID) async throws -> [WorkoutSession] {
        try await supabase.from("workout_sessions")
            .select()
            .eq("user_id", value: userId.uuidString)
            .eq("status", value: "completed")
            .order("completed_at", ascending: false)
            .execute()
            .value
    }

    /// Fetches a single session with all its sets for the detail view.
    func fetchSessionDetail(sessionId: UUID) async throws -> (session: WorkoutSession, sets: [WorkoutSet]) {
        let session: WorkoutSession = try await supabase.from("workout_sessions")
            .select()
            .eq("id", value: sessionId.uuidString)
            .single()
            .execute()
            .value

        let sets: [WorkoutSet] = try await supabase.from("workout_sets")
            .select()
            .eq("session_id", value: sessionId.uuidString)
            .order("set_number")
            .execute()
            .value

        return (session: session, sets: sets)
    }

    // MARK: - Previous Session Data

    /// Fetches the most recent completed sessions for an exercise.
    /// When `workoutDayId` is provided, only sessions from that specific workout day
    /// are considered — this keeps the same exercise on different days (e.g., bench
    /// press on Push A vs Push B) on independent progression histories.
    func fetchPreviousSetsForExercise(
        exerciseId: UUID,
        userId: UUID,
        workoutDayId: UUID? = nil,
        limit: Int = 3
    ) async throws -> [[WorkoutSet]] {
        let sessions: [WorkoutSession]
        if let workoutDayId {
            sessions = try await supabase.from("workout_sessions")
                .select()
                .eq("user_id", value: userId.uuidString)
                .eq("status", value: "completed")
                .eq("workout_day_id", value: workoutDayId.uuidString)
                .order("completed_at", ascending: false)
                .limit(limit)
                .execute()
                .value
        } else {
            sessions = try await supabase.from("workout_sessions")
                .select()
                .eq("user_id", value: userId.uuidString)
                .eq("status", value: "completed")
                .order("completed_at", ascending: false)
                .limit(limit)
                .execute()
                .value
        }

        var result: [[WorkoutSet]] = []
        for session in sessions {
            let sets: [WorkoutSet] = try await supabase.from("workout_sets")
                .select()
                .eq("session_id", value: session.id.uuidString)
                .eq("exercise_id", value: exerciseId.uuidString)
                .eq("set_type", value: "working")
                .order("set_number")
                .execute()
                .value
            if !sets.isEmpty {
                result.append(sets)
            }
        }
        return result
    }

    /// The dates of this day's recent completed sessions, newest first —
    /// enough to tell the lifter's usual rhythm for the day and how long it's
    /// been. `started_at` is the workout's date; `completed_at` was wrong for
    /// backdated workouts logged before that was fixed.
    func fetchRecentSessionDates(userId: UUID, workoutDayId: UUID, limit: Int = 6) async throws -> [Date] {
        let sessions: [WorkoutSession] = try await supabase.from("workout_sessions")
            .select()
            .eq("user_id", value: userId.uuidString)
            .eq("status", value: "completed")
            .eq("workout_day_id", value: workoutDayId.uuidString)
            .order("started_at", ascending: false)
            .limit(limit)
            .execute()
            .value
        return sessions.map(\.startedAt)
    }

    /// Batch fetch previous sets for multiple exercises (avoids N+1 queries).
    /// Returns a dictionary keyed by exerciseId with arrays of sets from the most recent
    /// completed session for that workout day. When `workoutDayId` is provided, only
    /// sessions from that specific day are considered.
    func fetchPreviousSetsForExercises(
        exerciseIds: [UUID],
        userId: UUID,
        workoutDayId: UUID? = nil
    ) async throws -> [UUID: [WorkoutSet]] {
        // Get the most recent completed session (optionally scoped to a workout day)
        let sessions: [WorkoutSession]
        if let workoutDayId {
            sessions = try await supabase.from("workout_sessions")
                .select()
                .eq("user_id", value: userId.uuidString)
                .eq("status", value: "completed")
                .eq("workout_day_id", value: workoutDayId.uuidString)
                .order("completed_at", ascending: false)
                .limit(1)
                .execute()
                .value
        } else {
            sessions = try await supabase.from("workout_sessions")
                .select()
                .eq("user_id", value: userId.uuidString)
                .eq("status", value: "completed")
                .order("completed_at", ascending: false)
                .limit(1)
                .execute()
                .value
        }

        guard let lastSession = sessions.first else { return [:] }

        // Fetch all sets from that session for the given exercise IDs
        let allSets: [WorkoutSet] = try await supabase.from("workout_sets")
            .select()
            .eq("session_id", value: lastSession.id.uuidString)
            .in("exercise_id", values: exerciseIds.map(\.uuidString))
            .order("set_number")
            .execute()
            .value

        // Group by exerciseId
        var result: [UUID: [WorkoutSet]] = [:]
        for set in allSets {
            result[set.exerciseId, default: []].append(set)
        }
        return result
    }

    // MARK: - Session CRUD

    /// Inserts an in-progress session the client created. Insert-or-ignore
    /// on the client-generated id, so a replay after a lost response is a no-op.
    func insertSession(_ draft: SessionDraft) async throws {
        struct Row: Encodable {
            let id: UUID
            let user_id: String
            let template_id: String?
            let workout_day_id: String?
            let status: String
            let started_at: String
        }

        try await supabase.from("workout_sessions")
            .upsert(
                Row(
                    id: draft.id,
                    user_id: draft.userId.uuidString,
                    template_id: draft.templateId?.uuidString,
                    workout_day_id: draft.workoutDayId?.uuidString,
                    status: "in_progress",
                    started_at: Self.timestamp(draft.startedAt)
                ),
                onConflict: "id",
                returning: .minimal,
                ignoreDuplicates: true
            )
            .execute()
    }

    /// Updates session status to completed with timestamps.
    /// When `completionDate` is provided (e.g. for backdated workouts), it is used
    /// instead of the current time for `completed_at`.
    func completeSession(
        sessionId: UUID,
        durationSeconds: Int,
        notes: String? = nil,
        completionDate: Date? = nil
    ) async throws {
        struct UpdateSession: Encodable {
            let status: String
            let completed_at: String
            let duration_seconds: Int
            let notes: String?
        }

        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]

        let payload = UpdateSession(
            status: "completed",
            completed_at: formatter.string(from: completionDate ?? Date()),
            duration_seconds: durationSeconds,
            notes: notes
        )

        try await supabase.from("workout_sessions")
            .update(payload)
            .eq("id", value: sessionId.uuidString)
            .execute()
    }

    /// Updates session status to abandoned.
    func abandonSession(sessionId: UUID) async throws {
        try await supabase.from("workout_sessions")
            .update(["status": "abandoned"])
            .eq("id", value: sessionId.uuidString)
            .execute()
    }

    // MARK: - Set CRUD

    /// Inserts a logged set under its client-generated id. Insert-or-ignore,
    /// so a replay after a lost response can't duplicate the set.
    func insertSet(_ draft: SetDraft) async throws {
        struct Row: Encodable {
            let id: UUID
            let session_id: String
            let exercise_id: String
            let set_number: Int
            let set_type: String
            let weight: Double
            let reps: Int
            let rpe: Double?
            let is_pr: Bool
            let completed_at: String
            let notes: String?
            let target_weight: Double?
            let target_reps: Int?
            let target_rpe: Double?
        }

        try await supabase.from("workout_sets")
            .upsert(
                Row(
                    id: draft.id,
                    session_id: draft.sessionId.uuidString,
                    exercise_id: draft.exerciseId.uuidString,
                    set_number: draft.setNumber,
                    set_type: draft.setType.rawValue,
                    weight: draft.weight,
                    reps: draft.reps,
                    rpe: draft.rpe,
                    is_pr: false,
                    completed_at: Self.timestamp(draft.completedAt),
                    notes: draft.notes,
                    target_weight: draft.targetWeight,
                    target_reps: draft.targetReps,
                    target_rpe: draft.targetRPE
                ),
                onConflict: "id",
                returning: .minimal,
                ignoreDuplicates: true
            )
            .execute()
    }

    private static func timestamp(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.string(from: date)
    }

    /// Updates an existing set's weight, reps, and RPE.
    func updateSet(id: UUID, weight: Double, reps: Int, rpe: Double?) async throws {
        struct UpdatePayload: Encodable {
            let weight: Double
            let reps: Int
            let rpe: Double?
        }

        try await supabase.from("workout_sets")
            .update(UpdatePayload(weight: weight, reps: reps, rpe: rpe))
            .eq("id", value: id.uuidString)
            .execute()
    }

    /// Updates the completed_at date of a session.
    /// Flags sets that ended their workout holding a PR badge. Idempotent, so
    /// a retried finalization can run it again.
    func markPRSets(ids: [UUID]) async throws {
        guard !ids.isEmpty else { return }
        try await supabase.from("workout_sets")
            .update(["is_pr": true])
            .in("id", values: ids.map(\.uuidString))
            .execute()
    }

    /// The weight of the most recent working set logged for a lift, on any
    /// day — a starting point offered on a lift with no prescription.
    func fetchLastWorkingWeight(exerciseId: UUID, userId: UUID) async throws -> Double? {
        struct Row: Decodable { let weight: Double }
        let rows: [Row] = try await supabase.from("workout_sets")
            .select("weight, workout_sessions!inner(user_id, status)")
            .eq("workout_sessions.user_id", value: userId.uuidString)
            .eq("workout_sessions.status", value: "completed")
            .eq("exercise_id", value: exerciseId.uuidString)
            .eq("set_type", value: "working")
            .gt("weight", value: 0)
            .order("completed_at", ascending: false)
            .limit(1)
            .execute()
            .value
        return rows.first?.weight
    }

    /// Moves a session to a new date. `started_at` is the workout's date — the
    /// time-off prompt and the Progress tab read it — so both timestamps move
    /// by the same amount; writing only `completed_at` left History on the new
    /// day and everything else on the old one.
    func moveSession(_ session: WorkoutSession, to newStart: Date) async throws {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let shift = newStart.timeIntervalSince(session.startedAt)
        var fields = ["started_at": formatter.string(from: newStart)]
        if let completedAt = session.completedAt {
            fields["completed_at"] = formatter.string(from: completedAt.addingTimeInterval(shift))
        }

        try await supabase.from("workout_sessions")
            .update(fields)
            .eq("id", value: session.id.uuidString)
            .execute()
    }

    /// Deletes a set by ID.
    func deleteSet(id: UUID) async throws {
        try await supabase.from("workout_sets")
            .delete()
            .eq("id", value: id.uuidString)
            .execute()
    }

    // MARK: - Name Lookups

    /// Batch-fetch template names by ID.
    func fetchTemplateNames(ids: [UUID]) async throws -> [UUID: String] {
        guard !ids.isEmpty else { return [:] }

        struct NameRow: Decodable { let id: UUID; let name: String }

        let rows: [NameRow] = try await supabase.from("templates")
            .select("id, name")
            .in("id", values: ids.map(\.uuidString))
            .execute()
            .value

        return Dictionary(uniqueKeysWithValues: rows.map { ($0.id, $0.name) })
    }

    /// Batch-fetch workout day names by ID.
    func fetchWorkoutDayNames(ids: [UUID]) async throws -> [UUID: String] {
        guard !ids.isEmpty else { return [:] }

        struct NameRow: Decodable { let id: UUID; let name: String }

        let rows: [NameRow] = try await supabase.from("workout_days")
            .select("id, name")
            .in("id", values: ids.map(\.uuidString))
            .execute()
            .value

        return Dictionary(uniqueKeysWithValues: rows.map { ($0.id, $0.name) })
    }

    /// Fetches personal records set during a specific session.
    func fetchSessionPRs(sessionId: UUID) async throws -> [PersonalRecord] {
        try await supabase.from("personal_records")
            .select()
            .eq("session_id", value: sessionId.uuidString)
            .execute()
            .value
    }

    /// Fetches training mode per exercise for a workout day. Returns empty dict if workoutDayId is nil.
    func fetchExerciseTrainingModes(workoutDayId: UUID?, exerciseIds: [UUID]) async throws -> [UUID: TrainingMode] {
        guard let dayId = workoutDayId, !exerciseIds.isEmpty else { return [:] }

        struct ModeRow: Decodable {
            let exercise_id: UUID
            let training_mode: TrainingMode
        }

        let rows: [ModeRow] = try await supabase.from("workout_day_exercises")
            .select("exercise_id, training_mode")
            .eq("workout_day_id", value: dayId.uuidString)
            .in("exercise_id", values: exerciseIds.map(\.uuidString))
            .execute()
            .value

        return Dictionary(uniqueKeysWithValues: rows.map { ($0.exercise_id, $0.training_mode) })
    }
}
