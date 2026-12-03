# repIQ

A best-in-class iOS workout-logging app — SwiftUI, iOS 17+, Supabase backend. Goal: disrupt the workout-app category with intelligent autoregulation and friction-free logging (Lock Screen + Dynamic Island).

For the first App Store release the app is deliberately scoped to the **core tracking loop**: log workouts, get autoregulated progression targets, and review progress. The social and gamification layers (feed, friends, clubs, leagues, IQ points, badges, challenges, matchmaking, lift percentiles, training-now presence, and the training **streak**) were removed to keep v1 focused; they may return in a later release. See "Removed for v1" below.

This file is auto-loaded into every Claude session in this repo. Keep it accurate; outdated entries are worse than no entries.

---

## Quick reference

| What | Where |
|---|---|
| Open project | `repIQ.xcodeproj` (no workspace exists) |
| Main app target | `repIQ` (bundle: `com.repiq.repIQ`, Team: `A6A68RW9W3`) |
| Live Activity widget target | `repIQActivity` (bundle: `com.repiq.repIQ.repIQActivity`) |
| Watch app target | `repIQWatch` (bundle: `com.repiq.repIQ.watchkitapp`), embedded in the app; built by the `repIQ` scheme |
| Build for sim | `xcodebuild -project repIQ.xcodeproj -scheme repIQ -destination 'platform=iOS Simulator,name=iPhone 18 Pro' -configuration Debug build` |
| Build widget standalone | swap scheme to `repIQActivity` |
| Archive for App Store | `xcodebuild ... -configuration Release -destination 'generic/platform=iOS' -archivePath build/repIQ.xcarchive archive` |
| Supabase URL | `https://yuwtotiahdmnjplrumdu.supabase.co` (config in `repIQ/Config/Supabase.swift`) |
| App Group | `group.com.repiq.shared` (used by Live Activity intent bridging) |
| Current shipping version | `1.5 (build 18)` on TestFlight (Dec 2026) — Apple Health, the Apple Watch app (remote logging, heart rate, crown, start workouts, add sets), cool-down sets. Earlier: `1.5 (build 15)` (Sep 2026) — Wendler 5/3/1 + BBB on a per-exercise progression rule with training maxes, Progress tab scoped to one program, template ordering fix. Build 14 (Sep 2026) added straight-set strength + the honest program catalog, inline PR detection and crash-recovery fixes |

---

## Top-level architecture

```
RootView (AppState)
 ├─ AuthView                        if !isAuthenticated
 ├─ OnboardingView                  if needsOnboarding
 └─ MainTabView                     authenticated + onboarded
     ├─ Home      DashboardView
     ├─ Progress  ProgressTabView
     ├─ (+)       StartWorkoutSheet — or resumes the running workout
     ├─ History   WorkoutHistoryView
     └─ You       ProfileView

WorkoutCoordinator (hoisted to RootView, env-injected)
 ├─ owns ActiveWorkoutViewModel
 ├─ presentation: .hidden | .minimized | .expanded
 ├─ static current: weak ref so App Intents can reach the running VM
 └─ drives the fullScreenCover binding in MainTabView for the workout overlay
```

- **Four tabs and a start button** in a custom `RQTabBar`: Home, Progress, +, History, Settings (gear). (A 4th "Social" tab was removed for v1; History became a tab in the Dec 2026 redesign.)
- **Observation:** Swift's `@Observable` macro everywhere — *not* `ObservableObject`. Bindings via `@Bindable`.
- **State of truth:** `WorkoutCoordinator` owns the in-flight `ActiveWorkoutViewModel`. SwiftUI `@State` is for view-only ephemeral UI state.
- **Navigation:** Each tab is its own `NavigationStack`. The active workout is presented via `fullScreenCover` whose binding is custom — dismissing it minimizes (preserves VM) instead of tearing down. See `MainTabView.expandedBinding`.

---

## Project layout

```
repIQ/
 ├─ App/                  RootView, MainTabView, AppState, splash
 ├─ Auth/                 AuthView, sign-in/up flows, OAuth
 ├─ Onboarding/           7-step OnboardingView
 ├─ Config/               Supabase client config, AppConstants (Constants.swift), AppStorage keys
 ├─ Design/               Theme.swift (RQColors, RQSpacing, RQRadius), Typography.swift
 ├─ Models/               Domain types (Codable structs, enums)
 ├─ Services/             Supabase calls + local services (one class per file)
 ├─ ViewModels/           @Observable VMs; ActiveWorkoutViewModel is the giant
 ├─ Views/
 │   ├─ App/              Tab + root
 │   ├─ Auth/, Onboarding/
 │   ├─ Dashboard/        Home tab
 │   ├─ Progress/         Progress tab
 │   ├─ Social/           Only the Rep Sheet monthly recap survives here now (RepSheetView)
 │   │   └─ Wrapped/      RepSheetDeckView, MonthlyReportView, MonthlyComparisonView
 │   ├─ Profile/          Profile tab
 │   ├─ Templates/        Template + WorkoutDay editing
 │   ├─ Workout/          ActiveWorkout, SetLogger (hero-ring logger), PR celebration, mini-bar, summary
 │   ├─ History/          Past sessions, lift index, lift story
 │   ├─ Goals/            Goal setting
 │   └─ Components/       RQCard, RQButton, RQTextField, RPESelector, etc.
 ├─ Intents/              LiveActivityIntent definitions + WorkoutIntentBridge
 ├─ Utilities/, Extensions/
 ├─ Assets.xcassets/      App icons, accent color, etc.
 ├─ Info.plist
 └─ repIQ.entitlements    App Group, push (if added later)

repIQWatch/                Apple Watch app target (folder-synced): repIQWatchApp (+ app delegate), PhoneLink, WorkoutRecorder, WorkoutRemoteView, entitlements, Assets
repIQWatch-Info.plist      Watch Info.plist additions (background mode), merged with the generated one; outside the synced folder
Shared/                    Folder-synced into BOTH the app and the Watch app: WatchMessages.swift

repIQActivity/             Live Activity widget extension target
 ├─ repIQActivityBundle.swift
 ├─ repIQActivityLiveActivity.swift  (Lock Screen + Dynamic Island layouts)
 ├─ Info.plist
 └─ repIQActivity.entitlements       Same App Group as main app
```

Xcode 16's **filesystem-synchronized groups** are used for the main `repIQ` target, `repIQWatch`, `repIQTests` and `Shared/` (in both app targets) — any file added under `repIQ/` is auto-included, and deleting a file removes it from the build with no `project.pbxproj` edit. The widget target uses traditional explicit references; new files for the widget target must be added to `project.pbxproj` manually (see how `WorkoutIntentBridge.swift` etc. are referenced from `../repIQ/Intents/`).

### Current services

`AnalyticsService` (history aggregates; much of it now unread since the Progress rebuild), `AuthService`, `DigestService` (Monthly Wrapped), `ExerciseLibraryService`, `ExportService`, `GoalService`, `WatchSyncService` (iPhone side of the Watch app), `GymService` (Profile "set your gym" — vestigial without gym leaderboards, kept for now), `HealthKitService` (Apple Health: save finished workouts, read body weight), `CycleRestartService` (program-wide 5/3/1 restart), `InsightEngine`, `LiftStoryService` (one lift's whole history across days, and the History tab's list of lifts), `LiveActivityService`, `NetworkMonitor`, `NotificationService`, `OfflineSetQueue`, `ProfileService`, `ProgressionService`, `SetFeedbackEngine`, `ProgressReportService` (Progress tab report and insight rules), `TargetAdherenceService` (grades logged sets against stored targets), `TemplateService`, `TrainingMaxService` (per-lift training max rows for 5/3/1), `WaveProgression` (pure 5/3/1 rule — percent tables, cycle-end verdict, journal row), `WidgetService`, `WorkoutAutoSave`, `WorkoutService`, `WrappedArchetype` (Rep Sheet "style" card — internal name kept).

`TargetAdherenceService` grades **mode-aware**: hypertrophy counts every working set (they share one prescription), ramped strength counts only the top set (the ramp is meant to feel easy, and the engine judges the top set alone), straight-set strength counts every set. The set scheme isn't in `progression_log`, so straight sets are recognised by their *stored* targets all sharing one weight; reconstructed sessions (no stored targets) keep the top-set rule because they predate straight sets. Sessions logged before targets were persisted are **reconstructed at read time** from `progression_log` — each row is the prescription the *following* session was given, so the applicable one is the last recorded before that session started. That reconstruction is exact for everything actually graded; the only thing it can't reproduce is individual ramp-up weights, which were never graded.

`DigestService` owns both the (idle) weekly digest and the **Rep Sheet** monthly recap.

The social/gamification services (`SocialService`, `FeedService`, `ChallengeService`, `MatchmakingService`, `LiftPercentileService`, `PresenceService`, `TipsService`, `NudgeService`, `GamificationService`) were **deleted**.

---

## Domain glossary

Critical to read before touching workout logic.

- **Set** — a single attempt: weight × reps, optional RPE. Type ∈ `{warmup, working, cooldown, drop, failure}`.
- **Working set** — counts toward progression. Warmup/cooldown do not.
- **Rep** — one repetition of the movement.
- **RPE (Rate of Perceived Exertion)** — 1–10, optional. 8 = "could do 2 more reps before failure," 10 = max effort. Used by progression engine to detect hidden fatigue.
- **e1RM (estimated 1-rep max)** — Epley formula: `weight × (1 + reps / 30)`. Confidence is high at low reps (1–5), low at high reps (15+). Defined on `WorkoutSet.estimated1RM`.
- **Volume** — `weight × reps`, summed across sets / exercises / sessions.
- **Training mode** — per-exercise on a workout day:
  - `hypertrophy`: 10–15 reps, target RPE 8.0, **straight sets** (same weight × reps every set; RPE climbs 0.5/set due to fatigue).
  - `strength`: 3–5 reps, target RPE 8.0. Layout depends on the **set scheme** below.
- **Set scheme** — `workout_day_exercises.set_scheme` ∈ `{ramped, straight}` (Sep 2026, `20260910_set_scheme.sql`). Consulted **only for `strength`**; hypertrophy is always straight and ignores it. `ramped` (default): weight ascends from ~80% start pct to the top set, RPE ramps 6.0 → target, the top set alone is judged. `straight`: every set at the prescribed weight, the weakest set gates progression, every set is graded for adherence. Decoded leniently (`decodeIfPresent ?? .ramped`) so a client ahead of the migration still loads templates.
- **Progression rule** — `workout_day_exercises.progression_rule` ∈ `{autoregulated, wave_531}` (Sep 2026, `20260914_progression_rule_and_training_max.sql`). *Who decides the numbers.* `autoregulated` (default) is the engine; `wave_531` is Wendler's 5/3/1. Three orthogonal axes: `training_mode` (rep band / effort), `set_scheme` (layout), `progression_rule` (authority). A non-autoregulated rule owns the layout, so `set_scheme`, `target_sets` and `rep_cap` are ignored under it. Strength-only; switching the mode drops it. A program rule is added **only when a program's identity is the rule and the engine can't express it** — the catalog cut of Sep 2026 stands otherwise.
- **Training max (TM)** — `training_maxes` table, per user + exercise, **append-only** (latest row wins; `source` ∈ `manual | estimated | bump | hold | reset | recalibrated`). 5/3/1 sets it at 90% of a true or estimated 1RM so every prescribed set is submaximal. Asked once, in the logger, the first time a wave lift is logged (`TrainingMaxCard`, prefilled from best e1RM × 0.9 when history exists); nothing on that lift can be logged until it's answered. Moves only at the cycle boundary.
- **Wave** — one 5/3/1 session: three sets at `TM × {65/75/85 | 70/80/90 | 75/85/95 | 40/50/60}%` for the 5s / 3s / 5/3/1 / deload weeks, the last set of a non-deload wave an **AMRAP** (`5+`, `3+`, `1+`; the stored target is the *minimum*, so adherence stays binary). Wave index is carried in `progression_log.mesocycle_week` (`ProgressionTarget.programWeek`) as "the wave the *next* session runs" — derived from the journal, not a session count, so backdated workouts can't skew it. Rounding is to the *nearest* increment (`WaveProgression.round`), unlike the engine's round-down.
- **Progression target** — output of `ProgressionService.calculateTarget` (or `WaveProgression.nextTarget` for a wave lift): prescribed `targetWeight × targetReps @ targetRPE` for next session, plus a `decision` ∈ `{increaseWeight, increaseReps, maintain, deload, deloadVolume, wave}` and English `reasoning`. `.wave` is **neutral** — a program moved to its next scheduled step; `fetchProgressionRate` skips it and reads the lift's last real verdict (reaching past the 28-day window if the cycle hasn't closed inside it).
- **Mesocycle** — training block measured in `weeksSinceDeload`. RPE offset escalates: 0 weeks (offset 0), 3–4 weeks (+0.5), 5–6 weeks (+1.0), 7+ weeks (force deload).
- **Deload** — planned recovery week (~90% of current e1RM). Triggered proactively at 7+ weeks or reactively on declining e1RM / consecutive bad sessions.
- **PR (Personal Record)** — max ever lifted. Types: `weight`, `reps` (at a specific weight), `volume`, `estimated1rm`. Detected inline during set completion (instant celebration) and again post-session against DB.
- **Workout day** — a named day in a template (e.g. "Push A", "Pull B"). Same exercise on different days has **independent progression history** — see "Workout-day scoping" below.
- **Superset** — two+ exercises performed back-to-back with no rest between, then rest after the round. Configured at session-level (not in template), via `ExerciseLogEntry.supersetGroup: Int?`.
- **Pending set** — set logged offline, queued in `OfflineSetQueue` until network returns. Marked completed in UI immediately so workouts continue without interruption.
- **Goal target** vs **pending value** — on `SetEntry`: `targetWeight/targetReps/targetRPE` are immutable snapshots from `perSetTarget` at workout start; `weight/reps/rpe` are the live values that get adjusted (in-app inputs or Live Activity steppers) and ultimately saved. The snapshot is **also persisted** to `workout_sets.target_weight/target_reps/target_rpe` at log time — see "Target adherence" below.
- **Target adherence** — how often a lifter met the prescription. A set is **graded** only when it is a working set carrying a stored target (`WorkoutSet.isGraded`); it is a **hit** when `weight >= target_weight && reps >= target_reps` (`WorkoutSet.hitTarget`). Deliberately binary — there is no "one rep short" state. Lifting *lighter* than prescribed is a miss regardless of reps, otherwise dropping the weight and repping out would outscore doing what was asked. Targets are stored only when the engine actually prescribed one, so warm-ups, cool-downs, drop/failure sets, extra sets beyond the prescription, and the first session of a brand-new exercise all persist NULL and are excluded from adherence rather than counted as misses.
- **Rep Sheet** — a per-month recap generated by `DigestService` and rendered as a swipeable industrial spec-card **deck** (`RepSheetDeckView`, single accent blue, tap-zones + drag, depleting/restacking stack, exit-any-time). `DigestService.generateRepSheet` builds a display-ready deck at generation time — each card gated on data sufficiency, then notability-ranked (cover first, always-on next-month coaching last, ≤10 total) — and persists it to the previously-unused `monthly_wrapped.data` JSONB column (`RepSheetContent`). Self-contained retention feature, no friends required; surfaces via a Dashboard banner and a Progress-tab CTA/badge. (Formerly "Monthly Wrapped"; renamed to shed the Spotify association. Internal `DigestService` helper names and the `monthly_wrapped` table keep the old names.)

