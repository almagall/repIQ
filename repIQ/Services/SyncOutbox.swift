import Foundation
import Supabase

/// Every workout write, in the order it happened, persisted to disk until the
/// server has it. Replaces the old set-only offline queue, which retried sets
/// but not the session they belonged to, the finish, or the progression that
/// a finish produces — so a workout finished without signal never counted.
///
/// Writes are applied strictly in order and the drain stops at the first
/// connectivity failure: a set can't land before its session exists, and a
/// finalization must not read history before its sets are on the server.
/// Every operation is idempotent (client-generated ids, insert-or-ignore,
/// plain updates and deletes), so replaying one whose response was lost is
/// harmless.
@Observable
final class SyncOutbox {
    static let shared = SyncOutbox()

    struct Entry: Codable, Identifiable {
        let id: UUID
        var operation: Operation
        /// Failures other than lost connectivity. A write the server keeps
        /// rejecting is dropped after `maxAttempts` so it can't block every
        /// write queued behind it forever.
        var attempts: Int
    }

    enum Operation: Codable {
        case createSession(SessionDraft)
        case saveSet(SetDraft)
        case deleteSet(id: UUID)
        /// A logged set corrected or rated after the fact.
        case updateSet(SetUpdateDraft)
        case completeSession(sessionId: UUID, durationSeconds: Int, completedAt: Date)
        case abandonSession(sessionId: UUID)
        case insertTrainingMax(TrainingMaxDraft)
        /// A journal row written outside a workout (a cycle restart).
        case insertProgressionRow(ProgressionRowDraft)
        case finalize(PendingFinalization)

        var sessionId: UUID? {
            switch self {
            case .createSession(let draft): return draft.id
            case .saveSet(let draft): return draft.sessionId
            case .completeSession(let id, _, _), .abandonSession(let id): return id
            case .finalize(let pending): return pending.sessionId
            case .deleteSet, .updateSet, .insertTrainingMax, .insertProgressionRow: return nil
            }
        }
    }

    private static let maxAttempts = 5

    private(set) var entries: [Entry] = []
    private(set) var lastSyncError: String?
    /// Results of finalizations completed in this process, keyed by session,
    /// so the workout summary can show what the server decided.
    private(set) var finalizationResults: [UUID: FinalizationResult] = [:]

    var pendingSetCount: Int {
        entries.filter { if case .saveSet = $0.operation { return true } else { return false } }.count
    }
    var hasPendingWork: Bool { !entries.isEmpty }

    /// A cycle restart still on the phone. A workout start waits briefly for
    /// it: reading the server first would prescribe the old wave and cache it
    /// over the restarted copy.
    var hasPendingProgramChange: Bool {
        entries.contains { if case .insertProgressionRow = $0.operation { return true } else { return false } }
    }

    func hasPendingWork(for sessionId: UUID) -> Bool {
        entries.contains { $0.operation.sessionId == sessionId }
    }

    private var drainTask: Task<Void, Never>?
    /// The write currently on the wire. It may land even if the request then
    /// fails, so it is treated as sent: it can't be cancelled out of the queue.
    private var inFlightEntryId: UUID?
    private let workoutService = WorkoutService()
    private let trainingMaxService = TrainingMaxService()
    private let fileURL: URL

    private init() {
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
        fileURL = documents.appendingPathComponent("sync_outbox.json")
        loadFromDisk()
        migrateLegacySetQueue(in: documents)

        NetworkMonitor.shared.onReconnect { [weak self] in
            await self?.flush()
        }
    }

    // MARK: - Queueing

    func enqueue(_ operation: Operation) {
        entries.append(Entry(id: UUID(), operation: operation, attempts: 0))
        saveToDisk()
    }

    /// Takes a set back out if its insert hasn't been sent yet. Returns false
    /// when it already reached the server, so the caller must queue a delete.
    func cancelQueuedSet(id: UUID) -> Bool {
        guard let index = entries.firstIndex(where: {
            if case .saveSet(let draft) = $0.operation { return draft.id == id && $0.id != inFlightEntryId }
            return false
        }) else { return false }
        entries.remove(at: index)
        saveToDisk()
        return true
    }

