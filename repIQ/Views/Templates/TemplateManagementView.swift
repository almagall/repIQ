import SwiftUI

struct TemplateManagementView: View {
    @Bindable var viewModel: TemplateListViewModel
    @State private var showCreateTemplate = false
    @State private var showProgramBrowser = false
    @State private var showNewTemplateOptions = false

    var body: some View {
        ScrollView {
            VStack(spacing: RQSpacing.md) {
                ForEach(viewModel.templates) { template in
                    NavigationLink {
                        TemplateDetailView(
                            template: template,
                            onDelete: {
                                Task { await viewModel.deleteTemplate(template) }
                            },
                            onDuplicate: {
                                await viewModel.duplicateTemplate(template)
                            }
                        )
                    } label: {
                        templateCard(template)
                    }
                }
            }
            .padding(.horizontal, RQSpacing.screenHorizontal)
            .padding(.top, RQSpacing.lg)
            .padding(.bottom, RQSpacing.xxxl)
        }
        .rqScreenBackground()
        .navigationTitle("Templates")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarColorScheme(.dark, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    showNewTemplateOptions = true
                } label: {
                    Image(systemName: "plus")
                        .foregroundColor(RQColors.accent)
                }
            }
        }
        .confirmationDialog("New template", isPresented: $showNewTemplateOptions, titleVisibility: .visible) {
            Button("Custom template") {
                showCreateTemplate = true
            }
            Button("Browse programs") {
                showProgramBrowser = true
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Create your own template or choose from proven workout programs.")
        }
        .navigationDestination(isPresented: $showCreateTemplate) {
            TemplateEditorView(viewModel: TemplateEditorViewModel())
        }
        .navigationDestination(isPresented: $showProgramBrowser) {
            ProgramBrowserView(onProgramCreated: {
                showProgramBrowser = false
                Task { await viewModel.loadTemplates() }
            })
        }
        .task {
            await viewModel.loadTemplates()
        }
        .refreshable {
            await viewModel.loadTemplates()
        }
    }

    private func templateCard(_ template: Template) -> some View {
        let days = (template.workoutDays ?? []).sorted { $0.sortOrder < $1.sortOrder }
        let totalExercises = days.reduce(0) { $0 + ($1.exercises?.count ?? 0) }
        return VStack(alignment: .leading, spacing: RQSpacing.md) {
            HStack(alignment: .top, spacing: RQSpacing.md) {
                RQIconBadge(systemName: "list.bullet.rectangle")
                VStack(alignment: .leading, spacing: RQSpacing.xxs) {
                    Text(template.name)
                        .font(RQTypography.headline)
                        .foregroundColor(RQColors.textPrimary)
                        .multilineTextAlignment(.leading)
                    Text("\(days.count) day\(days.count == 1 ? "" : "s") · \(totalExercises) exercise\(totalExercises == 1 ? "" : "s")")
                        .font(RQTypography.caption)
                        .foregroundColor(RQColors.textSecondary)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(RQColors.textTertiary)
                    .padding(.top, 6)
            }
            if let desc = template.description, !desc.isEmpty {
                Text(desc)
                    .font(RQTypography.caption)
                    .foregroundColor(RQColors.textTertiary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
            }
            if !days.isEmpty {
                FlowLayout(spacing: RQSpacing.xs) {
                    ForEach(days) { day in
                        Text(day.name)
                            .font(RQTypography.caption)
                            .foregroundColor(RQColors.textSecondary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .overlay(Capsule().strokeBorder(RQColors.glassStroke, lineWidth: 1))
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(RQSpacing.lg)
        .rqGlass()
    }
}
