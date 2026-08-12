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
            initialValue: template?.nominalNetWeightG.formatted(.number) ?? "1000"
        )
        _emptyWeight = State(
            initialValue: template?.emptySpoolWeightG?.formatted(.number) ?? ""
        )
        _density = State(initialValue: template?.densityGPerCM3.formatted() ?? "1.24")
    }

    private var draft: TemplateDraft? {
        guard !name.isEmpty,
              !brand.isEmpty,
              let nominal = Decimal(string: nominalWeight),
              nominal > 0,
              let densityValue = Decimal(string: density),
              densityValue > 0
        else { return nil }
        return TemplateDraft(
            name: name,
            brand: brand,
            productLine: productLine,
            materialType: material,
            diameterMM: 1.75,
            densityGPerCM3: densityValue,
            nominalNetWeightG: nominal,
            emptySpoolWeightG: Decimal(string: emptyWeight)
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
            .alert("无法保存", isPresented: .constant(errorMessage != nil)) {
                Button("好") { errorMessage = nil }
            } message: {
                Text(errorMessage ?? "")
            }
        }
        .frame(minWidth: 360, minHeight: 420)
    }
}
