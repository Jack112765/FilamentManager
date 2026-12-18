import SwiftUI

struct TemplateEditorView: View {
    let editingTemplateID: UUID?
    let save: (TemplateDraft) throws -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var brand = ""
    @State private var productLine = ""
    @State private var material = MaterialType.pla
    @State private var nominalWeight = "1000"
    @State private var emptyWeight = ""
    @State private var density = "1.24"
    @State private var errorMessage: String?

    init(
        template: FilamentTemplateModel? = nil,
        save: @escaping (TemplateDraft) throws -> Void
    ) {
        editingTemplateID = template?.id
        self.save = save
        _name = State(initialValue: template?.name ?? "")
        _brand = State(initialValue: template?.brand ?? "")
        _productLine = State(initialValue: template?.productLine ?? "")
        _material = State(initialValue: template?.materialType ?? .pla)
        _nominalWeight = State(
            initialValue: template.map { DecimalFormatting.plainString($0.nominalNetWeightG) } ?? "1000"
        )
        _emptyWeight = State(
            initialValue: template?.emptySpoolWeightG.map(DecimalFormatting.plainString) ?? ""
        )
        _density = State(
            initialValue: template.map { DecimalFormatting.plainDoubleString($0.densityGPerCM3) } ?? "1.24"
        )
    }

    private var draft: TemplateDraft? {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedBrand = brand.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty,
              !trimmedBrand.isEmpty,
              let nominal = DecimalFormatting.parseInput(nominalWeight),
              nominal > 0,
              let densityValue = DecimalFormatting.parseInput(density),
              densityValue > 0
        else { return nil }
        return TemplateDraft(
            name: trimmedName,
            brand: trimmedBrand,
            productLine: productLine,
            materialType: material,
            diameterMM: 1.75,
            densityGPerCM3: densityValue,
            nominalNetWeightG: nominal,
            emptySpoolWeightG: DecimalFormatting.parseInput(emptyWeight)
        )
    }

    var body: some View {
        NavigationStack {
            Form {
                TextField("模板名称", text: $name)
                    .accessibilityIdentifier("template-name")
                TextField("品牌", text: $brand)
                TextField("系列", text: $productLine)
                Picker("材质", selection: $material) {
                    ForEach(MaterialType.common) { Text($0.rawValue).tag($0) }
                }
                DecimalField("标称净重（g）", text: $nominalWeight)
                DecimalField("空卷重量（g，可选）", text: $emptyWeight)
                DecimalField("密度（g/cm³）", text: $density)
            }
            .navigationTitle(editingTemplateID == nil ? "添加模板" : "编辑模板")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        guard let draft else { return }
                        do {
                            try save(draft)
                            dismiss()
                        } catch {
                            errorMessage = error.localizedDescription
                        }
                    }
                    .disabled(draft == nil)
                }
            }
            .alert(
                "无法保存",
                isPresented: Binding(
                    get: { errorMessage != nil },
                    set: { if !$0 { errorMessage = nil } }
                )
            ) {
                Button("好") { errorMessage = nil }
            } message: {
                Text(errorMessage ?? "")
            }
        }
#if os(macOS)
        .frame(minWidth: 360, minHeight: 420)
#endif
    }
}
