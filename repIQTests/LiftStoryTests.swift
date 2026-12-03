import Foundation
import Testing
@testable import repIQ

/// The rules `LiftStory.build` uses to tell a lift's history: which session a
/// decision belongs to, what counts as a record, when the headline change and
/// time away show, and where training max changes sit.
@MainActor
struct LiftStoryTests {
    private let user = UUID()
    private let exercise = UUID()
    private let dayA = UUID()
    private let dayB = UUID()
    private let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }()

    private func date(_ day: Int, hour: Int = 10) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 3, day: 1, hour: hour))!
            .addingTimeInterval(TimeInterval(day) * 86_400)
    }

    private func session(day: UUID, on: Int, createdOn: Int? = nil) -> WorkoutSession {
        WorkoutSession(
            id: UUID(), userId: user, templateId: nil, workoutDayId: day,
            startedAt: date(on), completedAt: date(on, hour: 11), durationSeconds: 3600,
            notes: nil, status: .completed, createdAt: date(createdOn ?? on)
        )
    }

    private func sets(_ session: WorkoutSession, _ pairs: [(Double, Int)]) -> [WorkoutSet] {
        pairs.enumerated().map { index, pair in
            WorkoutSet(
                id: UUID(), sessionId: session.id, exerciseId: exercise, setNumber: index + 1,
                setType: .working, weight: pair.0, reps: pair.1, rpe: nil, isPR: false, notes: nil,
                completedAt: session.startedAt, createdAt: session.startedAt
            )
        }
    }

    private func row(
        day: UUID?, session: UUID? = nil, decision: ProgressionDecision = .increaseReps,
        weight: Double = 100, reps: Int = 10, high: Int? = nil, reasoning: String? = "Because.",
        week: Int? = nil, createdOn: Int, hour: Int = 12
    ) -> LiftStoryDecisionRow {
        LiftStoryDecisionRow(
            workoutDayId: day, sessionId: session, decision: decision, targetWeight: weight,
            targetRepsLow: reps, targetRepsHigh: high ?? reps, reasoning: reasoning,
            programWeek: week, createdAt: date(createdOn, hour: hour)
        )
    }

    private func data(
        _ sessions: [WorkoutSession], sets: [WorkoutSet], decisions: [LiftStoryDecisionRow] = [],
        maxes: [TrainingMax] = []
    ) -> LiftStoryData {
        LiftStoryData(
            sessions: sessions, sets: sets, decisions: decisions, trainingMaxes: maxes,
            dayNames: [dayA: "Push", dayB: "Bench day"]
        )
    }

    private func storySessions(_ story: LiftStory) -> [LiftStory.Session] {
        story.months.flatMap(\.events).compactMap {
            if case .session(let s) = $0 { return s } else { return nil }
        }
    }

    // MARK: - Matching decisions to sessions

    @Test func storedSessionIdWinsOverTiming() {
        let first = session(day: dayA, on: 0)
        let second = session(day: dayA, on: 7)
        // Written well after the second session was created, so timing alone
        // would give it to the second; the stored link says the first.
        let linked = row(day: dayA, session: first.id, createdOn: 8)
        let matched = LiftStory.matchDecisions([linked], to: [first, second])
        #expect(matched[first.id] != nil)
        #expect(matched[second.id] == nil)
    }

    @Test func legacyRowsMatchTheLatestSessionCreatedBeforeThem() {
        let first = session(day: dayA, on: 0)
        let second = session(day: dayA, on: 7)
        let afterFirst = row(day: dayA, weight: 100, createdOn: 0)
        let afterSecond = row(day: dayA, weight: 105, createdOn: 7)
        let matched = LiftStory.matchDecisions([afterSecond, afterFirst], to: [first, second])
        #expect(matched[first.id]?.targetWeight == 100)
        #expect(matched[second.id]?.targetWeight == 105)
    }

    @Test func backdatedWorkoutMatchesByCreationNotWorkoutDate() {
        let recent = session(day: dayA, on: 10)
        // Logged on day 12 for day 3.
        let backdated = session(day: dayA, on: 3, createdOn: 12)
        let decision = row(day: dayA, weight: 110, createdOn: 12, hour: 13)
        let matched = LiftStory.matchDecisions([decision], to: [recent, backdated])
        #expect(matched[backdated.id]?.targetWeight == 110)
        #expect(matched[recent.id] == nil)
    }

    @Test func legacyRowNeverTakesASessionThatHasAStoredRow() {
        let only = session(day: dayA, on: 0)
        let stored = row(day: dayA, session: only.id, weight: 100, createdOn: 0)
        let legacy = row(day: dayA, weight: 999, createdOn: 1)
        let matched = LiftStory.matchDecisions([stored, legacy], to: [only])
        #expect(matched[only.id]?.targetWeight == 100)
    }

    @Test func rowsOnlyMatchSessionsOnTheirOwnDay() {
        let push = session(day: dayA, on: 0)
        let decision = row(day: dayB, createdOn: 1)
        #expect(LiftStory.matchDecisions([decision], to: [push]).isEmpty)
    }

    // MARK: - Records

    @Test func recordsFollowTheInlinePRRules() {
        let s1 = session(day: dayA, on: 0)
        let s2 = session(day: dayA, on: 7)
        let s3 = session(day: dayA, on: 14)
        let s4 = session(day: dayA, on: 21)
        let all = sets(s1, [(155, 15), (155, 12)])
            + sets(s2, [(155, 13)])            // fewer reps at the same weight: no record
            + sets(s3, [(160, 10)])            // heavier than ever
            + sets(s4, [(155, 16)])            // beats 15 at 155
        let story = LiftStory.build(data([s1, s2, s3, s4], sets: all), calendar: calendar)
        let records = Dictionary(uniqueKeysWithValues: storySessions(story).map { ($0.id, $0.record?.label) })
        #expect(records[s1.id] == .some(nil), "the first session isn't a record over anything")
        #expect(records[s2.id] == .some(nil))
        #expect(records[s3.id] == "Heaviest yet")
        #expect(records[s4.id] == "Rep record at 155")
    }

    @Test func aFirstLighterWeightIsNotARepRecord() {
        let s1 = session(day: dayA, on: 0)
        let s2 = session(day: dayA, on: 7)
        // 135 × 12 has no earlier mark at 135 to beat.
        let all = sets(s1, [(185, 5)]) + sets(s2, [(135, 12)])
        let story = LiftStory.build(data([s1, s2], sets: all), calendar: calendar)
        #expect(storySessions(story).first { $0.id == s2.id }?.record == nil)
    }

    // MARK: - Headline, gaps, wording

    @Test func headlineChangeOnlyWithinOneDay() {
        let a1 = session(day: dayA, on: 0)
        let a2 = session(day: dayA, on: 7)
        let b1 = session(day: dayB, on: 3)
        let all = sets(a1, [(150, 10)]) + sets(a2, [(160, 10)]) + sets(b1, [(200, 3)])
        let input = data([a1, a2, b1], sets: all)
        #expect(LiftStory.build(input, calendar: calendar).change == nil)
        let push = LiftStory.build(input, dayFilter: dayA, calendar: calendar)
        #expect(push.change.map { Int($0.from.rounded()) } == 200)
        #expect(push.change.map { Int($0.to.rounded()) } == 213)
    }

    @Test func timeAwayShowsFromThreeWeeks() {
        let s1 = session(day: dayA, on: 0)
        let s2 = session(day: dayA, on: 20)
        let s3 = session(day: dayA, on: 41)
        let all = sets(s1, [(100, 10)]) + sets(s2, [(100, 10)]) + sets(s3, [(100, 10)])
        let story = LiftStory.build(data([s1, s2, s3], sets: all), calendar: calendar)
        let gaps = story.months.flatMap(\.events).compactMap { event -> Int? in
            if case .gap(_, _, let days) = event { return days } else { return nil }
        }
        #expect(gaps == [21])
    }

    @Test func deloadIsWordedAsASuggestion() {
        let decision = LiftStory.describe(row(day: dayA, decision: .deload, weight: 90, createdOn: 0))
        #expect(decision.headline == "Suggested easing back to 90 × 10")
    }

    @Test func legacyRangeRowsDropTheRemovedModelsReasoning() {
        let decision = LiftStory.describe(row(day: dayA, decision: .maintain, reps: 8, high: 12, reasoning: "Old e1RM prose", createdOn: 0))
        #expect(decision.headline == "Holding at 100 × 8")
        #expect(decision.reason == nil)
    }

    @Test func waveRowsNameTheNextWeek() {
        let decision = LiftStory.describe(row(day: dayA, decision: .wave, weight: 190, reps: 3, week: 1, createdOn: 0))
        #expect(decision.headline == "Next: 3s week · 190 × 3+")
    }

    // MARK: - Training max placement

    @Test func trainingMaxSetInTheLoggerSitsJustBeforeItsSession() {
        let wave = session(day: dayB, on: 5)
        let tm = TrainingMax(
            id: UUID(), userId: user, exerciseId: exercise, value: 210, source: .estimated,
            createdAt: date(5, hour: 10).addingTimeInterval(600)
        )
        let changes = LiftStory.trainingMaxChanges([tm], sessions: [wave])
        #expect(changes.first?.date == wave.startedAt.addingTimeInterval(-1))
        #expect(LiftStory.trainingMaxChanges([tm], sessions: [wave], dayFilter: dayA).isEmpty)
        #expect(LiftStory.trainingMaxChanges([tm], sessions: [wave], dayFilter: dayB).count == 1)
    }
}

