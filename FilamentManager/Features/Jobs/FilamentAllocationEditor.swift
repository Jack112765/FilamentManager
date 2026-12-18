import Foundation
import Observation
import SwiftUI

struct FilamentAllocationEditorState: Equatable, Sendable {
    var mode: PrintColorMode
    var rows: [FilamentAllocationDraft]

    init(
        mode: PrintColorMode = .single,
        rows: [FilamentAllocationDraft] = [FilamentAllocationDraft()]
    ) {
        self.mode = mode
        let nonemptyRows = rows.isEmpty ? [FilamentAllocationDraft()] : Array(rows.prefix(16))
        self.rows = mode == .single ? [nonemptyRows[0]] : nonemptyRows
    }

    @discardableResult
    mutating func setMode(
        _ newMode: PrintColorMode,
        discardingExtraRows: Bool = false
    ) -> Bool {
        guard newMode != mode else { return true }
        if newMode == .single {
            let wouldDiscardData = rows.dropFirst().contains { row in
                row.spoolID != nil
                    || !row.weightText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }
            guard !wouldDiscardData || discardingExtraRows else { return false }
            rows = [rows.first ?? FilamentAllocationDraft()]
        } else if rows.isEmpty {
            rows = [FilamentAllocationDraft()]
        }
        mode = newMode
        return true
    }

    @discardableResult
    mutating func addRow() -> Bool {
        guard mode == .multi, rows.count < 16 else { return false }
        rows.append(FilamentAllocationDraft())
        return true
    }

    mutating func removeRow(id: UUID) {
        guard mode == .multi, rows.count > 1 else { return }
        rows.removeAll { $0.id == id }
        if rows.isEmpty { rows = [FilamentAllocationDraft()] }
    }

    var subtotalG: Decimal {
        rows.compactMap(\.weightG).reduce(0, +)
    }

    var hasDuplicateSpools: Bool {
        let selected = rows.compactMap(\.spoolID)
        return Set(selected).count != selected.count
    }

    var isReadyForConfirmation: Bool {
        guard rows.allSatisfy(\.isComplete), !hasDuplicateSpools else { return false }
        let allocations = rows.enumerated().compactMap { index, row in
            row.allocation(slotIndex: index)
        }
        return (try? FilamentAllocationValidator.validate(mode: mode, allocations: allocations)) != nil
    }

    var completeAllocations: [FilamentAllocation] {
        rows.enumerated().compactMap { index, row in
            row.allocation(slotIndex: index)
        }
    }
}

@MainActor
@Observable
final class FilamentAllocationEditorModel {
    var state: FilamentAllocationEditorState

    init(state: FilamentAllocationEditorState = FilamentAllocationEditorState()) {
        self.state = state
    }
}

