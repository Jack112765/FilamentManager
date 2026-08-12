import SwiftUI

struct SpoolEditorView: View {
    let viewModel: InventoryViewModel
    let editingSpoolID: UUID?
    @Environment(\.dismiss) private var dismiss
    @State private var selectedTemplateID: UUID?
    @State private var brand = ""
    @State private var productLine = ""
    @State private var material = MaterialType.pla
    @State private var colorName = ""
    @State private var colorHex = "#2F80ED"
    @State private var nominalWeight = "1000"
    @State private var remainingWeight = "1000"
    @State private var emptySpoolWeight = ""
    @State private var density = "1.24"
    @State private var lotNumber = ""
    @State private var notes = ""
    @State private var errorMessage: String?
    @State private var status = SpoolStatus.open

    init(viewModel: InventoryViewModel, spool: FilamentSpoolModel? = nil) {
        self.viewModel = viewModel
        editingSpoolID = spool?.id
        _brand = State(initialValue: spool?.brand ?? "")
        _productLine = State(initialValue: spool?.productLine ?? "")
        _material = State(initialValue: spool?.materialType ?? .pla)
        _colorName = State(initialValue: spool?.colorName ?? "")
        _colorHex = State(initialValue: spool?.colorHex ?? "#2F80ED")
        _nominalWeight = State(
            initialValue: spool.map { NSDecimalNumber(decimal: $0.nominalNetWeightG).stringValue } ?? "1000"
        )
        _remainingWeight = State(
            initialValue: spool.map { NSDecimalNumber(decimal: $0.remainingWeightG).stringValue } ?? "1000"
        )
        _emptySpoolWeight = State(
            initialValue: spool?.emptySpoolWeightG.map { NSDecimalNumber(decimal: $0).stringValue } ?? ""
        )
        _density = State(initialValue: spool.map { String($0.densityGPerCM3) } ?? "1.24")
        _lotNumber = State(initialValue: spool?.lotNumber ?? "")
        _notes = State(initialValue: spool?.notes ?? "")
        _status = State(initialValue: spool?.status ?? .open)
    }

    private var draft: SpoolDraft? {
        guard let nominal = Decimal(string: nominalWeight),
              let remaining = Decimal(string: remainingWeight),
              let densityValue = Decimal(string: density)
        else { return nil }
        return SpoolDraft(
            brand: brand,
            productLine: productLine,
            materialType: material,
            colorName: colorName,
            colorHex: colorHex,
            diameterMM: 1.75,
            densityGPerCM3: densityValue,
            nominalNetWeightG: nominal,
            remainingWeightG: remaining,
            emptySpoolWeightG: Decimal(string: emptySpoolWeight),
            lotNumber: lotNumber,
            notes: notes,
            status: status
        )
    }

    var body: some View {
        NavigationStack {
            Form {
                if !viewModel.templates.isEmpty {
                    Picker("常用模板", selection: $selectedTemplateID) {
                        Text("不使用模板").tag(nil as UUID?)
                        ForEach(viewModel.templates) { template in
                            Text(template.name).tag(template.id as UUID?)
                        }
                    }
                    .onChange(of: selectedTemplateID) { _, id in
                        guard let template = viewModel.templates.first(where: { $0.id == id }) else { return }
                        apply(template)
                    }
                }

                Section("基本信息") {
                    TextField("品牌", text: $brand)
                        .accessibilityIdentifier("spool-brand")
                    TextField("系列", text: $productLine)
                    Picker("材质", selection: $material) {
                        ForEach(MaterialType.common) { item in
                            Text(item.rawValue).tag(item)
                        }
                    }
                    TextField("颜色名称", text: $colorName)
                        .accessibilityIdentifier("spool-color")
                    TextField("颜色 Hex", text: $colorHex)
#if os(iOS)
                        .textInputAutocapitalization(.characters)
#endif
                }

                Section("重量与材料") {
                    DecimalField("标称净重（g）", text: $nominalWeight)
                    DecimalField("当前剩余（g）", text: $remainingWeight)
                    DecimalField("空卷重量（g，可选）", text: $emptySpoolWeight)
                    DecimalField("密度（g/cm³）", text: $density)
                    LabeledContent("直径", value: "1.75 mm")
                }

                Section("可选信息") {
                    TextField("批次", text: $lotNumber)
                    TextField("备注", text: $notes, axis: .vertical)
                }
            }
            .navigationTitle(editingSpoolID == nil ? "添加耗材" : "编辑耗材")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") { save() }
                        .disabled(draft?.isValid != true)
                        .accessibilityIdentifier("save-spool")
                }
            }
            .alert("无法保存", isPresented: .constant(errorMessage != nil)) {
                Button("好") { errorMessage = nil }
            } message: {
                Text(errorMessage ?? "")
            }
        }
        .frame(minWidth: 380, minHeight: 520)
    }

    private func apply(_ template: FilamentTemplateModel) {
        brand = template.brand
        productLine = template.productLine
        material = template.materialType
        nominalWeight = template.nominalNetWeightG.formatted(.number)
        remainingWeight = nominalWeight
        density = template.densityGPerCM3.formatted()
        emptySpoolWeight = template.emptySpoolWeightG?.formatted(.number) ?? ""
    }

    private func save() {
        guard let draft else { return }
        do {
            if let editingSpoolID {
                try viewModel.update(spoolID: editingSpoolID, draft: draft)
            } else {
                try viewModel.create(draft)
            }
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

struct DecimalField: View {
    let title: LocalizedStringKey
    @Binding var text: String

    init(_ title: LocalizedStringKey, text: Binding<String>) {
        self.title = title
        _text = text
    }

    var body: some View {
        TextField(title, text: $text)
#if os(iOS)
            .keyboardType(.decimalPad)
#endif
    }
}