/// Planning a program-wide 5/3/1 restart, and how the story shows one.
@MainActor
struct CycleRestartTests {
    private func dayExercise(_ day: UUID, _ exercise: UUID, name: String, rule: ProgressionRule, sort: Int) -> WorkoutDayExercise {
        let json = """
        {"id":"\(UUID())","workout_day_id":"\(day)","exercise_id":"\(exercise)","sort_order":\(sort),
         "target_sets":3,"training_mode":"strength","progression_rule":"\(rule.rawValue)","created_at":0,
         "exercises":{"id":"\(exercise)","name":"\(name)","muscle_group":"chest","equipment":"barbell",
                      "is_compound":true,"default_rest_seconds":180,"created_at":0}}
        """
        return try! JSONDecoder().decode(WorkoutDayExercise.self, from: Data(json.utf8))
    }

    private func day(_ id: UUID, _ name: String, sort: Int, _ exercises: [WorkoutDayExercise]) -> WorkoutDay {
        var day = try! JSONDecoder().decode(WorkoutDay.self, from: Data("""
        {"id":"\(id)","template_id":"\(UUID())","name":"\(name)","sort_order":\(sort),"created_at":0}
        """.utf8))
        day.exercises = exercises
        return day
    }

    @Test func restartCoversEveryWaveLiftOnEveryDayAndSkipsEngineLifts() {
        let bench = UUID(), press = UUID(), row = UUID()
        let benchDay = UUID(), pressDay = UUID()
        let days = [
            day(benchDay, "Bench day", sort: 0, [
                dayExercise(benchDay, bench, name: "Bench", rule: .wave531, sort: 0),
                dayExercise(benchDay, row, name: "Row", rule: .autoregulated, sort: 1),
            ]),
            day(pressDay, "Press day", sort: 1, [
                dayExercise(pressDay, press, name: "Press", rule: .wave531, sort: 0),
                dayExercise(pressDay, bench, name: "Bench", rule: .autoregulated, sort: 1),
            ]),
        ]
        let plan = CycleRestart.plan(days: days, trainingMaxes: [bench: 210, press: 120], lowerTrainingMax: true)
        #expect(plan.lifts.map(\.name) == ["Bench", "Press"])
        #expect(plan.lifts.first { $0.name == "Bench" }?.days.map(\.name) == ["Bench day"])
        #expect(plan.lifts.map(\.newTrainingMax) == [190, 110])

        let drafts = CycleRestart.drafts(for: plan, userId: UUID())
        #expect(drafts.trainingMaxes.count == 2)
        #expect(drafts.trainingMaxes.allSatisfy { $0.source == .reset })
        #expect(drafts.rows.count == 2)
        #expect(drafts.rows.allSatisfy { CycleRestart.isRestart(decision: $0.target.decision, programWeek: $0.target.programWeek) })
        // 5s week top set: 85% of the lowered 190.
        #expect(drafts.rows.first { $0.exerciseId == bench }?.target.targetWeight == 160)
    }

