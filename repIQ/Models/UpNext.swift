import Foundation

/// The workout to suggest next: the day after the last one trained in that
/// program, wrapping round; the first day of the first template when there's
/// no history yet. Shared by Home and the tab bar's start sheet so they never
/// disagree.
enum UpNext {
    static func pick(templates: [Template], lastSession: WorkoutSession?) -> (template: Template, day: WorkoutDay)? {
        let template = templates.first { $0.id == lastSession?.templateId } ?? templates.first
        guard let template, let days = template.workoutDays, !days.isEmpty else { return nil }
        let sorted = days.sorted { $0.sortOrder < $1.sortOrder }
        guard let lastDayId = lastSession?.workoutDayId,
              let lastIndex = sorted.firstIndex(where: { $0.id == lastDayId }) else {
            return (template, sorted[0])
        }
        return (template, sorted[(lastIndex + 1) % sorted.count])
    }

    /// "Barbell row, Lat pulldown +3 more".
    static func summary(_ day: WorkoutDay) -> String {
        let names = (day.exercises ?? []).compactMap { $0.exercise?.name }
        let count = day.exercises?.count ?? 0
        let lead = names.prefix(2).joined(separator: ", ")
        return count > 2 ? "\(lead) +\(count - 2) more" : (lead.isEmpty ? "\(count) exercises" : lead)
    }
}
