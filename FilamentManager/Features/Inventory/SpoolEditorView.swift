import SwiftUI
#if os(iOS)
import UIKit
#endif

struct SpoolEditorView: View {
    let viewModel: InventoryViewModel
    let editingSpoolID: UUID?
    @Environment(\.dismiss) private var dismiss
    @State private var selectedTemplateID: UUID?
    @State private var brand = ""
    @State private var productLine = ""
    @State private var material = MaterialType.pla
    @State private var colorName = FilamentColorPreset.defaultPreset.name
    @State private var colorHex = FilamentColorPreset.defaultPreset.hex
    @State private var showsCustomColor = false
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
        _colorName = State(initialValue: spool?.colorName ?? FilamentColorPreset.defaultPreset.name)
        _colorHex = State(initialValue: spool?.colorHex ?? FilamentColorPreset.defaultPreset.hex)
        _showsCustomColor = State(
            initialValue: spool.map { spool in
                !FilamentColorPreset.classic.contains { preset in
                    preset.name == spool.colorName
                        && preset.hex.caseInsensitiveCompare(spool.colorHex) == .orderedSame
                }
            } ?? false
        )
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
        guard let nominal = DecimalFormatting.parseInput(nominalWeight),
              let remaining = DecimalFormatting.parseInput(remainingWeight),
              let densityValue = DecimalFormatting.parseInput(density)
        else { return nil }
        let resolvedStatus: SpoolStatus = remaining == 0 ? .empty : (status == .empty ? .open : status)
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
            emptySpoolWeightG: DecimalFormatting.parseInput(emptySpoolWeight),
            lotNumber: lotNumber,
            notes: notes,
            status: resolvedStatus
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
                }

                Section {
                    ClassicColorPicker(colorName: $colorName, colorHex: $colorHex)

                    DisclosureGroup("自定义颜色", isExpanded: $showsCustomColor) {
                        TextField("颜色名称", text: $colorName)
                            .accessibilityIdentifier("spool-color")
                        TextField("颜色 Hex", text: $colorHex)
                            .accessibilityIdentifier("spool-color-hex")
#if os(iOS)
                            .textInputAutocapitalization(.characters)
#endif
                    }
                } header: {
                    Text("颜色")
                } footer: {
                    Text("K2/CFS 颜色仅在打印机返回经过验证的槽位信息时作为建议。")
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
        .frame(minWidth: 380, minHeight: 520)
#endif
    }

    private func apply(_ template: FilamentTemplateModel) {
        brand = template.brand
        productLine = template.productLine
        material = template.materialType
        nominalWeight = DecimalFormatting.plainString(template.nominalNetWeightG)
        remainingWeight = nominalWeight
        density = DecimalFormatting.plainDoubleString(template.densityGPerCM3)
        emptySpoolWeight = template.emptySpoolWeightG.map(DecimalFormatting.plainString) ?? ""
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

private struct ClassicColorPicker: View {
    @Binding var colorName: String
    @Binding var colorHex: String

    private let columns = [GridItem(.adaptive(minimum: 64), spacing: 8)]

    var body: some View {
        LazyVGrid(columns: columns, spacing: 8) {
            ForEach(FilamentColorPreset.classic) { preset in
                Button {
                    colorName = preset.name
                    colorHex = preset.hex
                } label: {
                    VStack(spacing: 5) {
                        ZStack {
                            Circle()
                                .fill(Color(hex: preset.hex))
                                .overlay(Circle().stroke(.secondary.opacity(0.35)))

                            if isSelected(preset) {
                                Image(systemName: "checkmark.circle.fill")
                                    .symbolRenderingMode(.palette)
                                    .foregroundStyle(.white, Color.accentColor)
                            }
                        }
                        .frame(width: 30, height: 30)

                        Text(preset.name)
                            .font(.caption)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, minHeight: 54)
                    .padding(.vertical, 4)
                    .background(
                        isSelected(preset) ? Color.accentColor.opacity(0.12) : Color.secondary.opacity(0.07),
                        in: RoundedRectangle(cornerRadius: 10)
                    )
                    .overlay {
                        RoundedRectangle(cornerRadius: 10)
                            .stroke(
                                isSelected(preset) ? Color.accentColor : Color.clear,
                                lineWidth: 1.5
                            )
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("选择\(preset.name)")
                .accessibilityValue(isSelected(preset) ? "已选择" : "未选择")
                .accessibilityIdentifier("color-preset-\(preset.id)")
            }
        }
    }

    private func isSelected(_ preset: FilamentColorPreset) -> Bool {
        preset.name == colorName
            && preset.hex.caseInsensitiveCompare(colorHex) == .orderedSame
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

extension View {
    /// 为移动端数字键盘提供收起按钮，避免底部确认操作被键盘长期遮挡。
    func keyboardDismissToolbar() -> some View {
#if os(iOS)
        toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("完成") {
                    UIApplication.shared.sendAction(
                        #selector(UIResponder.resignFirstResponder),
                        to: nil,
                        from: nil,
                        for: nil
                    )
                }
            }
        }
#else
        self
#endif
    }
}