    @Test func keepingTheTrainingMaxWritesNoTrainingMaxRows() {
        let bench = UUID(), benchDay = UUID()
        let days = [day(benchDay, "Bench day", sort: 0, [dayExercise(benchDay, bench, name: "Bench", rule: .wave531, sort: 0)])]
        let plan = CycleRestart.plan(days: days, trainingMaxes: [bench: 210], lowerTrainingMax: false)
        let drafts = CycleRestart.drafts(for: plan, userId: UUID())
        #expect(drafts.trainingMaxes.isEmpty)
        #expect(drafts.rows.first?.target.targetWeight == 180)
    }

    @Test func liftsWithoutATrainingMaxAreSkipped() {
        let squat = UUID(), squatDay = UUID()
        let days = [day(squatDay, "Squat day", sort: 0, [dayExercise(squatDay, squat, name: "Squat", rule: .wave531, sort: 0)])]
        let plan = CycleRestart.plan(days: days, trainingMaxes: [:], lowerTrainingMax: true)
        #expect(plan.isEmpty)
        #expect(plan.skippedNames == ["Squat"])
    }

    @Test func eachDayReadsTheLatestWeekOfItsFirstWaveLift() {
        let bench = UUID(), press = UUID(), squat = UUID()
        let benchDay = UUID(), pressDay = UUID(), squatDay = UUID(), armsDay = UUID()
        let days = [
            day(benchDay, "Bench day", sort: 0, [dayExercise(benchDay, bench, name: "Bench", rule: .wave531, sort: 0)]),
            day(pressDay, "Press day", sort: 1, [dayExercise(pressDay, press, name: "Press", rule: .wave531, sort: 0)]),
            day(squatDay, "Squat day", sort: 2, [dayExercise(squatDay, squat, name: "Squat", rule: .wave531, sort: 0)]),
            day(armsDay, "Arms", sort: 3, [dayExercise(armsDay, UUID(), name: "Curl", rule: .autoregulated, sort: 0)]),
        ]
        let t0 = Date(timeIntervalSince1970: 1_780_000_000)
        let rows = [
            CycleRestart.JournalRow(exercise_id: bench, workout_day_id: benchDay, mesocycle_week: 1, created_at: t0),
            CycleRestart.JournalRow(exercise_id: bench, workout_day_id: benchDay, mesocycle_week: 2, created_at: t0.addingTimeInterval(86_400)),
            CycleRestart.JournalRow(exercise_id: press, workout_day_id: pressDay, mesocycle_week: 3, created_at: t0),
        ]
        let weeks = CycleRestart.weekByDay(days: days, rows: rows)
        #expect(weeks[benchDay] == 2)
        #expect(weeks[pressDay] == 3)
        #expect(weeks[squatDay] == 0, "no row yet: the 5s week")
        #expect(weeks[armsDay] == nil, "no 5/3/1 lift, no week")
        #expect(CycleRestart.weekLabel(2) == "Week 3 of 4 · 5/3/1")
    }