    /// Drops every queued write for a session the server has never seen and
    /// that has no logged sets — abandoning an empty workout started offline
    /// leaves nothing worth sending. Returns false otherwise: the abandon
    /// dialog promises logged sets are kept, so those go up as an abandoned
    /// session like any other.
    func discardUnsentSession(_ sessionId: UUID) -> Bool {
        let createStillQueued = entries.contains {
            if case .createSession(let draft) = $0.operation { return draft.id == sessionId && $0.id != inFlightEntryId }
            return false
        }
        let anySessionWriteInFlight = entries.contains { $0.id == inFlightEntryId && $0.operation.sessionId == sessionId }
        let hasLoggedSets = entries.contains {
            if case .saveSet(let draft) = $0.operation { return draft.sessionId == sessionId }
            return false
        }
        guard createStillQueued, !anySessionWriteInFlight, !hasLoggedSets else { return false }
        entries.removeAll { $0.operation.sessionId == sessionId }
        saveToDisk()
        return true
    }

    // MARK: - Draining

    /// Sends everything queued. Concurrent callers share one drain.
    func flush() async {
        await startDrain().value
    }

    /// Like `flush`, but stops waiting after `timeout`; the drain itself keeps
    /// going in the background. For call sites a person is waiting on.
    func flush(waitingAtMost timeout: Duration) async {
        let drain = startDrain()
        await withTaskGroup(of: Void.self) { group in
            group.addTask { await drain.value }
            group.addTask { try? await Task.sleep(for: timeout) }
            await group.next()
            group.cancelAll()
        }
    }

    private func startDrain() -> Task<Void, Never> {
        if let drainTask { return drainTask }
        let task = Task { [weak self] in
            await self?.drain()
            self?.drainTask = nil
        }
        drainTask = task
        return task
    }

    private func drain() async {
        while let entry = entries.first {
            inFlightEntryId = entry.id
            defer { inFlightEntryId = nil }
            do {
                try await perform(entry)
                // By id, not position: nothing ahead of it can change while
                // it's in flight, but this keeps that true by construction.
                entries.removeAll { $0.id == entry.id }
                lastSyncError = nil
                saveToDisk()
            } catch {
                lastSyncError = error.localizedDescription
                guard Self.isRejection(error) else { return }
                guard let index = entries.firstIndex(where: { $0.id == entry.id }) else { return }
                entries[index].attempts += 1
                if entries[index].attempts >= Self.maxAttempts {
                    entries.remove(at: index)
                    saveToDisk()
                    continue
                }
                saveToDisk()
                return
            }
        }
    }

    private func perform(_ entry: Entry) async throws {
        switch entry.operation {
        case .createSession(let draft):
            try await workoutService.insertSession(draft)
        case .saveSet(let draft):
            try await workoutService.insertSet(draft)
        case .deleteSet(let id):
            try await workoutService.deleteSet(id: id)
        case .updateSet(let draft):
            try await workoutService.updateSet(id: draft.id, weight: draft.weight, reps: draft.reps, rpe: draft.rpe)
        case .completeSession(let sessionId, let duration, let completedAt):
            try await workoutService.completeSession(
                sessionId: sessionId, durationSeconds: duration, completionDate: completedAt
            )
        case .abandonSession(let sessionId):
            try await workoutService.abandonSession(sessionId: sessionId)
        case .insertTrainingMax(let draft):
            try await trainingMaxService.insert(draft)
        case .insertProgressionRow(let draft):
            try await ProgressionService().insertRow(draft)
            NotificationCenter.default.post(name: .workoutDataChanged, object: nil)
        case .finalize(var pending):
            // Progress is written back after each lift, so a finalization cut
            // off halfway resumes where it stopped instead of logging a
            // second progression row for lifts it already handled.
            let result = try await WorkoutFinalizer().run(&pending) { [weak self] checkpoint in
                self?.replaceFinalization(entryId: entry.id, with: checkpoint)
            }
            finalizationResults[pending.sessionId] = result
            // Progress, Home and History read what the finalization wrote.
            NotificationCenter.default.post(name: .workoutDataChanged, object: nil)
        }
    }

