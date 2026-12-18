import SwiftUI

struct TemplateListView: View {
    let repository: TemplateRepository
    var syncCoordinator: LANSyncCoordinator? = nil
    @State private var templates: [FilamentTemplateModel] = []
    @State private var showingEditor = false
    @State private var editingTemplate: FilamentTemplateModel?
    @State private var errorMessage: String?

    var body: some View {
        List {
            ForEach(templates) { template in
                Button {
                    editingTemplate = template
                } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(template.name)
                            .font(.headline)
                        Text("\(template.brand) · \(template.productLine) · \(template.materialType.rawValue)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .buttonStyle(.plain)
            }
            .onDelete(perform: delete)
        }
        .overlay {
            if templates.isEmpty {
                ContentUnavailableView(
                    "没有常用模板",
                    systemImage: "doc.on.doc",
                    description: Text("模板可以预填品牌、材质、重量和密度。")
                )
            }
        }
        .navigationTitle("常用模板")
        .toolbar {
            Button {
                showingEditor = true
            } label: {
                Label("添加模板", systemImage: "plus")
            }
        }
        .sheet(isPresented: $showingEditor) {
            TemplateEditorView { draft in
                _ = try repository.create(draft)
                reload()
            }
        }
        .sheet(item: $editingTemplate) { template in
            TemplateEditorView(template: template) { draft in
                try repository.update(id: template.id, draft: draft)
                reload()
            }
        }
        .alert(
            "发生错误",
            isPresented: Binding(
                get: { errorMessage != nil },
                set: { if !$0 { errorMessage = nil } }
            )
        ) {
            Button("好") { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "")
        }
        .onAppear(perform: reload)
        .onChange(of: syncCoordinator?.lastSyncAt) { _, _ in reload() }
    }

    private func reload() {
        do {
            templates = try repository.activeTemplates()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func delete(_ offsets: IndexSet) {
        do {
            for index in offsets {
                try repository.delete(id: templates[index].id)
            }
            reload()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