    @Test func aRestartFinishedMidWorkoutShowsOnceInTheStory() {
        let user = UUID(), exercise = UUID(), dayId = UUID()
        let start = Date(timeIntervalSince1970: 1_780_000_000)
        let session = WorkoutSession(
            id: UUID(), userId: user, templateId: nil, workoutDayId: dayId, startedAt: start,
            completedAt: start.addingTimeInterval(3600), durationSeconds: 3600, notes: nil,
            status: .completed, createdAt: start
        )
        let set = WorkoutSet(
            id: UUID(), sessionId: session.id, exerciseId: exercise, setNumber: 1, setType: .working,
            weight: 190, reps: 3, rpe: nil, isPR: false, notes: nil, completedAt: start, createdAt: start
        )
        func restartRow(at offset: TimeInterval, session: UUID?) -> LiftStoryDecisionRow {
            LiftStoryDecisionRow(
                workoutDayId: dayId, sessionId: session, decision: .wave, targetWeight: 160, targetRepsLow: 5,
                targetRepsHigh: 5, reasoning: nil, programWeek: 0, createdAt: start.addingTimeInterval(offset)
            )
        }
        // Chosen mid-workout, then written again by the finished session.
        let data = LiftStoryData(
            sessions: [session], sets: [set],
            decisions: [restartRow(at: 1200, session: nil), restartRow(at: 3700, session: session.id)],
            trainingMaxes: [], dayNames: [dayId: "Bench day"]
        )
        let restarts = LiftStory.build(data).months.flatMap(\.events).filter {
            if case .restart = $0 { return true } else { return false }
        }
        #expect(restarts.count == 1)
    }