    private func replaceFinalization(entryId: UUID, with pending: PendingFinalization) {
        guard let index = entries.firstIndex(where: { $0.id == entryId }) else { return }
        entries[index].operation = .finalize(pending)
        saveToDisk()
    }

    /// Whether the database answered and refused this particular write — the
    /// only failure that counts toward dropping it. Everything else (no
    /// connectivity, timeouts, a token that couldn't refresh offline, an
    /// unexpected error type) stops the drain to retry later: losing a
    /// workout to a misclassified error would be far worse than a write that
    /// waits.
    private static func isRejection(_ error: Error) -> Bool {
        guard NetworkMonitor.shared.isConnected, let postgrest = error as? PostgrestError else { return false }
        // PGRST30x: the JWT was missing or expired — a sign-in problem the
        // next refresh fixes, not a bad write.
        if let code = postgrest.code, code.hasPrefix("PGRST30") { return false }
        return true
    }

    // MARK: - Persistence

    private func saveToDisk() {
        do {
            let data = try JSONEncoder().encode(entries)
            try data.write(to: fileURL, options: .atomic)
        } catch {
            // Best-effort; the in-memory queue still drains this run.
        }
    }

    private func loadFromDisk() {
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode([Entry].self, from: data) else { return }
        entries = decoded
    }

    /// Sets queued by the old `OfflineSetQueue` (pending_sets.json). Their
    /// sessions were created online, so the inserts can simply be replayed.
    private func migrateLegacySetQueue(in documents: URL) {
        let legacyURL = documents.appendingPathComponent("pending_sets.json")
        guard let data = try? Data(contentsOf: legacyURL) else { return }
        if let legacy = try? JSONDecoder().decode([LegacyPendingSet].self, from: data) {
            for set in legacy {
                entries.append(Entry(id: UUID(), operation: .saveSet(SetDraft(
                    id: set.id, sessionId: set.sessionId, exerciseId: set.exerciseId,
                    setNumber: set.setNumber, setType: set.setType,
                    weight: set.weight, reps: set.reps, rpe: set.rpe, notes: nil,
                    targetWeight: set.targetWeight, targetReps: set.targetReps, targetRPE: set.targetRPE,
                    completedAt: set.queuedAt
                )), attempts: 0))
            }
            saveToDisk()
        }
        try? FileManager.default.removeItem(at: legacyURL)
    }

    private struct LegacyPendingSet: Decodable {
        let id: UUID
        let sessionId: UUID
        let exerciseId: UUID
        let setNumber: Int
        let setType: SetType
        let weight: Double
        let reps: Int
        let rpe: Double?
        let queuedAt: Date
        let targetWeight: Double?
        let targetReps: Int?
        let targetRPE: Double?
    }
}

// MARK: - Drafts

/// A workout session as the client created it. The id is generated on the
/// device so sets can reference the session before the server has it.
struct SessionDraft: Codable, Sendable {
    let id: UUID
    let userId: UUID
    let templateId: UUID?
    let workoutDayId: UUID?
    let startedAt: Date
}

/// A logged set. `id` doubles as the row id, which is what makes a replayed
/// insert a no-op and lets an undo find the row.
struct SetDraft: Codable, Sendable {
    let id: UUID
    let sessionId: UUID
    let exerciseId: UUID
    let setNumber: Int
    let setType: SetType
    let weight: Double
    let reps: Int
    let rpe: Double?
    let notes: String?
    let targetWeight: Double?
    let targetReps: Int?
    let targetRPE: Double?
    /// When the set was logged, not when it reached the server.
    let completedAt: Date
}

/// New values for a logged set. A plain update, so replaying it is harmless.
struct SetUpdateDraft: Codable, Sendable {
    let id: UUID
    let weight: Double
    let reps: Int
    let rpe: Double?
}

struct TrainingMaxDraft: Codable, Sendable {
    let id: UUID
    let userId: UUID
    let exerciseId: UUID
    let value: Double
    let source: TrainingMax.Source
    /// Latest row wins, so a TM queued offline keeps the time it was set.
    let createdAt: Date
}


extension Notification.Name {
    /// A workout's sets, targets and progression rows reached the server.
    /// Screens that summarise training reload on it.
    static let workoutDataChanged = Notification.Name("repIQ.workoutDataChanged")
}
