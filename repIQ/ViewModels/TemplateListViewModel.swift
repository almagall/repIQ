import Foundation
import Supabase

@Observable
final class TemplateListViewModel {
    var templates: [Template] = []
    var isLoading = false
    var errorMessage: String?

    private let templateService = TemplateService()

    func loadTemplates() async {
        isLoading = true
        errorMessage = nil
        guard let userId = supabase.auth.currentUser?.id else {
            isLoading = false
            return
        }
        do {
            templates = try await templateService.fetchTemplates(userId: userId)
            OfflineCache.saveTemplates(templates, userId: userId)
        } catch {
            // Offline: the copy saved on this phone, so the program is still
            // there in a dead zone.
            if let cached = OfflineCache.loadTemplates(userId: userId) {
                templates = cached
            } else {
                errorMessage = "Failed to load templates."
            }
        }
        isLoading = false
    }

    func deleteTemplate(at offsets: IndexSet) async {
        for index in offsets {
            let template = templates[index]
            do {
                try await templateService.deleteTemplate(id: template.id)
                templates.remove(at: index)
            } catch {
                errorMessage = "Failed to delete template."
            }
        }
    }

    func deleteTemplate(_ template: Template) async {
        do {
            try await templateService.deleteTemplate(id: template.id)
            templates.removeAll { $0.id == template.id }
        } catch {
            errorMessage = "Failed to delete template."
        }
    }

    func duplicateTemplate(_ template: Template) async {
        do {
            guard let userId = try? await supabase.auth.session.user.id else { return }
            let copy = try await templateService.duplicateTemplate(templateId: template.id, userId: userId)
            templates.append(copy)
        } catch {
            errorMessage = "Failed to duplicate template."
        }
    }
}