    @Test func onlyARestartWritesFiveWeekNextFromAWaveRow() {
        #expect(CycleRestart.isRestart(decision: .wave, programWeek: 0))
        // A finished deload week writes a verdict naming week 0.
        #expect(!CycleRestart.isRestart(decision: .increaseWeight, programWeek: 0))
        // A finished 5s week names the 3s week.
        #expect(!CycleRestart.isRestart(decision: .wave, programWeek: 1))
    }

    @Test func storyShowsARestartOnItsOwnWithoutReplacingTheSessionsDecision() {
        let user = UUID(), exercise = UUID(), dayId = UUID()
        let start = Date(timeIntervalSince1970: 1_780_000_000)
        let session = WorkoutSession(
            id: UUID(), userId: user, templateId: nil, workoutDayId: dayId, startedAt: start,
            completedAt: start.addingTimeInterval(3600), durationSeconds: 3600, notes: nil,
            status: .completed, createdAt: start
        )
        let set = WorkoutSet(
            id: UUID(), sessionId: session.id, exerciseId: exercise, setNumber: 1, setType: .working,
            weight: 190, reps: 3, rpe: nil, isPR: false, notes: nil, completedAt: start, createdAt: start
        )
        let afterSession = LiftStoryDecisionRow(
            workoutDayId: dayId, sessionId: nil, decision: .wave, targetWeight: 200, targetRepsLow: 1,
            targetRepsHigh: 1, reasoning: nil, programWeek: 2, createdAt: start.addingTimeInterval(3700)
        )
        let restartAt = start.addingTimeInterval(30 * 86_400)
        let restart = LiftStoryDecisionRow(
            workoutDayId: dayId, sessionId: nil, decision: .wave, targetWeight: 160, targetRepsLow: 5,
            targetRepsHigh: 5, reasoning: nil, programWeek: 0, createdAt: restartAt
        )
        let tm = TrainingMax(id: UUID(), userId: user, exerciseId: exercise, value: 190, source: .reset, createdAt: restartAt)
        let data = LiftStoryData(
            sessions: [session], sets: [set], decisions: [afterSession, restart],
            trainingMaxes: [tm], dayNames: [dayId: "Bench day"]
        )
        let story = LiftStory.build(data)
        let events = story.months.flatMap(\.events)

        let decision = events.compactMap { event -> String? in
            if case .session(let s) = event { return s.decision?.headline } else { return nil }
        }.first
        #expect(decision == "Next: 5/3/1 week · 200 × 1+")

        let restarts = events.compactMap { event -> String? in
            if case .restart(_, _, let headline) = event { return headline } else { return nil }
        }
        #expect(restarts == ["Cycle restarted · next: 5s week · 160 × 5+"])

        let tmChange = events.compactMap { event -> LiftStory.TrainingMaxChange? in
            if case .trainingMax(let t) = event { return t } else { return nil }
        }.first
        #expect(tmChange?.detail == "Part of the cycle restart")
        #expect(story.nextTargets.first?.text == "5s week · 160 × 5+")
    }
}