---

## Persistence model — three layers

Critical to keep in your head when touching anything that writes data.

### Layer 1: Supabase remote (primary source of truth)

- Completed sets, sessions, profile, goals, PRs, monthly wrapped.
- Tables of note (still live): `workout_sessions`, `workout_sets`, `exercises`, `templates`, `workout_days`, `workout_day_exercises`, `profiles`, `personal_records`, `goals`, `training_maxes` (Sep 2026), and the monthly-digest tables. `progression_log.session_id` (Dec 2026) links each row to the session that produced it. `progression_log.mesocycle_week`, unused since the initial schema, now carries a wave lift's next wave index.
- `workout_sets` carries the **per-set target snapshot** (`target_weight`, `target_reps`, `target_rpe`, added Aug 2026 in `20260823_set_targets.sql`). Nullable, written only for working sets the engine prescribed. Rows logged before that migration are NULL — `progression_log` can reconstruct hypertrophy straight sets and strength top sets for older sessions, but **not** individual ramp-up weights, which only ever existed on `SetEntry`.
- **Deferred/idle tables:** the social/gamification tables (`iq_points_ledger`, `user_badges`, `feed_items`, `feed_reactions`, `feed_comments`, `friendships`, `clubs`, `club_members`, `user_presence`, league columns, etc.) still exist in the database but the client no longer reads or writes them. Their migrations remain under `supabase/`. Leave them; re-wiring them is a future-release task.
- Profile is auto-created by a DB trigger on auth signup. If email confirmation delays the trigger, `RootView.AppState.syncUsernameFromMetadata()` patches the username on next sign-in (`repIQ/Views/App/RootView.swift`).
- Auth client config: `repIQ/Config/Supabase.swift`. Anon key in source (safe — public).

### Layer 2: SyncOutbox (ordered, durable write queue) + OfflineCache

- **Every workout write goes through `SyncOutbox`** (`repIQ/Services/SyncOutbox.swift`, file `Documents/sync_outbox.json`): create session, save set, delete set, complete session, abandon, insert training max, and **finalize**. Writes are enqueued first and sent in the background, so logging a set is instant and works with no signal. (Replaced `OfflineSetQueue`, which only retried sets — a workout finished offline was never marked complete and never got its progression row. Its `pending_sets.json` is migrated on first launch.)
- **Strict FIFO.** A set can't land before its session exists, and a finalization must not read history before its sets and completion are on the server. The drain stops at the first failure and retries on reconnect, at launch and on return to foreground.
- **Every op is idempotent.** Ids are generated on the device (`SessionDraft`, `SetDraft`, `TrainingMaxDraft`) and inserts are insert-or-ignore on that id, so replaying an op whose response was lost is harmless. `completed_at` is the time the set/workout actually happened, not the sync time.
- **Only a database rejection (`PostgrestError`, excluding PGRST30x auth) counts toward dropping a write** (after 5). Any other failure just waits — misclassifying an error must never lose a workout.
- **Finalization** (`WorkoutFinalizer`, `PendingFinalization`): PR detection, the engine / 5/3/1 progression row, cycle verdict, goals — run from a `SavedWorkoutState` snapshot. Network failures throw (a target computed from a silently failed history fetch is a wrong target). Progress is checkpointed per exercise so a retry doesn't write a second progression row. `completeWorkout` waits ≤12s for it; otherwise the summary shows "Saved on your phone" and PRs/targets arrive with the sync.
- **The completion is queued before the crash-recovery snapshot is cleared**, so one of the two always holds the workout.
- **Offline start:** `OfflineCache` (Application Support, per user) keeps the template list and, per workout day, a `WorkoutDayContext` (previous sets, targets, TMs, wave contexts, PR baselines). Written on every online start, after each finalization, and warmed for the current program's days from the dashboard. A start with no signal prescribes from it and shows a notice; a context missing targets or TMs (`isComplete == false`) is never cached over a good one.
- Use `supabase.auth.currentUser` (stored session) in offline-capable paths, never `auth.session` — that one refreshes over the network and throws offline.
- Known limit: two sessions of the **same day** in a row, both offline, means the second is prescribed from the copy saved before the first. The engine catches up when the finalizations run.

### Layer 3: WorkoutAutoSave (crash recovery snapshot)

- File: `Documents/active_workout_state.json`.
- Written on every set completion, on a 30s tick (`autoSaveTask`), and when the scene goes inactive/background. The scene observer lives on `MainTabView`, not `ActiveWorkoutView` — the cover leaves the hierarchy when the workout is minimized, so a mini-bar workout would otherwise only be as fresh as the last tick.
- Carries the full in-progress workout: sessionId, workoutDayId, templateName, dayName, startTime, all `SavedExerciseState` + `SavedSetState`. The snapshot deliberately holds only what the DB cannot reproduce — template config (`setScheme`, `repCap`, `restSeconds`, `notes`, `useAddedWeight`) and each set's **GOAL snapshot** (`targetWeight/targetReps/targetRPE`). Without the latter a recovered `SetEntry` falls back to its pending values as the target and persists one it trivially meets, polluting adherence.
- On app launch, `MainTabView.task` checks `WorkoutAutoSave.hasRecoverableState` and shows "Resume Workout?" if a state exists ≤ 4 hours old. Resume is two steps: `restoreFromSavedState` (synchronous, sets + timers) then `hydrateRecoveredContext()` re-fetches previous sets, latest targets and PR baselines with the same calls `startWorkout` makes — the prior session is still the last *completed* one, so they resolve identically.
- Cleared on Finish or Abandon.
- See `repIQ/Services/WorkoutAutoSave.swift`.

**Conflict policy:** last-write-wins. There's no merge logic. Don't add one without a real reason.

---

## Weight units

