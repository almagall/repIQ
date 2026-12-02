import Foundation
import Supabase

/// Drives the Progress tab: which program and period it describes, and the
/// report for that pair.
@Observable
final class ProgressReportViewModel {
    private(set) var report: ProgressReport?
    private(set) var isLoading = false
    private(set) var hasUnreadRepSheet = false
    /// True once a load has finished, so an empty account shows its empty
    /// state instead of a spinner forever.
    private(set) var hasLoaded = false

    /// Programs trained in the last year, most recent first. The tab
    /// describes one; with a single program there is nothing to choose.
    private(set) var scopes: [TemplateService.TemplateScope] = []
    private(set) var selectedScope: TemplateService.TemplateScope?
    /// A pick made this session; every fresh launch defaults back to the
    /// last-trained program so switching programs never leaves the tab on
    /// the old one.
    private var userPickedScopeId: UUID?
    var period: ProgressReport.Period = .fourWeeks

    var showsScopePicker: Bool { scopes.count > 1 }

    private let templateService = TemplateService()
    private let reportService = ProgressReportService()
    private let digestService = DigestService()

    /// Bumped by every load; only the latest one writes. A cancelled or
    /// overlapping load (pull-to-refresh during a reload) must never land last.
    private var loadGeneration = 0

    func load() async {
        loadGeneration += 1
        let generation = loadGeneration
        guard let userId = supabase.auth.currentUser?.id else { return }
        isLoading = true
        defer { if generation == loadGeneration { isLoading = false } }

        guard let loadedScopes = try? await templateService.fetchTemplatesWithHistory(userId: userId, windowDays: 365) else {
            return // keep what's on screen
        }
        guard generation == loadGeneration, !Task.isCancelled else { return }
        scopes = loadedScopes
        selectedScope = loadedScopes.first { $0.id == userPickedScopeId } ?? loadedScopes.first

        async let repSheetTask = try? digestService.fetchPriorMonthWrapped(userId: userId)
        var loaded: ProgressReport?
        if let scope = selectedScope, let template = try? await templateService.fetchTemplate(id: scope.id) {
            do {
                loaded = try await reportService.fetch(userId: userId, template: template, period: period)
            } catch {
                return // network trouble: keep the last report rather than blank the tab
            }
        }
        let repSheet = await repSheetTask ?? nil
        guard generation == loadGeneration, !Task.isCancelled else { return }
        report = loaded
        hasUnreadRepSheet = repSheet.map { $0.viewedAt == nil } ?? false
        hasLoaded = true
    }

    func select(scope: TemplateService.TemplateScope) async {
        guard scope.id != selectedScope?.id else { return }
        userPickedScopeId = scope.id
        await load()
    }

    func select(period: ProgressReport.Period) async {
        guard period != self.period else { return }
        self.period = period
        await load()
    }

    // MARK: - Verdict

    /// The one-paragraph answer at the top of the tab.
    var verdict: (headline: String, detail: String?) {
        guard let report else {
            return ("Log a few sessions to see how you're progressing.", nil)
        }
        let judged = report.judged.filter { !$0.isWave }
        let waves = report.trainedLifts.filter(\.isWave)

        let headline: String
        if let change = report.strengthChange {
            let p = Int((change * 100).rounded())
            headline = p == 0 ? "Strength flat \(report.period.phrase)."
                : "Strength \(p > 0 ? "+" : "")\(p)% \(report.period.phrase)."
        } else if report.trainedLifts.isEmpty {
            return ("Nothing logged on \(report.template.name) \(report.period.phrase).", "Pick a longer period, or start a session.")
        } else if judged.isEmpty, !waves.isEmpty {
            headline = "On schedule."
        } else {
            headline = "Building a baseline."
        }

        var parts: [String] = []
        if !judged.isEmpty {
            parts.append("\(report.movingUp) of \(judged.count) lift\(judged.count == 1 ? " is" : "s are") moving up")
        } else if !waves.isEmpty {
            parts.append("Training maxes move up when each cycle ends")
        } else {
            parts.append("Two sessions per lift are enough to show a direction")
        }
        if let stalled = report.lifts.first(where: { $0.status == .stalled }) {
            parts.append("\(stalled.exerciseName) has stalled")
        } else if let overdue = report.insights.first(where: { $0.kind == .missedDay }),
                  case let .startDay(day) = overdue.action {
            parts.append("\(day.name) is overdue")
        }
        return (headline, parts.joined(separator: "; ") + ".")
    }
}