/// Choosing which lifts a restart lowers.
@MainActor
struct CycleRestartChoiceTests {
    private let bench = UUID(), press = UUID(), pullup = UUID(), row = UUID()
    private let benchDay = UUID(), pressDay = UUID()

    private func dayExercise(_ day: UUID, _ exercise: UUID, name: String, rule: ProgressionRule, equipment: String, sort: Int) -> WorkoutDayExercise {
        let json = """
        {"id":"\(UUID())","workout_day_id":"\(day)","exercise_id":"\(exercise)","sort_order":\(sort),
         "target_sets":3,"training_mode":"hypertrophy","progression_rule":"\(rule.rawValue)","created_at":0,
         "exercises":{"id":"\(exercise)","name":"\(name)","muscle_group":"chest","equipment":"\(equipment)",
                      "is_compound":true,"default_rest_seconds":180,"created_at":0}}
        """
        return try! JSONDecoder().decode(WorkoutDayExercise.self, from: Data(json.utf8))
    }

    private func day(_ id: UUID, _ name: String, sort: Int, _ exercises: [WorkoutDayExercise]) -> WorkoutDay {
        var day = try! JSONDecoder().decode(WorkoutDay.self, from: Data("""
        {"id":"\(id)","template_id":"\(UUID())","name":"\(name)","sort_order":\(sort),"created_at":0}
        """.utf8))
        day.exercises = exercises
        return day
    }

    private func target(_ exercise: UUID, _ weight: Double, _ reps: Int) -> ProgressionTarget {
        ProgressionTarget(
            exerciseId: exercise, trainingMode: .hypertrophy, targetWeight: weight, targetRepsLow: reps,
            targetRepsHigh: reps, targetRPE: 8, decision: .increaseReps, reasoning: "x"
        )
    }

    /// Bench day: Bench (5/3/1), Row. Press day: Press (5/3/1), Bench (BBB 5×10), Pull-ups (bodyweight).
    private var inputs: CycleRestart.Inputs {
        CycleRestart.Inputs(
            days: [
                day(benchDay, "Bench day", sort: 0, [
                    dayExercise(benchDay, bench, name: "Bench", rule: .wave531, equipment: "barbell", sort: 0),
                    dayExercise(benchDay, row, name: "Row", rule: .autoregulated, equipment: "barbell", sort: 1),
                ]),
                day(pressDay, "Press day", sort: 1, [
                    dayExercise(pressDay, press, name: "Press", rule: .wave531, equipment: "barbell", sort: 0),
                    dayExercise(pressDay, bench, name: "Bench", rule: .autoregulated, equipment: "barbell", sort: 1),
                    dayExercise(pressDay, pullup, name: "Pull-ups", rule: .autoregulated, equipment: "bodyweight", sort: 2),
                ]),
            ],
            trainingMaxes: [bench: 210, press: 130],
            targets: [
                benchDay: [row: target(row, 135, 10)],
                pressDay: [bench: target(bench, 155, 10), pullup: target(pullup, 0, 12)],
            ]
        )
    }

    @Test func everyLiftIsListedByDayWithBodyweightUnavailable() {
        let days = CycleRestart.choices(inputs)
        #expect(days.map(\.name) == ["Bench day", "Press day"])
        #expect(days[1].choices.map(\.name) == ["Press", "Bench", "Pull-ups"])
        #expect(days[1].choices[2].isAvailable == false)
        // Bench on its 5/3/1 day is its TM; on press day it's the BBB target — two choices.
        #expect(days[0].availableKeys.contains(CycleRestart.trainingMaxKey(bench)))
        #expect(days[1].availableKeys.contains(CycleRestart.targetKey(day: pressDay, exercise: bench)))
        #expect(days[1].availableKeys.count == 2)
    }