- **Stored weights are in the user's unit** (`profiles.weight_unit`, `lbs` | `kg`). Nothing in the app converts a weight it reads: the engine, PR checks, adherence and charts treat stored numbers as plain numbers.
- **Switching converts the user's whole history server-side** in one transaction: `switch_weight_unit(new_unit)` (`supabase/migrations/20261130_switch_weight_unit.sql`) converts `workout_sets`, `progression_log`, `training_maxes`, weight/volume/e1RM `personal_records`, goals whose `unit` starts with the old unit (label included), and `monthly_wrapped` scalar columns. **Never write `weight_unit` directly** — that relabels every number without converting it. `ProfileService.switchWeightUnit` is the only writer.
- **Conversion is exact and reversible** (2 dp; going to lb, values within 0.015 lb of a quarter pound snap onto it — `convert_weight_value`). lb → kg → lb returns identical rows (verified by fingerprinting every weight). Targets are *not* rounded in SQL — rounding to plates in both directions drifted (25 lb → 12.5 kg → 30 lb). Instead `perSetTarget` snaps a loaded target to the nearest increment (`ProgressionTarget.onIncrement`), so a converted 70.31 kg is prescribed as 70.
- **`WeightUnit.current`** (UserDefaults, set from the profile at launch and on switch) supplies only unit-dependent *constants* and labels: `increment(for:)` (5 lb / 2.5 kg), `barWeight` (45 / 20), `plates` (kg: 25/20/15/10/5/2.5/1.25, IWF colours in `PlateBreakdownView`), logger `fineStep`/`coarseStep`, `symbol`/`displayName`. 5/3/1 cycle bumps are one or two barbell increments, so +5/+10 lb become +2.5/+5 kg automatically.
- **The switch is refused while a workout is open or `SyncOutbox` has pending work** — both hold old-unit numbers that would land after the conversion.
- Cached `WorkoutDayContext`s carry their unit and are discarded on read after a switch. Rep Sheet decks are rendered snapshots and label themselves (`RepSheetContent.weightUnit`, absent = lbs).
- Things defined in pounds convert explicitly: strength-standard ratios are unit-free (bodyweight in the user's unit via `fromKilograms`), the Volume Hammer threshold uses `toPounds`. Body weight stays in kg (`profiles.body_weight_kg`).
- The ledger's BEAT/MATCH/MISS treats weights within half a fine step as the same load, so the first session after a switch doesn't read 70 kg vs 70.31 kg as a miss.
- **Available weights (Profile → Available Weights)** — `EquipmentSettings`, saved to `profiles.equipment_settings` (JSONB, `20261201_equipment_settings.sql`) and mirrored in UserDefaults like the unit; kept per unit. Enabled plates, bar weight and dumbbell step. **Every prescribed weight rounds through `WeightUnit.loadGrid(for: equipment)`**, never plain multiples of an increment from zero: barbell/smith = `bar + n × (2 × smallest plate)` (no 2.5 lb plates → 45, 55, 65 …; 150 is not loadable), dumbbells = the rack step, cables/machines/other = 5 lb / 2.5 kg. Below the bar weight a barbell lift is a fixed bar or EZ bar and rounds from zero (a 25 lb curl must not jump to 45). `LoadGrid.nearest` breaks exact ties downward — a prescription never rounds heavier on a coin flip. Jump *amounts* (the engine's 5% cap) are whole increments, not grid points. 5/3/1 cycle bumps stay at book values (5/10 lb, 2.5/5 kg) — the TM is never loaded, only its percentages, which are rounded to the grid. Logger steppers are one and two grid steps (`stepperSteps`). `PlateCalculator` solves exactly (fewest plates, coin-change in quarter units): greedy fails once plates have gaps (50/side from 45/35/25/10 is 25+25).
- **Onboarding asks the unit** on its first step (defaulting from the phone's region). Goal presets are round numbers in that unit (225 lb ↔ 100 kg, both "two plates"), the body step takes cm/kg or in/lb, and finishing calls `switch_weight_unit` before writing the goal (a no-op when it already matches).

## Apple Health (Dec 2026)

`HealthKitService` + Settings → **Apple Health** (`AppleHealthSettingsView`). Two switches, both **off until turned on**, each asking iOS for permission the first time (UserDefaults `healthSaveWorkouts`, `healthReadBodyWeight`). Entitlement `com.apple.developer.healthkit` (no clinical/background access); `NSHealthUpdateUsageDescription` and `NSHealthShareUsageDescription` in `Info.plist`.

- **Save workouts:** `completeWorkout` saves the finished workout as `.traditionalStrengthTraining` (indoor) through `HKWorkoutBuilder` — start, end, duration only; the phone measures no heart rate or calories (those come with the Watch app). Start is the workout's date for a backdated session, `startTime` otherwise; duration at least a minute. It runs on the phone, independent of `SyncOutbox`, so it works offline.
- **Going forward only.** Workouts finished before the switch was turned on are not back-filled (a deliberate scope decision).
- **No duplicates:** every saved workout carries the session id in `HKMetadataKeyExternalUUID`; `saveWorkout` checks for it first (which is why the app also asks to *read* workouts).
- **Date edits:** HealthKit samples can't be edited, so `SessionDetailView`'s move calls `moveWorkout`, which deletes the saved one by that UUID and saves it again at the new time. A workout never saved to Health stays unsaved.
- **Body weight:** on turning it on and on every return to the foreground (`MainTabView`), the newest Health body-mass sample is written to `profiles.body_weight_kg` (`ProfileService.updateBodyWeight`) when `BodyWeightSync.shouldApply` says so: newer than the last sample applied (`healthLastBodyWeightSample`, so an old scale reading never undoes a weight typed in the app) and different by ≥ 0.05 kg. Pure rule, tested in `BodyWeightSyncTests`.
- iOS reports write permission but never read permission, so a denied body-weight read just looks like "no weight in Health yet"; the settings text says where to check.
- Health data stays on the phone except that body-weight value. The App Store privacy label and privacy policy must say so.

## Apple Watch (Dec 2026)

**The iPhone owns the workout; the Watch is a remote.** No workout state, Supabase client or engine lives on the Watch. That keeps one source of truth (`ActiveWorkoutViewModel`), and everything a set triggers (outbox, PR check, rest, autosave, Live Activity) happens exactly as for a set logged on the phone.

- **Phone → Watch:** `WatchSyncService.send(WatchWorkoutState)` from `pushActivityUpdate` and `startLiveActivity` (`watchState(from:)` maps the Live Activity's `ContentState`, so the Watch, Lock Screen and Dynamic Island always show the same upcoming set). Sent as the WatchConnectivity application context (what a Watch app opened later reads) plus a message when the Watch is reachable; only when it changed. `unregisterIntentHandlers` sends `.inactive` at finish/abandon.
- **Watch → phone:** `WatchCommand` (`logSet`, `weightUp/Down`, `repsUp/Down`, `skipRest`) via `sendMessage`; the phone runs it through **`WorkoutIntentBridge`**, the Lock Screen's path, and replies with the new state or the bridge's error text ("Open repIQ to continue your workout."). Weight moves by `weightIncrement` (`WatchWorkoutState.weightStep`), like the Lock Screen, not the logger's load-grid steps.
- **Digital Crown** (`SetEditor`): turns the weight tile (reps on a bodyweight lift; focus given 150 ms after the screen appears — set at once it was lost on launch), in `weightStep` steps; the tile it turns is outlined in the accent colour. Reps and bigger changes go through `ValueEditor`, whose Done sends one exact value at once. Edits show at once and go to the phone as **one exact value** (`WatchCommand.setValues` + `weight`/`reps` keys → `WorkoutIntentBridge.setValues` → `handleSetValuesFromIntent`, pending values only, never the GOAL snapshot) once the crown rests 0.6 s — not as a stream of steps. Log with a change still unsent sends the values along with `.logSet`, so the set is logged as shown. A refused change (no upcoming set) snaps back to the phone's values. The Watch's `weightUp/Down`, `repsUp/Down` commands stay for compatibility but the Watch no longer sends them.
- **Layout (Dec 2026, "redesign for space"):** two pages in a horizontal `TabView`, as Apple's own workout apps do — **controls on the left** (`ControlsPage`: Undo <last set> via `.undoLast` → `undoFromWatch`, Next/Skip to <exercise>, Finish), **the workout on the right**, shown first. Most sets need no edit (they're prefilled), so the set page is built for logging: two large value tiles and a full-width Log button; **double tap logs** (`handGestureShortcut(.primaryAction)` — on the rest page it skips rest, on the PR card it dismisses, in the editor it's Done). Tapping a tile opens **`ValueEditor`**: the value large with the crown, half-width − / + (48 pt), and a full-screen keypad for big jumps (first key replaces, as on the phone). The rest page leads with how the set went (`lastResult`: "55 × 5 · hit target" / "+2 reps" / "2 short" / "lighter than target", from the set's GOAL snapshot). `watchUndoRef` is kept apart from the phone's 6-second Undo banner (`lastLogged`). "Last time" is hidden for 5/3/1 lifts, as on the phone. `ValueEditor` takes its starting value in `init`: a `Group`'s `onAppear` re-ran on switching to the keypad and reset it.
- **Fits every Watch without scrolling (Dec 2026).** The set page is a `GeometryReader`, not a `ScrollView`: header, tiles that take the leftover height (40–80 pt), and a Log button capped at 44 pt, so Log is always on screen; "Last time" appears only above 160 pt of height. Every button label is `WatchLabel` — up to two lines, shrinking to 70% before it would truncate. The editor's keypad rows share the height (22–40 pt). Checked on the 40 mm SE 3, the 46 mm Series 12 and the 49 mm Ultra 4 with `-repIQDemo set|warmup|done|rest|idle`.
- **The Watch works on the phone's live set**, the same one its logger shows (`watchLiveSetIndex` = first unlogged set on the current exercise, warm-ups first), not only the next working set the Lock Screen steps through. `SetKind` now has `warmup / working / drop / failure / cooldown / other`, each with a tint (warm-up orange, cool-down teal). Values and logging go through `liveSetValuesHandler` / `logLiveSetHandler`. Warm-ups and cool-downs arrive empty (hard constraint #1) and offer the phone's tap-to-use starting point (`suggestedWeight` / `suggestedReps`: the warm-up ramp step, or the last weight used on a lift with no prescription); Log reads "Enter weight and reps" until both are set.
- **Add a set from the Watch** (controls page, or the "All sets logged" screen): Warm-up, Working, Drop, Failure, Cool-down → `.addSet` + `setType` → `addSetHandler` → `addSet(exerciseIndex:setType:)`. **Cool-down is now on the phone's "+ Set" menu too.**
- **Start a workout from the Watch.** With no workout running the Watch shows "Start workout" → `WorkoutPicker`: asks the phone (`.listWorkouts` → `WatchCatalog`: programs with their days in order, plus the `UpNext.pick` day, from the server or the offline template copy), lists "Up next" then every program's days; tapping one sends `.startWorkout` + `templateId`/`dayId`. The phone runs `WorkoutCoordinator.startWorkoutFromWatch`, which starts the session itself (in the background the workout screen whose `.task` normally starts it isn't drawn); `ActiveWorkoutViewModel.startRequested` makes the screen's own start a no-op afterwards. Both replies run inside a UIKit background task. Refused while a workout is already running.
- **Watch screens** (`WorkoutRemoteView`):
  - *Set:* weight and reps tiles (crown on weight), `Log 185 × 8`, target and last time in the header. A 5/3/1 "+" set reads `5+ · max reps` and `Log 185 × 5+` (`WatchWorkoutState.isAMRAP`). A lift with no prescription offers `use 105 lb` (`lastUsedWeight`, never applied on its own). A 5/3/1 lift without a training max says to set it on the phone (`needsTrainingMax`; the phone also refuses a wrist log for it). Below the fold: `Skip to <next>` and `Finish workout` (confirmed).
  - *Exercise done:* `Next: <exercise>` (`.nextExercise`), or `Finish workout` on the last one.
  - *Rest:* countdown, next set (or next exercise), last time's numbers, "How hard was that set?" 6–10 while the phone's `pendingRating` is open (`.rate` → `rateLoggedSet`), `+30 s` (`.addRest`), Skip, and Finish after the last exercise. A wrist tap when rest ends (while on screen).
  - *Records:* a PR card with a double haptic, once per record (`WatchPR.id`, the phone's `prCelebration`).
  - *After finishing:* "Workout saved" with time, sets, average heart rate and calories from the recording.
  - Warm-ups say to log them on the phone (hard constraint #1). Haptics play on the phone's answer, not on tap, so a failed log never feels like a success. The welcome-back and deload prompts show a "choose on your iPhone" notice.
- **The Watch never lags the phone.** `exercises`, `currentExerciseIndex`, `pendingRating`, `prCelebration`, `pendingReturn` and `pendingDeload` have `didSet { scheduleWatchSync() }` (250 ms coalesced; the Live Activity isn't touched, its budget is limited), because phone-side edits — steppers, number pad, starting-weight chips — change sets without `pushActivityUpdate`. Before this the Watch showed 95 while the phone held 100, and the Watch's Log logged 100. Log also always sends the values on screen. Nothing goes to the Watch before `startLiveActivity` (`watchLinked`: a recovered workout the lifter discards must not start a recording) or after finish/abandon (`hasEnded`: cancelling rest while finishing pushed one last "still going" state after the end, which restarted the Watch's recording).
- **Recording safety (`PhoneLink` / `WorkoutRecorder`):** an end state only stops the recording tagged with that session id, is handled once (it arrives as message and context), and never tears down a recording still starting — on launch the stored context is the *previous* workout's end, and treating the new untagged recording as its own once started two `HKWorkoutSession`s in parallel. `didFailWithError` resets only if it's the current session.
- **The Watch records the workout for Apple Health** (`WorkoutRecorder`: `HKWorkoutSession` + live builder) when "Save workouts to Apple Health" is on and the workout isn't backdated (`WatchWorkoutState.recordsHealth`). That gives heart rate (shown beside the clock) and calories, and keeps the Watch app running with the wrist down (`WKBackgroundModes: workout-processing` in `repIQWatch-Info.plist`; HealthKit entitlement and usage strings on the Watch target). The Watch asks for its own Health permission the first time.
  - **Start:** `startLiveActivity` (new workout or resumed after a crash) calls `HealthKitService.launchWatchWorkout` → `HKHealthStore.startWatchApp`, which opens the Watch app into `WatchAppDelegate.handle(_:)`. Opening the app by hand during a workout starts it too (`PhoneLink.followRecording`).
  - **Who saves:** the Watch tags its workout with the session id (`HKMetadataKeyExternalUUID`) and tells the phone (`WatchMessageKey.recording`, as a message plus a queued `transferUserInfo`); the phone remembers it (UserDefaults `watchRecordingSessions`) and `saveWorkout` then skips its own copy. A Watch that never got permission never announces, so the phone saves as before.
  - **End:** `completeWorkout` sends `.ended(finish: .save)` → the Watch finishes its workout; `abandonWorkout` sends `.discard` → thrown away. A plain "no workout" (the phone app relaunched) leaves the recording running and the Watch offers Save / Discard itself ("Still recording").
  - Known gaps: if the phone finishes before the Watch's note arrives, Health gets two copies. `moveWorkout` (date edit in History) can't delete a workout the Watch saved, so it leaves it where it was. `transferUserInfo` never reaches the app between simulators (verified only the message path there).
- Debug-only: launch the Watch app with `-repIQDemo set` or `-repIQDemo rest` to see those screens with sample data.
- Simulator: a Watch simulator must be **paired** with the iPhone one (`xcrun simctl pair <watch> <phone>`); install the embedded `repIQ.app/Watch/repIQWatch.app` on it.

## Database migrations

**The live project has no migration history** — every file under `supabase/migrations/` was applied by hand in the SQL editor. **Never run `supabase db push`**: it would re-run all of them against production. Apply a new migration on its own with `supabase db query --remote -f supabase/migrations/<file>.sql` (CLI linked with `supabase link --project-ref yuwtotiahdmnjplrumdu`, signed in with the GitHub-based Supabase account), and check the live schema read-only first (`supabase db query --remote --read-only "..."`). New functions are granted to `anon` by default in Supabase; revoke it explicitly.

## Progression engine — the heart of the app

`repIQ/Services/ProgressionService.swift::calculateTarget(...)` decides what to prescribe next session. Read this whole file before changing anything in it. `calculateTarget` dispatches by training mode to `hypertrophyTarget` / `strengthTarget` / `straightStrengthTarget` (strength picks by `setScheme`; bodyweight → `calculateBodyweightTarget`). **All paths are double progression**; they differ in what drives the weight bump. e1RM is intentionally *not* a decision input for hypertrophy — the Epley/Brzycki estimate is unreliable in the 10–15 rep band, so hypertrophy follows actual reps against the range instead. (This replaced the old unified e1RM-trend + confidence-gate model, which stalled weight whenever the *median* rep count sat below the cap and never credited beating the prescription.)

Both mode functions share the same preamble ordering: **deload safety nets → baseline (<2 sessions) → single off-day → progression state machine.**

**The prescription is a single rep goal, not a range.** `targetRepsLow == targetRepsHigh` always (so `targetRepRangeDisplay` renders one number, e.g. "185 × 10"). The rep *band* (10–15 etc.) still lives on `TrainingMode.repRange` and drives the weight-bump trigger and reset; the target is just the one number to hit this session, which climbs week to week toward the top of the band.

**Legacy `progression_log` rows are normalized at read, not migrated.** Rows written before the rewrite still carry a rep *spread* and reasoning prose from the old e1RM-trend model. `ActiveWorkoutViewModel.clampedTarget` treats `low != high` as the legacy marker (the current engine writes `low == high` at all three construction sites), collapses the spread to `low`, and clears the stored reasoning rather than attributing the removed model's explanation to the live engine. The stored *decision and weight* are left alone — they're what the old engine prescribed, and recomputing every exercise at workout start would put N extra queries on the critical path for something that self-heals after one logged session.

### Hypertrophy — strict double progression (in order)

Reference = the whole set (uses `minReps`, the *minimum* reps across working sets, and `workingWeight` = median). Range 10–15 (narrowed by `repCap`).

1. **`weeksSinceDeload >= 7`** (allowDeload) → `.deload` at 90% of working weight.
2. **2+ consecutive sessions with >10% weight drop** (allowDeload) → `.deload` at 90%.
3. **<2 sessions** → `.maintain` (baseline).
4. **Single off-day** — `workingWeight < 90%` of recent best **AND** sub-par (`minReps < bottom` OR hardest RPE `>= targetRPE + 1`) → `.maintain` at proven working weight. A lighter session with solid reps at reasonable effort is *not* an off-day; it falls through to normal progression from the actual weight (so a clean high-rep session at a lower load isn't yanked back up to an old best).
5. **`minReps >= top`** (every set hit the top of the range, overshoot included) → **`.increaseWeight`** by one increment, target reps = `bottom` (reset).
6. **`minReps < bottom`** (missed the floor) → `.maintain`, hold and rebuild, target reps = `bottom`.
7. **RPE early-bump:** hardest set's RPE `<= targetRPE − 3` (**3+ RIR**) → **`.increaseWeight`** one increment, reset to `bottom`. Deliberately stricter than strength's 2-RIR bar — hypertrophy banks reps at a load unless there's a clear surplus. Only fires when RPE is logged; absent RPE → pure strict double progression.
8. **else** (in range, not all at top) → **`.increaseReps`**, target reps = `min(minReps + 1, top)`.

### Strength — top-set double progression (in order)

Reference = the **top set** (heaviest working set), since ramped sets have different weights. e1RM *is* valid at 3–5 reps, so it sizes the weight jump. Range 3–5.

1–3. Same deload/baseline nets as hypertrophy (deload weight is e1RM-derived: `currentE1RM × 0.90 × pctOfE1RM(bottom)`).
4. **Single off-day** — `topSetWeight < 90%` of recent best **AND** sub-par (`topSetReps < bottom` OR top-set RPE `>= targetRPE + 1`) → `.maintain` at proven top-set weight; otherwise falls through to normal progression from the actual weight.
5. **`topSetReps >= top`** (top set hit 5) → **`.increaseWeight`** via `increaseWeightTarget` (e1RM-sized, floored one increment above the top set so a 5→3 reset jumps more than one increment), reset to `bottom`.
6. **`topSetReps < bottom`** → `.maintain`, rebuild.
7. **RPE early-bump:** top set's RPE `<= targetRPE − 2` (**2+ RIR**) → **`.increaseWeight`**.
8. **else** → **`.increaseReps`** on the top set: `min(topSetReps + 1, top)`.

### Strength, straight sets — linear progression with rep rebuild (in order)

`setScheme == .straight`. Reference = the whole set like hypertrophy (`minReps`, median `workingWeight`), because every set shares one weight. Range 3–5. Preamble 1–4 identical to hypertrophy (deload weight is `workingWeight × 0.90`, not e1RM-derived). Then:

5. **`minReps >= top`** → **`.increaseWeight`** by **one increment**, target reps **stay at `top`**.
6. **`minReps < bottom`** → `.maintain`, target reps = `bottom`.
7. **RPE early-bump:** hardest set `<= targetRPE − 2` → `.increaseWeight` one increment, reps at `top`.
8. **else** → `.increaseReps`, `min(minReps + 1, top)` — reads as "repeat this weight until you get every rep".

Two deliberate departures from ramped strength, both because five straight sets at a new load is a much larger step than one top set: the bump is one increment rather than e1RM-sized, and reps don't reset to the bottom (a 5×5 dropping to 5×3 for a 2% load change wastes two sessions). This is what makes "add weight every session you get all your reps" programs (Starting Strength, StrongLifts, Reddit PPL) honest in the engine.

`calculateTarget` takes `allowDeload: Bool = true`. When `false`, both deload nets are suppressed and flow into the normal state machine (a declining lifter gets `.maintain`/`.increaseReps` instead of a deload). This backs the "Keep Progressing" choice on the deload prompt (see below). Weight always advances by exactly one increment (hypertrophy) or an e1RM-sized-but-floored jump (strength) — never proportional to overshoot; beating the top of the range just earns the bump sooner.

### Deload is a choice, not silent (performance deloads)

Performance-based deloads (`.deload` / `.deloadVolume`) are computed at the *end* of the triggering session and stored in `progression_log`, but they are **not applied silently**. At the start of the next session, `ActiveWorkoutViewModel.startWorkout` scans the loaded targets; if any is a deload it sets `pendingDeload` and `ActiveWorkoutView.performanceDeloadBanner` prompts the user (whole-session, two required buttons, no dismiss):
- **Take Deload** (`takeDeload()`) → keep the loaded ~90% targets.
- **Keep Progressing** (`keepProgressing()`) → re-fetch each flagged exercise's last 3 sessions, recompute with `allowDeload: false`, and rebuild the not-yet-completed pre-filled sets + their GOAL snapshots.

Stateless by design: the decision is recomputed from actual sets every completion, so a still-declining user is re-prompted next session (no remembered choice). This is separate from the **time-based** proactive deload (`shouldSuggestDeload` → `deloadSuggestionBanner`, opt-in); the time-based banner is suppressed when a `pendingDeload` is already showing so the user never sees two deload prompts at once. Note: `weeksSinceDeload` is not passed at the completion call site, so the engine's "7+ weeks → force deload" ceiling is currently dead in this path — the 7-week case is handled entirely by the time-based suggestion.

### Coming back after time off (`TimeAway`, `PendingReturn`)

At `startWorkout`, if this workout day hasn't been trained for its usual rhythm (median gap between its recent sessions, clamped 2–14 days, default 7) **plus a week**, `ActiveWorkoutView.returnBanner` asks: **Ease back in** (`easeBackIn()`) or **Continue as planned** (`continueAsPlanned()`). Weekly days ask after 14 days, twice-a-week days after ~10. A backdated session older than the last one never asks. Session dates come from `WorkoutDayContext.recentSessionDates` (optional, so older caches decode) and are each session's `started_at` — the workout's date. (`completed_at` was wrong for backdated workouts until Dec 2026: the first set reset `startTime` for the elapsed timer and the completion used it. The workout's date now lives apart in `workoutDate`, also in the crash snapshot.)

- **Ease back in:** every lift gets a lighter session.
  - 5/3/1 lifts in their 3s or 5/3/1 week restart at the 5s week (in-memory `waveIndex = 0`; the journal row then names the 3s week next, and the deload-week verdict reads only the last three rows, so a restarted cycle grades itself).
  - 5/3/1 lifts already in their 5s week run at 90% of the TM for this session only (`WaveContext.sessionLoadFactor`, carried in the crash snapshot; prescriptions, warm-ups and "% of TM" labels read `prescribingMax`). The deload week is left alone.
  - Every other weighted engine lift drops each working set to 90% (`returnLoadFactor`), rounded down to the load grid, **and its GOAL snapshot moves with it**, so meeting the eased weight is a hit.
  - After `trainingMaxCutDays` (28) away, the prompt also shows **Lower training max 10%** (on by default). Taking it saves every 5/3/1 TM on the day × 0.9 as a `.reset` row, so the whole next cycle runs lighter; those lifts then skip the session-only 90% (no 19% double cut).
  - Nothing else persists; the engine judges what was actually lifted.
- It's stateless like the deload prompt, worked out from dates at every start. It takes precedence: a pending performance deload waits behind it (kept as the lighter option on Ease back in, offered next on Continue), and the proactive time-based deload suggestion is skipped after time off.
- Per-set feedback and the summary grade use each set's own GOAL snapshot, not a target re-derived from `progressionTarget` — otherwise a wave session, an eased-back return or an applied deload is graded against numbers the lifter was never given.
- **Restart the cycle on every day** (Dec 2026): when other days of the program run 5/3/1 too, the prompt also offers this (on by default), along with the 10% TM cut whatever the time away. Choosing it runs `restartCycleEverywhere`: a program-wide `CycleRestart` (below), today's 5/3/1 lifts rebuilt at the 5s week from the chosen TM, other lifts eased to 90% as usual. Not offered after crash recovery (the VM has no template then).
- Not done yet: lowering a 5/3/1 training max by hand, and a "too heavy today" adjustment in the logger.

### Cycle restart (`CycleRestart`, `CycleRestartService`, `CycleRestartSheet`)

Restart a program's 5/3/1 cycle on **every day at once**: each wave lift's next session, whichever day it's on, runs the 5s week, optionally from a TM lowered 10% (`.reset` rows). Offered where the decision is made, not on the program screen (which is for editing structure):

- **Start sheet** (`StartWorkoutSheet`): each 5/3/1 day carries its week ("Week 3 of 4 · 5/3/1", `CycleRestartService.weeks` → `CycleRestart.weekByDay`, offline copy as fallback), and each 5/3/1 program has a "Restart cycle" action. Days drift out of step (one at week 3, another at week 1), which is what a program-wide restart fixes.
- **Welcome-back prompt**, after time off (above).
- **Workout menu** (⋯, above Abandon; `cycleRestartTemplate`, nil after crash recovery). Today's 5/3/1 lifts split: untouched ones switch to the 5s week now; ones with sets logged keep them and carry `WaveContext.restartTrainingMax`, so `WorkoutFinalizer.recordWaveSession` writes the restart row ("5s week next", from that TM) instead of advancing the wave or running a cycle-end verdict. Without that, the session's own row — written after the restart — would put the day back mid-cycle, and a deload week would cut the TM twice. Abandoning still leaves the restart in place (its rows were queued when chosen). A welcome-back prompt still showing loses its 5/3/1 options.

`CycleRestartSheet` (one sheet for all of these, and "Choose which lifts to lower" in the welcome-back prompt): **every 5/3/1 lift always restarts** (or the days drift out of step again); **which lifts drop 10% is picked** — all, a whole day, or single lifts, as nested checkboxes, all on by default. A 5/3/1 lift's pick lowers its TM (keyed by exercise, `CycleRestart.trainingMaxKey`, one TM however many days); any other lift's pick lowers its next target on that day (keyed by day + exercise, `targetKey`), rounded down onto the load grid. Bodyweight lifts and lifts with no target yet are listed but can't be picked. "Review changes" opens a **confirmation screen** listing every change, with "Restart cycle" / "Go back"; nothing is queued before it. From inside a workout it also says which of today's lifts switch now and which restart at the finish.

- **A lowered non-5/3/1 target** is a journal row with `decision = maintain` and the exact reasoning `CycleRestart.easeReasoning` — that string is the marker (`isEase`): the time-off prompt skips such a lift (no second 10%), and the lift story shows it as part of the restart, not as a decision on the session before it. The engine then progresses from what's actually lifted.
- In a workout, lowered lifts on today's day drop 10% in place on the sets not yet logged, and no row is queued for today's day (`drafts(skippingTargetsOn:)`) — the finished workout writes its own.

- **Stored as journal rows, no schema change:** one `progression_log` row per (wave lift, day), `decision = wave`, `mesocycle_week = 0`, the 5s week's top set as target. A completed session never writes that pair (a finished 5s/3s/5-3-1 week names the next wave; a finished deload writes a verdict), so `CycleRestart.isRestart` identifies it, and older clients read it as "5s week next", which is right. The cycle-end verdict only reads rows naming weeks 1–3, so a restart row never counts as an AMRAP.
- **Queued through `SyncOutbox`** (`.insertProgressionRow`, insert-or-ignore on a client id, dated when chosen), TMs before rows. Works offline, and lands after any workout still syncing. Each day's offline copy is patched to match, and `startWorkout` waits up to 5s for a queued restart before reading the server, so the next start can't prescribe and cache the old wave.
- **No double cut:** `WaveContext.restartedCycle` (latest row is a restart) keeps the time-off prompt from restarting or easing those lifts again.
- Lifts without a TM are skipped (they start at the 5s week once one is set). Engine lifts, including BBB's 5×10, are untouched.
- The lift story shows a restart as its own event ("Cycle restarted · next: 5s week · 160 × 5+") with its TM change beside it, never as a decision attached to the session before it; one event per date, since a mid-workout restart writes its day's row twice (when chosen, and at the finish).
- Only 5/3/1 exists as a cycle rule today; a future cycle program would add its own restart to `CycleRestart.plan`.

### Program rules: 5/3/1 (`WaveProgression`, `ProgressionRule.wave531`)

The engine is *reactive* (reads the last sessions, decides); 5/3/1 is *scheduled* (TM + wave index determine everything, performance matters only at the cycle boundary). So a wave lift bypasses `calculateTarget` entirely. The seam is an enum switch on `progressionRule` at the four VM sites — `startWorkout`, `completeWorkout`, `hydrateRecoveredContext`, `substituteExercise` — not a protocol; with two rules a union context struct would be mostly optionals.

- **Prescribe** (`startWorkout`): `WaveProgression.prescribe(trainingMax:waveIndex:equipment:)` → three `SetEntry`s with GOAL snapshots. Everything downstream (ring, ledger, adherence, Live Activity, autosave, offline queue) sees ordinary sets. `WaveContext` (TM, wave index, pending review) lives on `ExerciseLogEntry` and in the crash snapshot. RPE is **not** prescribed (5/3/1 doesn't use it). Warm-ups (40/50/60%) go in the COACH card as numbers — never prefilled (hard constraint #1).
- **Record** (`completeWorkout` → `recordWaveSession`): writes a `.wave` journal row carrying the *next* wave's top set, `programWeek = next index`, and this session's + set in `previous_weight/previous_reps`. When the **deload wave** completes, the cycle's three + sets are read back from those rows and `WaveProgression.cycleVerdict` runs; a new `training_maxes` row is written and the journal row carries the verdict (`.increaseWeight` / `.maintain` / `.deload`).
- **Cycle-end verdict** (the one place the engine adds to the book, using the AMRAP e1RM — valid at 1–5 reps, exactly where the engine trusts it): any + set below its minimum → **reset** TM × 0.90, silent (book rule, no override); best e1RM `< TM` → **hold**; best e1RM `> TM ÷ 0.85` (≈12+ on the 5s day) → **recalibrate** to 90% of e1RM; otherwise the standard **bump**, +10 for squat/deadlift (`WaveProgression.cycleBump`: lower-body muscle group *or* "deadlift" in the name, since the library files deadlift under `back`), +5 otherwise. Verdicts are **applied at completion**; the two that depart from the book (`hold`, `recalibrated`) are offered back at the next start with the book's alternative (`trainingMaxReviewBanner`, same shape as Take Deload / Keep Progressing). Detection is stateless: latest TM row `source.deviatesFromBook` and the latest journal row is still the cycle-end row (a completed session writes a `.wave` row after it).
- **Opts out of the reactive nets.** A wave lift is excluded from the performance-deload prompt (its `.deload` is a programmed reset), from the proactive time-based deload apply, and from `keepProgressing`. Nothing autoregulates mid-cycle — the wave is the program.
- **Substitution** drops the slot to `autoregulated` for the session (the wave belongs to the lift; a stand-in has no TM).
- **Logger cues, all string-level:** the + set's ring label reads `SET 3 OF 3 · MAX REPS`, its reps note `5 is the minimum — log what you get`, and the Log button `Log 185 × 5+` until the reps are touched — without them a new lifter logs the minimum and the cycle-end verdict reads "hold" forever. The deload wave carries a one-line "light on purpose" note. Wave lifts' ledger verdicts compare to the *prescription* (HIT / ▲ +n / ▼ MISS), not to the same position last session, and their "Last" lines are hidden — last session was a different wave.
- **BBB seed:** a *hypertrophy* lift with no history on the day but a TM on record prefills every set at 50% of that TM × 10 (`startWorkout`, `bbbSeed`), then ordinary double progression carries it up. When the opposite lift's own day hasn't happened yet (press day carries bench), a **barbell** hypertrophy lift on a day that has a wave lift falls back to an *estimated* TM (best e1RM × 0.9) — scoped that narrowly because 45% of 1RM is far too light as a general first-session default for a 10–15 rep accessory. The catalog's BBB is the **opposite-lift** variant because history and targets are keyed by `(exercise, day)` — the same lift twice on one day would share one prescription (a latent bug for any duplicate exercise on a day, not just BBB).

### Per-set target computation

`ActiveWorkoutViewModel.perSetTarget(decision:previousSet:trainingMode:setScheme:setPosition:totalSets:equipment:)` maps the prescribed `(targetWeight, single targetReps, RPE)` to *each* set:

- **Hypertrophy:** every working set gets `targetWeight × targetRepsLow` (the single session rep goal — same number on every set). RPE = `base + 0.5 × setIndex` (climbs with fatigue).
- **Strength, straight:** same as hypertrophy — one weight, one rep goal, climbing RPE.
- **Strength, ramped:** weight ramps from `targetWeight × startPct` (startPct depends on totalSets) up to full targetWeight on the top set; reps stay at `targetRepsLow`; RPE ramps linearly from 6.0 to `targetRPE + mesocycleOffset`.
- Weight is rounded down to the equipment increment via `ProgressionService.weightIncrement(for:)` and `roundToIncrement`.
- Bodyweight exercises (`calculateBodyweightTarget`) skip e1RM entirely; rep-only single-target double progression. A below-floor session (`minReps < bottom`) holds at current reps (can't shed load); a rep drop reduces reps (`.deloadVolume`); hitting the top on every set suggests adding external weight (`.increaseWeight`, reset to bottom).

### Mesocycle RPE offset

`ProgressionService.mesocycleRPEOffset(weeksSinceDeload:)`:
- Weeks 0–2: offset 0 (base effort)
- Weeks 3–4: offset +0.5 (push harder)
- Weeks 5–6: offset +1.0 (peak intensity)
- Weeks 7+: should deload

Effective target RPE caps at 9.5 (`ProgressionTarget.effectiveTargetRPE`).

### PR detection

- **Inline** (during the workout): runs in `ActiveWorkoutViewModel.completeSet`. Detects weight PRs (heaviest ever) and rep PRs (most reps at this exact weight). Triggers `prCelebration` modal + heavy haptic. Compares against `PRBaseline` (`ProgressionService.fetchPRBaseline`, derived from `workout_sets` in completed sessions): the heaviest mark plus a best-reps mark **per distinct weight**. Loaded at `startWorkout`, on recovery, and on exercise substitution; advanced in place as sets complete, and a weight PR also seeds the rep mark at that weight so the next set at the same weight is judged against it. A rep PR requires an existing mark at that weight — lifting a lighter weight for the first time is not a record over anything.
- **Session-end**: `ProgressionService.detectPRs()` runs post-completion against DB. Inserts into `personal_records` table. Note `personal_records.reps` means most reps at *any* weight (one row per type — it cannot hold per-weight bests), which is what the Rep Sheet and summary render. It is a different quantity from the inline rep PR and is not used for it.

---

## Live Activity / Dynamic Island

Recently shipped (v1.4). The Lock Screen and Dynamic Island let users log sets without unlocking, via interactive `LiveActivityIntent` buttons.

### Architecture

```
Lock Screen / Dynamic Island         (rendered by repIQActivity widget extension)
   │  Button(intent: LogSetIntent())                ← tap stepper [−][+] or LOG SET
   ▼
LiveActivityIntent.perform()         (runs in main app process)
   │  WorkoutIntentBridge.shared.logSet() / .adjustSet(field:direction:)
   ▼
WorkoutIntentBridge                  (file: repIQ/Intents/WorkoutIntentBridge.swift)
   │  closures registered by ActiveWorkoutViewModel
   ▼
ActiveWorkoutViewModel.handleLogSetFromIntent / handleAdjustSetFromIntent
   │  mutates the upcoming SetEntry, calls existing completeSet
   ▼
LiveActivityService.update(buildContentState())  → push to Lock Screen
```

### Why the bridge?

Intent files (`LogSetIntent.swift`, `AdjustSetIntent.swift`, `SkipRestIntent.swift`, `WorkoutIntentBridge.swift`) are in **both** target memberships. They reference each other, but they cannot reference main-app types like `WorkoutCoordinator` directly — those aren't in the widget target. The bridge is the indirection layer:

- Main app registers handlers on `WorkoutIntentBridge.shared` when a workout starts (`ActiveWorkoutViewModel.registerIntentHandlers`, called from `startLiveActivity`).
- Handlers cleared in `completeWorkout` / `abandonWorkout` via `unregisterIntentHandlers`.
- If intent fires and no handlers are registered (app killed, no active workout) → throws `WorkoutIntentError.noActiveWorkout` with user-facing message "Open repIQ to continue your workout."

### Orphan cleanup

iOS keeps Live Activities visible after the app process dies, but the in-memory `LiveActivityService.activity` reference is lost. On next launch we'd request a *new* activity that stacks on top of the orphan, producing visually corrupted renders.

`LiveActivityService.cleanupOrphans()` is called from `RootView.task` at app launch and again from `start()` before requesting any new activity. It enumerates `Activity<WorkoutActivityAttributes>.activities` and ends every one. Required, do not remove.

### Lock Screen layout constraints

- iOS enforces ~135pt content height cap. Exceed it and content clips at the top *and* bottom.
- Layout is a 3-column horizontal stepper block (Weight / Reps / RPE), each column with label + value + `[−][+]`. Vertical 3-row stacking does not fit.
- `Text(timerInterval:)` in a busy HStack is dangerous — even with `.fixedSize()` it can starve sibling views and silently kill layout for the rest of the activity. Use a manually-formatted elapsed string instead, or place `Text(timerInterval:)` in a region with explicit `.frame(width:)` and no flex siblings.
- `Button(intent: AdjustSetIntent(field:direction:))` works inside Live Activity Lock Screen; iOS 17+ only.

### ContentState (`repIQ/Models/WorkoutActivityAttributes.swift`)

The state pushed to the activity. Fields:
- `currentExerciseName`, `setProgress` (display strings)
- `pendingWeight`, `pendingReps`, `pendingRPE` (live values, mutated by stepper)
- `goalWeight`, `goalReps`, `goalRPE` (frozen target snapshots, for the "GOAL" line)
- `previousSet` (`weight, reps, rpe`) (last session's set at the same set number, for the "LAST" line)
- `weightStep`, `weightUnit`
- `currentExerciseIndex`, `currentSetIndex` (passed back to intents)
- `restEndDate`, `isRestActive`, `setKind`

`buildContentState()` lives on `ActiveWorkoutViewModel` and is the single source — both `startLiveActivity` and `pushActivityUpdate` call it.

---

## Top-level screens

### Home (`repIQ/Views/Dashboard/DashboardView.swift`)

- **Welcome card** — first-time users only (`@AppStorage("hasSeenWelcomeCard")`).
- **Rep Sheet banner** — appears 1st–14th of each month if prior month's Rep Sheet is ready & unviewed (`RepSheetBannerCard` → pushes `RepSheetView`).
- **Progression ring** (`ProgressionHeroCard(style: .ring)`) — same verdict the Progress tab leads with, above the CTA so "am I progressing?" is answered before "train now". Hidden while `verdict.isBaseline`. `DashboardViewModel` fetches it with the same `fetchProgressionRate` call, scoped to the same last-trained template, so the two screens cannot disagree. Sized deliberately: a larger ring pushed Start Workout behind the tab bar.
- **Quick Start** — hero CTA. Triggers template picker → `WorkoutDayPickerView` → `coordinator.startWorkout(template:day:date:)`.
- **My Templates** — list of user templates. Tap → `WorkoutDayPickerView`.
- **Workout History** — link to `WorkoutHistoryView`.
- **Activity** — week strip (binary trained/didn't) or month calendar.
- **Goals** — up to 3 active goals with progress bars; link to `GoalSettingView`.

(The old "Social Pulse" card was removed.)

### Progress (`repIQ/Views/Progress/ProgressTabView.swift`)

Rebuilt Dec 2026 as a **coach's report** on one program over one period. It answers three questions: am I getting stronger and how fast, what should I do next, how am I doing overall. Built by `ProgressReportService` into `ProgressReport` / `LiftReport` / `Insight` (`repIQ/Models/ProgressReport.swift`), driven by `ProgressReportViewModel`. Every sentence comes from a fixed rule over logged sets, the engine journal and training maxes. Top to bottom:

- **Program and period.** The tab describes one template: the last trained, unless the user picked another this session (a `Menu`, shown only when more than one template has sessions in the last year). The period is **4 weeks / 3 months / 1 year** (`RQSegmented`). Unplanned sessions and deleted templates aren't in any program, so they don't appear.
- **Verdict:** "Strength +4% in 4 weeks." plus "N of M lifts are moving up; Bench has stalled" (or "Pull is overdue"). A 5/3/1-only program mid-cycle reads **"On schedule."** — its training max only moves at cycle end, and "flat" would read as stalling.
- **Do this next** — up to three `Insight` cards from `InsightRules`, problems first:
  - **stalled:** the same target 3+ sessions running
  - **missed day:** a day 10–60 days untrained while others moved on; past 60 it has left the rotation and isn't nagged about
  - **paused:** nothing in 14+ days
  - **slowing:** this period's e1RM gain under half the previous period's, which was ≥ 2%
  - **goal behind / on track:** weight goals projected at the current pace
  - **5/3/1 deload next**
  - **easier at the same weight:** logged RPE down 1+
  - **ready to move up**
  - **PRs**
  
  Actions only navigate: open the lift, or **Start <day>** (`coordinator.startWorkout`, or `expand()` if a workout is already running). Advice such as a lighter week is text only.
- **Three numbers** (`RQStatStrip`): sessions done vs planned (days in the program × weeks since the period or first session started), PRs from `personal_records` (weight / e1RM, one per lift per session), and strength %.
- **Lifts**, grouped by day in template order. A day heading is hidden when the day has a single lift, because it would only repeat the lift's name.
  - Each row shows a status tag (Moving up / Holding / Stalled / Eased back / Week n of 4 / New / Not lately / Not started) and what changed in its own terms: `160 × 10 → 155 × 15 · +9%`, `10 → 12 reps at 150`, or `Training max 130 → 135`, then "raised N days ago".
  - Lifts untrained in the period collapse into "N more lifts".
  - A row opens `LiftDetailView`, which shows:
    - the next target with the engine's reasoning (5/3/1: the wave and its top set `125 × 1+`, plus the TM)
    - a Swift Charts line (estimated max by default, with toggles for weight and reps; a 5/3/1 TM is drawn as steps, only once it has moved)
    - the last six sessions as numbers with hit/graded
    - heaviest set, estimated max and targets hit
- **Rep Sheet** banner while unread, otherwise a link.

**Strength % is one measure everywhere.** For an engine lift it is the change in best e1RM (sets of 12 reps or fewer) from the period's first session to its last. For a 5/3/1 lift it is the product of the TM moves in the period. The tab's number is the mean across lifts with data. A row's Moving up / Holding status comes from the same number (≥ +1%), and the drill-in chart defaults to it. Before this, a row read "160 → 155 lb, Holding" under a +9% headline: the lifter had dropped five pounds for five more reps. **A 5/3/1 `reset` TM row is not counted.** It is the program restarting lighter on purpose (a missed + set, or time off); a 5/3/1 lift whose only TM move is a reset reads as on schedule, not as lost strength.

**Reloads** happen:
- on `Notification.Name.workoutDataChanged` (posted by `SyncOutbox` when a finalization lands; Home and History listen too)
- whenever the tab comes back on screen (`\.rqTabIsActive`)
- on a period or program change

Loads are generation-guarded, and a failed fetch keeps the last report on screen rather than blanking it. Sets are fetched in 1,000-row pages (the PostgREST cap), covering the period and the one before it, which is what "slowing" needs.

**Removed in this rebuild:**
- adherence as the headline (`TargetsHeroCard`, `TargetFocusCard`, `TargetsOverviewViewModel`)
- the lift list with sparklines and the separate trend card (`LiftListSection`, `LiftProgressService`, `StrengthChartCard`)
- the adherence drill-in (`ExerciseTargetView`): prescribed vs achieved, where you miss

Targets hit is now one figure on the lift screen. `TargetAdherenceService` and `AnalyticsService.fetchProgressionRate` remain: the Home ring still uses the latter. Long-range history lives in the monthly Rep Sheet.

### History (`repIQ/Views/History/WorkoutHistoryView.swift`)

- **Month grid** of trained days, then a **Your lifts** link, then sessions grouped This week / Last week / Earlier. A workout's date is its `started_at` everywhere (History, Home, Progress, the time-off prompt); editing a past workout's date moves `started_at` and `completed_at` together (`WorkoutService.moveSession`). Week columns follow the locale's first weekday.
- **Waiting to sync:** workouts whose completion is still queued in `SyncOutbox` show from their finalization snapshot, so a workout finished offline doesn't look lost.
- **Your lifts** (`LiftIndexView`): every lift logged, most recent first, searchable.
- **Lift story** (`LiftStoryView`, built by the pure `LiftStory.build` from `LiftStoryData`): one lift across every program and day, as a month-grouped timeline. Also opened from an exercise name in workout detail and from the Progress lift screen. Each session shows its sets, targets hit, a record tag and **what it changed for next time and why** (the `progression_log` row it produced). Rules worth knowing before changing it:
  - Each journal row carries `progression_log.session_id` (Dec 2026, `20261202_progression_log_session.sql`, written by `WorkoutFinalizer` via `saveTarget(sessionId:)`). Rows from before it are NULL and are matched by time: the latest session on their day **created** before them (creation, not workout date, so backdated workouts match). An inferred match never takes a session that has a stored row.
  - Records follow the inline-PR rules exactly: heaviest weight ever, or more reps at a weight than ever before at that same weight (needs an earlier mark there, so a lighter BBB day isn't a record). Not e1RM, which ranks 155 × 13 above 155 × 15 across rep ranges.
  - The first-to-latest estimated max headline only shows within one day; across days (a 5/3/1 top set vs its BBB 5×10) the ends aren't comparable.
  - A performance deload reads "Suggested easing back" — it's offered, not applied.
  - Training max rows sit beside the session they belong to (set in the logger: just before it; cycle verdicts: just after), and only under that day's filter.
  - Gaps of 21+ days show as time away.
- **`workout_sets.is_pr`** is set at finalization (`WorkoutService.markPRSets`) from each set's *final* in-workout PR badge — a later set can take the badge over, so it isn't known when the set is inserted. The badge rides in the crash snapshot (`SavedSetState.prKind`). Sets logged before Dec 2026 were never flagged and weren't backfilled.

### Profile (`repIQ/Views/Profile/ProfileView.swift`)

Avatar / username / gym info, then Settings (weight unit, rest timer, body & health, notifications, privacy, gym, account) and Sign Out. (The "My Stats" league/IQ/streak card was removed.) Notification settings offer workout reminders + monthly-wrapped reminders (the streak-protection reminder was removed).

### Templates (`repIQ/Views/Templates/`)

`TemplateListView` → `TemplateDetailView` → `TemplateEditorView` (name + days) → `WorkoutDayEditorView` (exercises + training mode + set scheme (strength only) + targetSets + repCap + supersetGroup) → `ExercisePickerView`. Pre-built programs in `ProgramBrowserView` → `ProgramDetailView` (one-tap create-template).

**Programs are a template generator, nothing more.** `ProgramCatalog` (`repIQ/Data/Programs/`) holds hard-coded `ProgramDefinition`s; `ProgramBrowserViewModel.materializeProgram` resolves exercise names to ids and writes ordinary `templates` / `workout_days` / `workout_day_exercises` rows (mode, set scheme, sets, rep cap, rest override, notes). After that a program template is indistinguishable from a custom one — same editor, same engine, same logger. `templates.source_program` is written and never read. The catalog holds only programs the app runs honestly: six hypertrophy splits, Starting Strength / StrongLifts / GZCL, **Wendler's 5/3/1 and 5/3/1 BBB** (on `progressionRule: .wave531` — see "Program rules"), and PHUL / PHAT / Reddit PPL (14 total). The novice programs and every power-day lift use `setScheme: .straight`; GZCL T1 is straight triples via `repCap: 3`, T2 is hypertrophy capped at 10. **nSuns, Texas Method and Conjugate remain cut** (Sep 2026) — their identity is a multi-set percentage ladder, a cross-day dependency, or max-effort/speed work, none of which exists here, and a brand-name program that quietly does something else is a trust break. (5/3/1 was cut in the same pass and restored once it had its own rule.) The editor exposes `Progression: Autoregulated | 5/3/1` on strength lifts, so a custom template can run a wave on any lift; 5/3/1 hides scheme, set count and rep cap. Program `notes` are shown as a NOTE line in the logger, so they must describe what the engine will actually do, not what the source program prescribes.

(The template "Share with friends" toggle and shared-template cloning were removed with the social layer. The `templates.is_shared` column and its RLS remain in the DB, unused.)

### Rep Sheet (`repIQ/Views/Social/RepSheetView.swift` + `Wrapped/`)

Standalone monthly recap. `RepSheetView` self-fetches the current user id (via `supabase.auth.session`), drives `DigestService.generateRepSheet` (idempotent per month), then hands off to `RepSheetDeckView` — a swipeable card deck that renders the pre-selected, pre-ordered cards in `RepSheet.content.order` (decoded from `monthly_wrapped.data`). `MonthlyReportView` / `MonthlyComparisonView` remain as the "View full report" breakdown + share card, reached from the deck's final coaching card. Legacy rows with no `data` payload fall back to a minimal cover→style→coaching deck via `RepSheetContent.fallback`. Card selection, gates, and the notability ranking all live in `DigestService` (data layer); `RepSheetDeckView` is pure rendering. Lives under `Views/Social/` for historical reasons — no social plumbing.

---

## Workout flow (end to end)

1. User taps **Start Workout** on Dashboard → template picker sheet → `WorkoutDayPickerView`.
2. User picks day + date → `coordinator.startWorkout(template:day:date:)`.
3. `WorkoutCoordinator` creates `ActiveWorkoutViewModel`, sets `presentation = .expanded`.
4. `MainTabView.fullScreenCover` shows `ActiveWorkoutView`.
5. `.task { await viewModel.startWorkout(template:day:date:) }` runs. This:
   - Creates session in Supabase (`workout_sessions`).
   - Fetches previous-session sets per exercise (scoped by `workoutDayId`).
   - Fetches latest progression targets per exercise.
   - Builds `ExerciseLogEntry`s with pre-computed `SetEntry`s via `perSetTarget`.
   - Starts elapsed timer + auto-save + Live Activity.
   - Surfaces the performance-deload prompt if any loaded target is a deload (see "Deload is a choice"); otherwise checks the time-based proactive deload suggestion.
6. User logs sets via `SetLoggerView` — the hero-ring logger, one exercise per screen (reworked Dec 2026 to cut taps per set):
   - A pinned **hero ring** (one arc segment per working set; warmups never earn a segment) shows the live set's weight × reps — **the only place the values appear**; tap them to type. Between sets the ring is the rest countdown.
   - The prescription is **prefilled into the pending set**. The **bottom dock is pinned** below the scroll (never moves): Log button stating what it commits (`Log 150 × 12 @8`); once an exercise is done it becomes **"Next: <exercise>"** with "3 sets · 95 lb × 13 to start", and on the last exercise **"Finish workout"**. The "prefilled from your target" hint shows for the first 3 logs only (`@AppStorage setLoggerHintShownCount`).
   - Below the ring: one **adjust card** (coarse/fine weight steppers around the plate bar for barbell/smith, reps steppers + on-target note), the Target/Last/Rest strip, then the ledger. Steppers are `RepeatStepButton`s: tap steps once, holding repeats and speeds up.
   - **RPE is asked after logging, not before:** a working set logged without an RPE sets `pendingRating`, shown as "How hard was that set?" with five large chips (6–10, with reps-left hints, `RPEChips`). `rateLoggedSet` sets it, re-runs `SetFeedbackEngine` (`refreshFeedback`), re-sizes a running rest with `smartRestSeconds`, and queues `.updateSet`. Still **never prefilled**; skipping leaves it nil. The engine reads RPE from the finish snapshot, so a later rating counts.
   - **Undo banner** above the Log button for 6 s after each log (`lastLogged`, `undoLastLog`): the set becomes live again and its rest is cancelled.
   - **Tapping a logged set edits it** (`LoggedSetEditSheet`: weight, reps, RPE, Remove behind a confirmation) — it used to un-log on a single tap. `editLoggedSet` keeps the GOAL snapshot and queues `.updateSet(SetUpdateDraft)` (outbox, plain update, behind the insert). Removing a set clears its rating prompt / undo banner.
   - **Typing a value** opens `NumberPadSheet` (replaced alert text fields): large readout, live plates for a barbell (space always reserved so the keypad never moves mid-entry), quick picks (last set, last time, empty bar / target), keypad; the first key replaces the starting value.
   - **Starting points the lifter taps** (never applied on their own): a live warm-up with no weight shows "Use 95" (or "Use 85 × 5" for a 5/3/1 ramp step) from the coach's ramp; a working set with no prescription shows "Bar 45" and "Last used 135" (`fetchLastWorkingWeight`, any day). This keeps warm-ups user-driven (hard constraint #1) while sparing the climb from 0.
   - Logging → `viewModel.completeSet` → `SyncOutbox`, inline PR detection → `prCelebration`, superset-aware rest, `SetFeedbackEngine` coaching as a COACH card during rest.
   - **Rest uses the exercise's own rest** (`ExerciseLogEntry.restSeconds`, the template's override or default) — what the Rest figure shows. It used to run the global default whatever the card said. The rest timer is **on by default** and the on/off choice persists (`UserDefaults "restTimerEnabled"`); toggled from the ⋯ menu (the clock pill is gone).
   - **⋯ menu:** Swap <exercise> (`ExerciseSubstitutionView` — it existed but nothing opened it), Add an exercise (`addExercise`: session-only, hypertrophy, 3 working sets, no prescription), Rest timer, Restart 5/3/1 cycle, Abandon.
   - Switching exercises no longer asks about unfinished sets (`navigateWithCheck` just navigates); the **Finish confirmation lists exercises with working sets not logged** (`unfinishedExercises`).
   - Superset members page between each other: the logger auto-advances to the partner after each log (gold "then → partner · No rest" strip), and rest runs only between rounds.
   - A first-session exercise has no prescription, so its rows start at 0 × 0; once one is logged, the next blank working row takes the same *pending* values (`carryForwardIfBlank`) — pending only, never the GOAL snapshot, so nothing is persisted as a target the set trivially meets. Warm-ups stay blank.
7. **Minimize:** chevron-down → `coordinator.minimize()` → `presentation = .minimized` → `fullScreenCover` dismisses → mini-bar shows above tab bar (`MainTabView.withMiniBar`). Tap mini-bar → `coordinator.expand()` → cover re-presents with state intact.
8. **Lock Screen / DI:** Live Activity steppers + LOG SET button do the same operation as in-app set completion (via `WorkoutIntentBridge`).
9. **Finish:** alert confirm → `viewModel.completeWorkout()`:
   - Cancels auto-save + clears `WorkoutAutoSave`.
   - Ends Live Activity, unregisters intent handlers.
   - Updates session in Supabase.
   - Refreshes the home-widget last-workout date (`WidgetService.updateAfterWorkoutCompletion`).
   - Detects new PRs → DB.
   - Evaluates active goals (`GoalService.evaluateActiveGoals`) and surfaces any just-completed.
   - Builds `WorkoutSummaryData` → presents `WorkoutSummaryView`.
   - (No IQ points, badges, feed items, streak update, or presence write — those were removed.)
10. **Abandon:** alert confirm → `viewModel.abandonWorkout()` → marks session abandoned, ends Live Activity, no rewards.

### Mini-bar / minimize-expand pattern

The `expandedBinding` in `MainTabView` is custom: its `set` calls `coordinator.minimize()` instead of letting the cover dismiss the VM. This is required because:

- `@State` on `MainTabView` doesn't reliably persist a mutation made from inside the `fullScreenCover` content closure (mutating `@State` during view body).
- The previous bug (fixed in v1.4): `activeWorkoutViewModel` lived as `@State` on `MainTabView`. After minimize, the state was nil and the mini-bar's `if let vm = activeWorkoutViewModel` guard failed silently. **Don't move VM ownership back to `@State`.** It lives on `WorkoutCoordinator`.

---

## Design system

`repIQ/Design/Theme.swift`, `Typography.swift` and `Glass.swift`. Always use these tokens and components — never raw hex, system fonts or ad-hoc card chrome in views. (Redesigned Dec 2026, replacing the monospaced "Tide"/sharp-card look, which read as generated UI.)

### Look

- **Screens** sit on `RQScreenBackground` (`.rqScreenBackground()`): repIQ blue (`backgroundTop` #0B2740) falling into near-black. The light is what gives the cards depth.
- **Cards are glass** (`.rqGlass(radius:highlighted:)`): white 4% fill, 1px white-7% edge, 18–24pt continuous corners. `highlighted: true` (accent tint + accent edge) for the one card that matters most on a screen — a PR, the up-next workout, the live set. `RQCard` and the old `.rqSheet` both render as glass now.
- **Glow only on accent elements** (`.rqGlow`): rings, the primary button, chart lines, trained-day cells. Nothing else glows.
- **Primary action**: `RQPrimaryButtonStyle` (`.buttonStyle(.rqPrimary)` / `.rqPrimaryCompact`) — `accentDeep → accentLight` gradient capsule with glow, `onAccent` text. One per screen. Secondary: `.rqOutline` (outlined capsule). `RQButton` follows the same styles.
- **Labels are sentence case.** No uppercase + letter-spaced labels and no monospaced text anywhere — both were the main "AI-generated" tells. (`rqLabel()` / `rqSheetLabel()` no longer uppercase.) The Rep Sheet deck (`Views/Social/Wrapped`) deliberately keeps its own spec-card look.
- **Navigation**: custom `RQTabBar` (Home, Progress, raised gradient "+", History, Settings) floating over a plain container in `MainTabView` (not a system `TabView`; tabs are kept alive once visited, so each keeps its navigation state). Screens inside a tab's `NavigationStack` ignore any SwiftUI inset applied outside the stack, so the bar's measured height reaches them as a bottom `contentMargins` for every scroll view and as `\.rqTabBarInset` for a screen that pins a button to the bottom (`ProgramDetailView`). A new screen with bottom-pinned content inside a tab must add `rqTabBarInset` below it. "+" opens `StartWorkoutSheet` (up-next day first, via `UpNext.pick`) or resumes a running workout. Screens that need a bespoke top bar (workout, summary, Home) hide the nav bar and draw a header — iOS 26 wraps toolbar items in its own glass capsules. Every other screen uses an **inline** nav title: iOS 26 ignores `UINavigationBarAppearance.largeTitleTextAttributes` from SwiftUI, so a large title renders in system bold instead of Outfit.

### Colors (`RQColors`)

- **Accent**: `accent` #00AAFF (flat — glows, marks), `accentDeep` #0A8BFF → `accentLight` #38C8FF (gradient), `accentInk` #7FD4FF (text on accent tints), `onAccent` #03121F (text on the gradient).
- **Backgrounds**: `backgroundTop`/`backgroundMid`/`background` (the screen gradient), `surfacePrimary`… for opaque surfaces (sheets), `tabBar`, `track` (unfilled ring/bar).
- **Glass**: `glassFill`, `glassStroke`, `glassDivider`.
- **Text**: `textPrimary` #EAF2F8, `textSecondary` #7F93A6, `textTertiary` #5D7083.
- **Progression state**: `stateAdvancing` (green), `stateHolding` (amber), `stateBacking` (red) — colour is information: green = moving up / beat last time, amber = holding, red = eased back. Semantic `success/warning/error` only for real confirmations and failures.

### Type (`RQTypography`, `RQFont`)

**Outfit** (SIL OFL, `Resources/Fonts`, registered in `Info.plist` `UIAppFonts`), four static weights generated from the variable font: Light, Regular, Medium, SemiBold. `RQFont.outfit(size, weight, relativeTo:)` scales with Dynamic Type. Display numerals (`poster`, `hero`, `targetWeight`, `figure*`) are **Light** — large thin digits read as premium. Use `.monospacedDigit()` only on values that tick (timers): Outfit's tabular "1" has a slab foot that reads as a typewriter face at display size. No `design: .monospaced` / `.rounded` system fonts anywhere outside the Rep Sheet deck. Titles are Medium, never bold.

### Components (`Glass.swift`)

`RQIconBadge` (tinted rounded-square icon leading a row), `RQCircleIcon` (round glass icon button), `RQTag` (small tinted capsule: "PR", "+ weight", "hold"), `RQBar` (thin progress bar), `RQStatStrip` (label-over-value columns split by hairlines — Target | Last | Rest, Time | Sets | Volume), `RQSegmented` (glass segmented control; the selected option on an accent tint — template editor's Mode / Progression / Sets). Training modes are not colour-coded containers any more: `RQColors.hypertrophy` / `.strength` are two tints in the blue family, used only for text.

**Widgets** (`repIQActivity`) can't load the app's font files, so they keep SF (native on the Lock Screen) and hand-copy the palette: navy activity tint, gradient "Log set" capsule, sentence-case labels. The home-screen widget's headline is working sets this week (it showed a streak nothing wrote any more).

### Components (`repIQ/Views/Components/`)

| Component | Use for |
|---|---|
| `RQCard` | Glass card container. `bordered: false` drops the glass and inset for the flow layout. |
| `RQStatRow` | 2–4 figures split by vertical hairlines: value over a tracked label, optional delta. `prominence` picks the value size (`.section` for lifetime/monthly totals, `.inline` inside a card that already has a headline). Reserves the delta line across the row so labels share a baseline when only some tiles have one. |
| `RQButton` | Primary (gradient capsule with glow), secondary (outlined capsule), destructive (red outline). Sentence case. |
| `RQTextField` | Standard text input. |
| `EmptyStateView` | Icon + title + message + optional CTA. |
| `LoadingOverlay` | Full-screen spinner + message. |
| `FirstTimeTooltip` | Dismissible one-time tip keyed by `@AppStorage`. |
| `RPESelector` | 1–10 RPE picker. |
| `MuscleHeatmapView`, `ExerciseHistoryChart`, `SwipeToDeleteWrapper`, `InfoSheet` | Other reusables — read each before reinventing. |

---

## Conventions

- **Models** are `Codable, Sendable` structs/enums where they cross actor or process boundaries (Live Activity content, intent params, etc.).
- **Services** are non-actor classes/structs; methods are `async throws` for network calls.
- **ViewModels** are `@Observable final class`. They run on the main actor by default in iOS 17+ Swift 6 mode (project sets `SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor`).
- **Persistence**: Supabase first; OfflineSetQueue is a fallback, not a primary write target.
- **Time**: store as `Date` (UTC under the hood). Display via `relativeDisplay` extension or `formatted(...)`.
- **No `print` in committed code.** Swallow errors at boundaries (Supabase services already do this) — except workout writes, which go through `SyncOutbox` and must not be swallowed.
- **Comments**: only for the "why" — hidden invariants, workarounds for specific bugs, surprising behavior. No restating what well-named code already says.
- **Filesystem-synchronized groups**: drop new Swift files anywhere under `repIQ/` and they're auto-included in the main app target. The widget target needs manual `project.pbxproj` edits.

---

## Hard constraints (do not break these)

1. **Warmup and cooldown sets must NEVER be pre-filled with values.** The user explicitly wants those weights/reps user-driven, not algorithmic. (Lives in user memory file `feedback_warmup_cooldown_no_prefill.md` as well.)
2. **Active workout VM must be owned by `WorkoutCoordinator`, not `@State` on `MainTabView`.** The minimize-bug fix in v1.4 depends on this.
3. **Live Activity orphan cleanup must run at launch.** `RootView.task` must call `LiveActivityService.shared.cleanupOrphans()` before anything else can request a new activity.
4. **Intent files must be in BOTH target memberships.** When adding a new `LiveActivityIntent`, edit `project.pbxproj` to add the file to `repIQActivity`'s Sources phase. See `WorkoutIntentBridge.swift` for the pattern.
5. **Workout day scoping is essential for progression.** Always pass `workoutDayId` when fetching previous sets / latest targets — same exercise on different days has independent histories.
6. **App Group `group.com.repiq.shared`** is configured on both targets. Adding additional groups or capabilities requires regenerating Distribution profiles in the Apple Developer portal — Xcode Organizer handles it during the next archive distribute.

---

## Removed for v1 (deferred, not deleted from history)

The following were stripped to focus the first release on core tracking. The client code was deleted; the Supabase tables/migrations remain but are idle. Bringing any of these back is a future-release effort — check `main`'s git history (the v1 scope-down commits) for the removal diffs.

- **Social tab** and everything under it: feed, friends, friend profiles, gym hub, leagues, promotion race, challenges, achievements, badges, clubs, matchmaking, social profile, add-friends, weekly digest.
- **Gamification:** IQ points, badges, league tiers, milestone/achievement catalogs (the `MilestoneCatalog`/`AchievementCatalog` data files still exist but are not rendered anywhere).
- **Lift percentiles** (exercise drill-in) and **community tips**.
- **Training-now presence** (`user_presence`).
- **Shareable templates** (`is_shared` toggle + clone).
- **Training streak — entirely.** Both the profile-based daily streak (workout-summary "Day Streak", share-card streak line, home-widget streak) and the analytics weekly streak (Progress-tab "WEEK STREAK" flame, consistency-score streak factor, streak-based smart insights, streak-protection notification). The Rep Sheet's consistency card surfaces trained-days / rest-days / best-week (not a streak); `DigestService` still computes the `longest_streak` scalar but the deck no longer renders it.

**Kept:** the full logging loop, progression engine + deload prompts, Progress analytics (minus streak/percentiles), goals, history, templates + pre-built programs, Live Activity / Dynamic Island, Rep Sheet (monthly recap), offline queue, crash-recovery autosave, export, workout/Rep-Sheet reminders.

---

## Recent ships

- **1.5 (build 15)** — Sep 14 2026 — **Wendler's 5/3/1 and 5/3/1 BBB, on a per-exercise progression rule; Progress tab scoped to one program.** The catalog cut in build 14 was right — the engine couldn't run a percentage cycle — so instead of another `calculateTarget` branch this adds a third axis on `workout_day_exercises`: `progression_rule ∈ {autoregulated, wave_531}` (who decides the numbers, distinct from mode and layout). A wave lift bypasses the engine: `WaveProgression` (pure) prescribes three sets from a **training max** (`training_maxes`, append-only, asked once in the logger via `TrainingMaxCard`, prefilled from best e1RM × 0.9) and the wave index carried in the previously dead `progression_log.mesocycle_week`; mid-cycle rows log a new neutral `.wave` decision so the Progress hero reads the last real verdict instead of 0/4 three weeks out of four. The book's rules are the baseline (percent tables, +5/+10 per cycle, 10% reset on a missed + set); the one addition is at the cycle boundary, where the AMRAP e1RM catches a TM that has drifted above (`hold`) or well below (`recalibrate`) real strength — applied, then offered back with the book's alternative (`trainingMaxReviewBanner`). Nothing autoregulates mid-cycle. Wave lifts are excluded from the performance-deload prompt and the proactive deload apply; substitution drops to autoregulated. BBB ships as the **opposite-lift** variant (bench on press day etc.) because history/targets are keyed `(exercise, day)`; its 5×10 seeds at 50% of that lift's TM and runs double progression from there. Editor: `Progression: Autoregulated | 5/3/1` on strength lifts. Logger: Target card gains a wave-rail row (Wave n of 4 · TM), `5+` AMRAP marking, 40/50/60% warm-ups as COACH numbers (never prefilled). Migration `20260914_progression_rule_and_training_max.sql`.

- **1.5 (build 14)** — Sep 10 2026 — **Inline PR detection and crash recovery made honest.** The "Rep PR — Previous: None" celebration fired on any repeat of a weight: `fetchCurrentPRs` built its `.reps` record as most-reps-at-*any*-weight (`value = reps`) while the inline check looked it up by `value == weight`, so it never matched; and a weight PR never seeded the rep mark at that weight, so the very next set at the same weight "beat" nothing. Replaced the `PersonalRecord` cache with an explicit `PRBaseline` (heaviest + best reps per distinct weight, from `workout_sets`), seeded on weight PRs, and required a prior mark before a rep PR fires. `personal_records`/`detectPRs` untouched — different quantity, consumed by the Rep Sheet. Recovery was worse than it looked: `restoreFromSavedState` rebuilt exercises with no previous sets, no target, default rest, no notes and no PR baseline — the resumed workout behaved like day one — and because `SetEntry` falls back to pending values as its target, every set logged after a resume **persisted a target it trivially met**. The snapshot now carries template config + each set's GOAL snapshot, `hydrateRecoveredContext()` re-fetches history from the DB on resume, substitution loads the new exercise's baseline, and the scene-background save moved from `ActiveWorkoutView` to `MainTabView` so a minimized workout is covered too.
- **1.5 (build 14)** — Sep 10 2026 — **Straight-set strength, and programs that persist what they define.** Pre-built programs were a template generator that silently dropped their own `restSecondsOverride` and `notes` on materialization (columns existed since the initial schema; `addExerciseToDay` never wrote them), and carried a dead `progressionType` + orphan `ProgramEngine` protocol implying a TM/percentage layer that doesn't exist. Both fixed/removed; notes now render as a NOTE line in the logger, and programs can set `repCap`. The real engine gap was that `.strength` *always* ramped, turning every 5×5 / 3×5 program into a one-heavy-set pyramid with an e1RM-sized 5→3 reset. New **`set_scheme`** on `workout_day_exercises` (`20260910_set_scheme.sql`, default `ramped`): `straight` gives every set the prescribed weight, progression is gated by the weakest set, a bump is one increment with reps held at the top (linear progression with rep rebuild on a miss), and adherence grades every set. Editor exposes Ramped/Straight for strength exercises. Recovery snapshots now carry `setScheme` + `repCap` so a recovered workout logs the same decision a normal one would; `takeDeload`'s rebuild now passes `totalSets` (it was defaulting to 4, so a 3-set ramp never reached full weight). **Catalog pass:** cut 5/3/1, 5/3/1 BBB, nSuns, Texas Method and Conjugate (17 → 12 programs); Starting Strength, StrongLifts, Reddit PPL main lifts and PHUL/PHAT power days are now `.straight`; GZCL T1 is straight triples (`repCap: 3`), T2 retagged to hypertrophy with `repCap: 10`; Reddit PPL / SS / SL deadlift is the single top set the programs prescribe; every `notes` string rewritten to describe what the engine does ("add 10 lbs" and "5x3+" AMRAP promises were false under the engine). `ProgramDetailView` / `TemplateDetailView` rows show the capped rep target and the scheme — `(3 reps, straight)` — instead of the raw mode band. Verified end-to-end on the simulator: StrongLifts materializes with rest/notes/scheme, Squat prefills 225 × 5 on all five sets, and after a clean 5×5 the next session prescribes 230 × 5. Also removed the leftover "Share with friends" template toggle and its `is_shared` client plumbing.
- **Unreleased (post-build 11)** — Aug 23 2026 — **Progress tab rebuilt on target adherence, and the "Tide" theme.** repIQ prescribes a weight and rep goal for every working set and never told anyone how often they met it — the one thing no competitor can compute, because no competitor prescribes. Now: per-set targets persist to `workout_sets` (`20260823_set_targets.sql`, three nullable columns), `TargetAdherenceService` grades them **binary** (hit = met or beat *both* weight and reps; lifting lighter never counts) and **mode-aware** (every set for hypertrophy, top set only for strength), and history back-fills at read time from `progression_log` so the feature works on day one instead of after weeks of new logging. The tab now leads with **targets going up next session** and breaks adherence down **by workout day**, expanding in place. Eleven view files removed — recap, heatmap, PR list, monthly/lifetime stats, vs-past-you, volume trend, muscle diagram, trajectory card, compare screen, exercise picker, window picker — because they described what happened rather than what to do. Visually this introduced **Tide**: flat accent-tinted neutrals, no surface gradients and no corner glows, an 18/11 nested-radius sheet system with two-layer shadows, and a proportional type ramp separate from the monospaced one. One bug caught in review before commit: the hero used a 56-day window while the day rows used an ungated 28, so the rows summed to 22 against a headline of 20 — both now share `AdherenceRules`.
- **Unreleased (post-build 11)** — Aug 2026 — **Workout logger redesign: hero-ring set logger.** Replaced the form-style logger (`ExerciseLogView` + `SetRowView` + `SetContextStrip` + `SetFeedbackChipView` + full-screen `RestTimerView` — all deleted) with `SetLoggerView`: one exercise per screen, a pinned segmented **hero ring** (arc per working set, center shows the live set's weight × reps, becomes the rest countdown between sets — no timer overlay), Target/Last comparison card, coarse/fine weight steppers around the plate diagram, slim reps row, whole-number 1–10 RPE chips (never prefilled — fabricated effort would feed the engine), a Log button that states its values (`Log 150 × 12 @8`), and a per-set ledger with positional PR/BEAT/MATCH/MISS verdicts. Warmups: never prefilled (unchanged constraint), no ring segment, no RPE row, gold-outline log button; cold-start suggestion became a COACH-style card that inserts *empty* warmup sets. `SetFeedbackEngine` output now renders as a COACH card during rest. Supersets page member→member with auto-advance and a gold NO REST strip; rest runs between rounds. Also normalized **logged RPE to whole numbers** at every entry point (picker, fill-from-target, Live Activity stepper seed, Siri voice logging) — prescribed RPE keeps its half-step ramps.
- **Unreleased (post-build 11)** — Jul 2026 — **Progress tab: progression-rate hero, honesty audit, flow layout.** Replaced the tab's implicit "read the charts yourself" framing with a **hero that answers "am I progressing?" in one number** — `N/M exercises moving up`, from `AnalyticsService.fetchProgressionRate` over `progression_log`. Chosen over an e1RM trend because e1RM is meaningless for bodyweight and unreliable at 10–15 reps, so the metric now covers every exercise the app can log. A **forward-looking coaching line** sits under it, preferring an insight that names a tracked lift (`InsightEngine` gained a positive "Room to push" rule for when nothing is wrong) — this is the gap Strong and Hevy leave open, and the one place repIQ's autoregulation engine shows up on the Progress tab. Then an **audit of every visual for honesty**, cutting four: **MEV/MAV/MRV landmarks** (per-individual estimates presented as precise thresholds, and our counting gave synergists no set credit so pressing showed triceps "below MEV"), **effective reps** (`effectiveReps` assumes RPE 8 when unlogged, and RPE is optional — so non-RPE users saw `3 × setCount` dressed as analysis), the **push:pull strip** (redundant beside the muscle diagram), and the **0–100 consistency score** (its weights penalised 3-day programs, periodised volume variation, and deload weeks — telling well-programmed lifters they were inconsistent; the heatmap stayed). Muscle balance switched from **volume to sets per week**; `StrengthPrediction.isReliable` raised R² 0.3 → 0.5; vs-past-you now ranks candidates on the three-month window it actually displays; trajectory velocity now derives from the same four-week delta the row shows, so the words can't contradict the number. Visually, a **flow layout** (hero is the only bordered element, `RQCard` gained `bordered:`) with **no coloured left accent bars**, piloted on Progress only. Net ~-580 lines.
- **Unreleased (post-build 11)** — Jul 2026 — **Monthly recap redesign: "Rep Sheet" card deck.** Renamed *Monthly Wrapped* → **Rep Sheet** (`MonthlyWrapped` → `RepSheet`, `MonthlyWrappedView` → `RepSheetView`, `WrappedStoryView` → `RepSheetDeckView`, `WrappedBannerCard` → `RepSheetBannerCard`) and replaced the Spotify-style one-way story with a swipeable **industrial spec-card deck** on a single accent blue (tap-zones + drag, depleting/restacking stack, exit-any-time). Shifted content from vanity totals to insight: a **13-card pool** (strength gained, biggest mover, breakthrough moment, PR wall, all-time rank, consistency heatmap, relative strength, muscle balance, month-over-month, when-you-train, style) each with a data-sufficiency **drop gate**, **notability-ranked** to ≤10 with cover first + an always-on next-month **coaching** closer; sparse months degrade gracefully. Two commits: (A) `DigestService.generateRepSheet` computes the full display-ready deck (`RepSheetContent`) and persists it to the previously-unused `monthly_wrapped.data` JSONB column — **no migration**; (B) the deck UI + rename + surfacing. Coaching is a month-scoped tip generator (not `InsightEngine`, whose rules are real-time nudges). Relative strength converts bodyweight kg→lb to match pound-canonical set weights. Internal `DigestService` helper names (`fetchWrappedHistory`, `markWrappedViewed`, …) and the `monthly_wrapped` table keep their names; `MonthlyReportView`/`MonthlyComparisonView` kept as the full report.
- **Unreleased (post-build 11)** — Jul 2026 — **Progression rewrite: mode-split double progression.** Replaced `calculateTarget`'s unified e1RM-trend + confidence-gate model (which stalled the prescribed weight whenever the median rep count sat below the cap, and never credited exceeding the prescription) with two mode-specific state machines. **Hypertrophy** = strict double progression driven by actual reps vs the range — weight advances one increment only when every working set reaches the top (`minReps >= top`) or the hardest set had 3+ RIR (RPE early-bump); e1RM is no longer a decision input (unreliable at 10–15 reps). **Strength** = top-set double progression — bump when the top set hits 5, e1RM sizes the (floored) jump since it's valid at 3–5 reps. Targets are a **single rep goal**, not a range (`targetRepsLow == targetRepsHigh`; displays as one number that climbs toward the band top, e.g. "185 × 10"). Bodyweight path rewritten to the same single-target double progression with a below-floor guard (also fixes an inverted stored range on rep-drop deloads). Deload nets + Keep-Progressing path preserved. No schema change (`progression_log` shape unchanged; `estimated_1rm` unused for hypertrophy).
- **Unreleased (post-build 11)** — Jul 2026 — **v1 scope-down: removed social + gamification + streak.** Deleted the Social tab and its ~21 views, `SocialViewModel`, and 9 services (`SocialService`, `FeedService`, `ChallengeService`, `MatchmakingService`, `LiftPercentileService`, `PresenceService`, `TipsService`, `NudgeService`, `GamificationService`). Stripped all IQ/badge/feed/presence work from `completeWorkout`. Removed the **training streak** in its entirety (both the profile-daily and analytics-weekly systems), reweighted the consistency score to frequency 50% / volume-stability 30% / recency 20% (dropped `ConsistencyScore.streakScore`), and removed the streak-protection notification. `MonthlyWrappedView` was decoupled from `SocialViewModel` and kept as a standalone recap. Three tabs remain (Home / Progress / Profile). No schema changes — social/streak tables are left idle in the DB.
- **Unreleased (post-build 11)** — Jun 16 2026 — **Opt-in performance deloads.** Performance-based deloads (declining e1RM / consecutive bad sessions) are no longer applied silently at the next session. `calculateTarget` gained an `allowDeload` flag; `ActiveWorkoutViewModel` detects deload targets on `startWorkout` and surfaces a "Recovery Recommended" prompt (`ActiveWorkoutView.performanceDeloadBanner`) with **Take Deload** / **Keep Progressing**. Declining recomputes each flagged lift with `allowDeload: false` and rebuilds the pre-filled sets. Stateless (re-prompts each session while declining); the time-based proactive banner is suppressed while a performance prompt is showing.
- **1.5 (build 11)** — May 18 2026 — Social-feature surfacing pass (later removed in the v1 scope-down above). Also fixed the "Share my Wrapped" black-screen crash (`ImageRenderer` was producing a ~75-megapixel image on the main thread + SwiftUI `.sheet` raced the hidden status bar — now scale 1.0 with direct UIKit presentation off the active scene). Wrapped story hides the tab bar for full-screen immersion. Feed workout titles read narratively (feed since removed).
- **1.5 (build 10)** — May 2026 — Bumped to v1.5. Fixed Wrapped streak parse + bodyweight-exercise display. Fixed Wrapped month label off-by-one and archetype-slide buttons being blocked by tap zones. Progress tab overhaul: new sections, narrative copy, time-window picker. Replaced stacked target/last text with a per-set comparison rail. Progression-engine + UX fixes: bump weight at rep cap with flat e1RM (double-progression unstick), derive PRs from `workout_sets` not the `personal_records` cache, filter prior-session sets to working-only, fix inverted rep range when prior session exceeded rep cap.
- **1.4 (build 7)** — May 2026 — Interactive Lock Screen / Dynamic Island set logging via App Intents. Stepper buttons for weight/reps/RPE on the upcoming set + LOG SET commit button. GOAL and LAST context lines. Skip-rest button during rest periods. Minimize-bug fix (VM ownership moved from `MainTabView` `@State` to `WorkoutCoordinator`). Live Activity orphan cleanup at app launch + before every new activity request.
- **1.0 (build 3)** — April 2026 — First TestFlight build (mini-bar, basic Live Activity for workouts, workout logging fixes, Progress tab revamp, insights revamp).

---

## Tests

`repIQTests` (Swift Testing, hosted in the app, folder-synced like the app target; shared scheme `repIQ.xcscheme` runs it). Covers the pure lift-story rules (`LiftStoryTests`) and cycle-restart planning and lift picks (`CycleRestartTests`, `CycleRestartChoiceTests`). Put pure logic where it can be tested this way rather than inside views. Run:

```bash
xcodebuild test -project repIQ.xcodeproj -scheme repIQ -destination 'platform=iOS Simulator,name=iPhone 18 Pro'
```

## Useful commands

```bash
# Run the app on simulator
xcodebuild -project repIQ.xcodeproj -scheme repIQ \
  -destination 'platform=iOS Simulator,name=iPhone 18 Pro' \
  -configuration Debug build

# Verify widget builds standalone
xcodebuild -project repIQ.xcodeproj -scheme repIQActivity \
  -destination 'platform=iOS Simulator,name=iPhone 18 Pro' \
  -configuration Debug build

# Inspect version & signing
xcodebuild -project repIQ.xcodeproj -scheme repIQ \
  -showBuildSettings -configuration Release \
  | grep -E "MARKETING_VERSION|CURRENT_PROJECT_VERSION|DEVELOPMENT_TEAM|PRODUCT_BUNDLE_IDENTIFIER"

# Archive for App Store distribution
xcodebuild -project repIQ.xcodeproj -scheme repIQ \
  -configuration Release \
  -destination 'generic/platform=iOS' \
  -archivePath build/repIQ.xcarchive archive

# Then: open Xcode Organizer → Distribute App → App Store Connect → Upload.
```

---

## Things that don't exist (yet) but are on the roadmap

- Apple Watch: starting a workout from the Watch; heart rate on the phone (session mirroring); crown steps on the equipment load grid (it uses `weightIncrement`, like the Lock Screen). The remote and the Watch's Health recording shipped Dec 2026 (see "Apple Watch").
- StandBy mode view (full-screen rest timer + next-set preview when phone is on charger)
- Critical alerts for rest-end (breakthrough DND)
- Siri shortcuts donation ("Hey Siri, log 135 by 8") — App Intents already exist; just need shortcut donation + phrase polish
- Lock-screen circular rest-ring redesign
- **More program rules** (nSuns, Texas Method, Conjugate) — 5/3/1 shipped Sep 2026 as `ProgressionRule.wave531` with `training_maxes`; a new percentage program is a new rule case + a pure prescriber reusing the TM table. Texas Method needs cross-day state the per-exercise seam doesn't have; go template-level only when a program actually requires it. 5/3/1 variants (5s PRO, FSL, leader/anchor, Joker sets) are parameters on the existing rule, each a new promise to keep honest.
- **Progress drill-in TM chart** — `TrainingMaxService.fetchHistory` exists for it; TM line vs e1RM line on `ExerciseProgressView` is the honest progress story for a 5/3/1 run and isn't drawn yet.
- **Same-exercise-twice-on-a-day** — history, targets and `progression_log` are keyed `(exercise, day)`, so two entries collide. Fixing it (key by `workout_day_exercise_id`) is what would allow same-lift BBB.
- **Re-introducing the social/gamification layer** (feed, friends, leagues, IQ, badges, clubs, streaks) in a post-v1 release — the DB tables and migrations are still in place; the client code was removed in the v1 scope-down commits (now on `main`).

If you find yourself building one of these, check the existing intent infrastructure (`repIQ/Intents/`) and Live Activity setup before reinventing.

---

## When in doubt

- Read the actual code before assuming behavior — this file is a map, not the territory.
- For workout logic: start at `ActiveWorkoutViewModel`. It's huge but it's the source.
- For progression decisions: `ProgressionService.calculateTarget`. Read the whole function — it's worth it.
- For UI patterns: look at how an existing similar screen does it. The conventions are pretty consistent (RQCard wrappers, `@Observable` VMs, NavigationStack per tab).
- Check git log for context — commit messages are descriptive: `git log --oneline -20`.