struct FilamentAllocationEditor: View {
    @Bindable var model: FilamentAllocationEditorModel
    let spools: [FilamentSpoolModel]
    let referenceTotalG: Decimal?
    var referenceTotalLabel: LocalizedStringKey = "截图识别总量"
    var slotNamesBySpoolID: [UUID: String] = [:]
    @State private var isConfirmingDiscard = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Picker("打印方式", selection: modeBinding) {
                Text("单色打印")
                    .tag(PrintColorMode.single)
                    .accessibilityIdentifier("single-color-mode")
                Text("多色打印")
                    .tag(PrintColorMode.multi)
                    .accessibilityIdentifier("multi-color-mode")
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("print-color-mode")

            if let referenceTotalG {
                LabeledContent(referenceTotalLabel, value: "\(decimalText(referenceTotalG)) g（仅供参考）")
                    .font(.callout)
            }

            ForEach(Array(model.state.rows.enumerated()), id: \.element.id) { index, row in
                allocationRow(index: index, row: row)
            }

            if model.state.hasDuplicateSpools {
                Label("同一任务不能重复选择同一卷耗材", systemImage: "exclamationmark.triangle.fill")
                    .font(.footnote)
                    .foregroundStyle(.red)
            }

            HStack {
                if model.state.mode == .multi {
                    Button {
                        model.state.addRow()
                    } label: {
                        Label("添加耗材", systemImage: "plus.circle")
                    }
                    .disabled(model.state.rows.count >= 16)
                    .buttonStyle(.borderless)
                    .accessibilityIdentifier("add-filament-allocation")
                    Text("已添加 \(model.state.rows.count)/16 卷")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("filament-allocation-count")
                }
                Spacer()
                Text("已填写合计：\(decimalText(model.state.subtotalG)) g")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .alert("切换为单色打印？", isPresented: $isConfirmingDiscard) {
            Button("取消", role: .cancel) {}
            Button("切换并丢弃其他行", role: .destructive) {
                model.state.setMode(.single, discardingExtraRows: true)
            }
        } message: {
            Text("切换后只保留第一卷耗材，其他已填写内容会被移除。")
        }
    }

    private var modeBinding: Binding<PrintColorMode> {
        Binding(
            get: { model.state.mode },
            set: { newMode in
                if !model.state.setMode(newMode) {
                    isConfirmingDiscard = true
                }
            }
        )
    }

    @ViewBuilder
    private func allocationRow(index: Int, row: FilamentAllocationDraft) -> some View {
        let quickSpools = cfsQuickSpools(for: row.id)
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(model.state.mode == .single ? "使用的耗材卷" : "颜色 \(index + 1)")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                if model.state.mode == .multi, model.state.rows.count > 1 {
                    Button(role: .destructive) {
                        model.state.removeRow(id: row.id)
                    } label: {
                        Image(systemName: "minus.circle")
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("删除颜色 \(index + 1)")
                    .accessibilityIdentifier("remove-filament-allocation-\(index)")
                }
            }

            if !quickSpools.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(quickSpools, id: \.spool.id) { entry in
                            let isSelected = row.spoolID == entry.spool.id
                            Button {
                                if let targetIndex = model.state.rows.firstIndex(where: { $0.id == row.id }) {
                                    model.state.rows[targetIndex].spoolID = isSelected ? nil : entry.spool.id
                                }
                            } label: {
                                HStack(spacing: 6) {
                                    Circle()
                                        .fill(Color(hex: entry.spool.colorHex))
                                        .frame(width: 10, height: 10)
                                        .overlay(Circle().stroke(.secondary.opacity(0.35)))
                                    Text("\(entry.slotName) · \(entry.spool.colorName)")
                                        .font(.caption.weight(.medium))
                                    Text("\(decimalText(entry.spool.remainingWeightG))g")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(
                                    isSelected ? Color.accentColor.opacity(0.16) : Color.secondary.opacity(0.1),
                                    in: Capsule()
                                )
                                .overlay {
                                    Capsule()
                                        .stroke(isSelected ? Color.accentColor : Color.clear, lineWidth: 1.5)
                                }
                            }
                            .buttonStyle(.borderless)
                        }
                    }
                }
            }

            Picker("耗材卷", selection: spoolSelectionBinding(for: row.id)) {
                Text("请选择耗材卷").tag(nil as UUID?)
                ForEach(availableSpools(for: row.id)) { spool in
                    Text(spoolLabel(spool)).tag(spool.id as UUID?)
                }
            }
            .pickerStyle(.menu)
            .accessibilityIdentifier("filament-allocation-spool-\(index)")

            DecimalField("该卷用量（g）", text: weightTextBinding(for: row.id))
                .accessibilityIdentifier("filament-allocation-weight-\(index)")
        }
        .padding(12)
        .background(.quaternary.opacity(0.45), in: .rect(cornerRadius: 12))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("filament-allocation-row-\(index)")
    }

    private func spoolSelectionBinding(for rowID: UUID) -> Binding<UUID?> {
        Binding(
            get: {
                model.state.rows.first(where: { $0.id == rowID })?.spoolID
            },
            set: { newValue in
                guard let index = model.state.rows.firstIndex(where: { $0.id == rowID }) else { return }
                model.state.rows[index].spoolID = newValue
            }
        )
    }

    private func weightTextBinding(for rowID: UUID) -> Binding<String> {
        Binding(
            get: {
                model.state.rows.first(where: { $0.id == rowID })?.weightText ?? ""
            },
            set: { newValue in
                guard let index = model.state.rows.firstIndex(where: { $0.id == rowID }) else { return }
                model.state.rows[index].weightText = newValue
            }
        )
    }

    private func cfsQuickSpools(for rowID: UUID) -> [(slotName: String, spool: FilamentSpoolModel)] {
        availableSpools(for: rowID)
            .compactMap { spool -> (slotName: String, spool: FilamentSpoolModel)? in
                guard let slotName = slotNamesBySpoolID[spool.id] else { return nil }
                return (slotName: slotName, spool: spool)
            }
            .sorted { $0.slotName < $1.slotName }
    }

    private func availableSpools(for rowID: UUID) -> [FilamentSpoolModel] {
        let selectedElsewhere = Set(model.state.rows.compactMap { row in
            row.id == rowID ? nil : row.spoolID
        })
        return spools.filter { !selectedElsewhere.contains($0.id) }
    }

    private func spoolLabel(_ spool: FilamentSpoolModel) -> String {
        let prefix = slotNamesBySpoolID[spool.id].map { "[\($0)] " } ?? ""
        return "\(prefix)\(spool.brand) · \(spool.materialType.rawValue) · \(spool.colorName) · 剩余 \(decimalText(spool.remainingWeightG)) g"
    }

    private func decimalText(_ value: Decimal) -> String {
        DecimalFormatting.plainString(value)
    }
}