    @Test func lowersOnlyWhatWasPicked() {
        // Bench's TM and Press day's BBB bench; not Press's TM, not the row.
        let plan = CycleRestart.plan(inputs, lowering: [
            CycleRestart.trainingMaxKey(bench),
            CycleRestart.targetKey(day: pressDay, exercise: bench),
        ])
        #expect(plan.lifts.map(\.name) == ["Bench", "Press"], "every 5/3/1 lift restarts")
        #expect(plan.lifts.first { $0.name == "Bench" }?.newTrainingMax == 190)
        #expect(plan.lifts.first { $0.name == "Press" }?.lowersTrainingMax == false)
        #expect(plan.eases.map(\.name) == ["Bench"])
        // 155 × 0.9 = 139.5, rounded down onto the barbell grid.
        #expect(plan.eases.first?.to.targetWeight == 135)
        #expect(plan.eases.first?.to.targetRepsLow == 10)
        #expect(CycleRestart.isEase(reasoning: plan.eases.first?.to.reasoning))
    }

    @Test func aWorkoutInProgressQueuesNoLoweredTargetForItsOwnDay() {
        let plan = CycleRestart.plan(inputs, lowering: [
            CycleRestart.targetKey(day: benchDay, exercise: row),
            CycleRestart.targetKey(day: pressDay, exercise: bench),
        ])
        let drafts = CycleRestart.drafts(for: plan, userId: UUID(), skippingTargetsOn: benchDay)
        let eased = drafts.rows.filter { CycleRestart.isEase(reasoning: $0.target.reasoning) }
        #expect(eased.map(\.workoutDayId) == [pressDay])
        #expect(drafts.trainingMaxes.isEmpty)
    }

    @Test func storyShowsALoweredTargetAsPartOfTheRestart() {
        let user = UUID(), exercise = UUID(), dayId = UUID()
        let start = Date(timeIntervalSince1970: 1_780_000_000)
        let session = WorkoutSession(
            id: UUID(), userId: user, templateId: nil, workoutDayId: dayId, startedAt: start,
            completedAt: start.addingTimeInterval(3600), durationSeconds: 3600, notes: nil,
            status: .completed, createdAt: start
        )
        let set = WorkoutSet(
            id: UUID(), sessionId: session.id, exerciseId: exercise, setNumber: 1, setType: .working,
            weight: 155, reps: 10, rpe: nil, isPR: false, notes: nil, completedAt: start, createdAt: start
        )
        let afterSession = LiftStoryDecisionRow(
            workoutDayId: dayId, sessionId: session.id, decision: .increaseReps, targetWeight: 155,
            targetRepsLow: 11, targetRepsHigh: 11, reasoning: "Getting stronger.", programWeek: nil,
            createdAt: start.addingTimeInterval(3700)
        )
        let eased = LiftStoryDecisionRow(
            workoutDayId: dayId, sessionId: nil, decision: .maintain, targetWeight: 135, targetRepsLow: 11,
            targetRepsHigh: 11, reasoning: CycleRestart.easeReasoning, programWeek: nil,
            createdAt: start.addingTimeInterval(20 * 86_400)
        )
        let story = LiftStory.build(LiftStoryData(
            sessions: [session], sets: [set], decisions: [afterSession, eased], trainingMaxes: [], dayNames: [dayId: "Press day"]
        ))
        let events = story.months.flatMap(\.events)
        let decision = events.compactMap { event -> String? in
            if case .session(let s) = event { return s.decision?.headline } else { return nil }
        }.first
        #expect(decision == "Next: 155 × 11, building reps", "the session keeps its own decision")
        let restarts = events.compactMap { event -> String? in
            if case .restart(_, _, let headline) = event { return headline } else { return nil }
        }
        #expect(restarts == ["Cycle restarted · lowered to 135 × 11"])
    }
}
