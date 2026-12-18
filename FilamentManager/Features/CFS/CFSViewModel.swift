import Foundation
import Observation

struct CFSSyncSummary: Equatable, Sendable {
    let unchangedCount: Int
    let matchedExistingCount: Int
    let createdSpoolCount: Int
    let unassignedEmptyCount: Int

    var message: String {
        if matchedExistingCount == 0 && createdSpoolCount == 0 && unassignedEmptyCount == 0 {
            return "A1–A4 已与打印机 CFS 最新状态完全一致"
        }
        var changes: [String] = []
        if matchedExistingCount > 0 {
            changes.append("匹配库存 \(matchedExistingCount) 卷")
        }
        if createdSpoolCount > 0 {
            changes.append("新建入库 \(createdSpoolCount) 卷")
        }
        if unassignedEmptyCount > 0 {
            changes.append("解绑空槽 \(unassignedEmptyCount) 个")
        }
        return "同步完成：" + changes.joined(separator: "、")
    }
}

struct CFSSlotDisplay: Identifiable {
    let slotIndex: Int
    let assignment: CFSSlotAssignmentModel?
    let spool: FilamentSpoolModel?
    let externalSlot: ExternalCFSSlot?
    let suggestedSpool: FilamentSpoolModel?
    var id: Int { slotIndex }
    var name: String { "A\(slotIndex + 1)" }

    var isMatchingExternal: Bool {
        guard let spool, let ext = externalSlot, ext.isPresent else { return false }
        let materialMatched = ext.material.map {
            !$0.isEmpty && spool.materialType.rawValue.caseInsensitiveCompare($0) == .orderedSame
        } ?? true
        let colorMatched = ext.colorHex.map {
            (K2CFSParser.colorDistanceSquared(spool.colorHex, $0) ?? Int.max) <= 6_000
        } ?? true
        return materialMatched && colorMatched
    }
}

@MainActor
@Observable
final class CFSViewModel {
    private let service: CFSSlotService
    private let inventory: InventoryRepository
    private let printerController: PrinterConnectionController?
    var slots: [CFSSlotDisplay] = []
    var eligibleSpools: [FilamentSpoolModel] = []
    var externalTelemetry: CFSBoxTelemetry?
    var lastSyncSummary: String?
    var isSyncingCFS = false
    var errorMessage: String?

    init(
        service: CFSSlotService,
        inventory: InventoryRepository,
        printerController: PrinterConnectionController? = nil
    ) {
        self.service = service
        self.inventory = inventory
        self.printerController = printerController
    }

    var hasPendingSuggestions: Bool {
        slots.contains { $0.spool == nil && $0.suggestedSpool != nil }
    }

    func refresh(externalAvailability: CFSAvailability? = nil) {
        do {
            let assignments = try service.assignments()
            eligibleSpools = try inventory.activeSpools()
                .filter { $0.status != .empty && $0.status != .archived }

            let availability = externalAvailability ?? printerController?.cfsAvailability ?? .unsupported
            let telemetry: CFSBoxTelemetry? = if case .verified(let value) = availability {
                value
            } else {
                nil
            }
            externalTelemetry = telemetry

            let reservedSpoolIDs = Set(assignments.compactMap(\.spoolID))
            var suggestedSpoolIDs = Set<UUID>()

            slots = (0...3).map { slotIndex in
                let assignment = assignments.first { $0.slotIndex == slotIndex }
                let spool = eligibleSpools.first { $0.id == assignment?.spoolID }
                let extSlot = telemetry?.slots.first { $0.slotIndex == slotIndex }
                let display = CFSSlotDisplay(
                    slotIndex: slotIndex,
                    assignment: assignment,
                    spool: spool,
                    externalSlot: extSlot,
                    suggestedSpool: nil
                )
                let suggested = findSuggestedSpool(
                    for: extSlot,
                    boundSpool: spool,
                    isMatchingExternal: display.isMatchingExternal,
                    assignments: assignments,
                    reservedSpoolIDs: reservedSpoolIDs,
                    suggestedSpoolIDs: suggestedSpoolIDs
                )
                if let suggested {
                    suggestedSpoolIDs.insert(suggested.id)
                }
                return CFSSlotDisplay(
                    slotIndex: slotIndex,
                    assignment: assignment,
                    spool: spool,
                    externalSlot: extSlot,
                    suggestedSpool: suggested
                )
            }
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func assign(
        spoolID: UUID,
        slotIndex: Int,
        source: AssignmentSource = .manual,
        externalRFID: String? = nil
    ) throws {
        try service.assign(
            spoolID: spoolID,
            to: slotIndex,
            operationID: UUID(),
            source: source,
            externalRFID: externalRFID
        )
        refresh()
    }

    func unassign(slotIndex: Int) throws {
        try service.unassign(slotIndex: slotIndex, operationID: UUID())
        refresh()
    }

    @discardableResult
    func applySuggestedBindings() throws -> Int {
        var appliedCount = 0
        var usedSpoolIDs = Set(slots.compactMap { $0.spool?.id })
        for slot in slots where slot.spool == nil {
            guard let suggested = slot.suggestedSpool,
                  !usedSpoolIDs.contains(suggested.id)
            else { continue }
            let rfid = slot.externalSlot?.rfid
            try service.assign(
                spoolID: suggested.id,
                to: slot.slotIndex,
                operationID: UUID(),
                source: rfid == nil ? .manual : .rfidSuggestion,
                externalRFID: rfid
            )
            usedSpoolIDs.insert(suggested.id)
            appliedCount += 1
        }
        refresh()
        return appliedCount
    }

    func createSpoolAndAssign(
        for externalSlot: ExternalCFSSlot,
        brand: String = "K2 检测耗材",
        nominalWeightG: Decimal = 1_000
    ) throws {
        let spool = try createSpool(for: externalSlot, brand: brand, nominalWeightG: nominalWeightG)
        try service.assign(
            spoolID: spool.id,
            to: externalSlot.slotIndex,
            operationID: UUID(),
            source: externalSlot.rfid == nil ? .manual : .rfidSuggestion,
            externalRFID: externalSlot.rfid
        )
        refresh()
    }

    @discardableResult
    func syncWithTelemetry(
        _ telemetry: CFSBoxTelemetry,
        defaultBrand: String = "CFS 同步耗材"
    ) throws -> CFSSyncSummary {
        let assignments = try service.assignments()
        let eligible = try inventory.activeSpools()
            .filter { $0.status != .empty && $0.status != .archived }
        let eligibleByID = Dictionary(uniqueKeysWithValues: eligible.map { ($0.id, $0) })
        let extBySlot = Dictionary(uniqueKeysWithValues: telemetry.slots.map { ($0.slotIndex, $0) })

        var lockedSpoolIDs = Set<UUID>()
        var lockedSlots = Set<Int>()
        var unchangedCount = 0

        // 阶段 1：锁定原位已与打印机一致的槽位，保留其原有库存卷绑定与校准克数。
        for slotIndex in 0...3 {
            guard let ext = extBySlot[slotIndex],
                  ext.isPresent,
                  let assignment = assignments.first(where: { $0.slotIndex == slotIndex }),
                  let currentSpoolID = assignment.spoolID,
                  let currentSpool = eligibleByID[currentSpoolID],
                  Self.matches(spool: currentSpool, external: ext, assignment: assignment)
            else { continue }
            lockedSpoolIDs.insert(currentSpoolID)
            lockedSlots.insert(slotIndex)
            unchangedCount += 1
        }

        // 阶段 2：清理打印机已为空槽的本地绑定；未原位匹配的耗材卷不锁死，供跨槽对调复用。
        var unassignedEmptyCount = 0
        for slotIndex in 0...3 where !lockedSlots.contains(slotIndex) {
            guard !(extBySlot[slotIndex]?.isPresent ?? false),
                  assignments.first(where: { $0.slotIndex == slotIndex })?.spoolID != nil
            else { continue }
            try service.unassign(slotIndex: slotIndex, operationID: UUID())
            unassignedEmptyCount += 1
        }

        // 阶段 3：为剩余在位槽位匹配现有库存卷或自动新建耗材入库并绑定。
        var matchedExistingCount = 0
        var createdSpoolCount = 0
        for slotIndex in 0...3 where !lockedSlots.contains(slotIndex) {
            guard let ext = extBySlot[slotIndex], ext.isPresent else { continue }

            let matched = findBestAvailableSpool(
                for: ext,
                eligibleSpools: eligible,
                assignments: assignments,
                excludedSpoolIDs: lockedSpoolIDs
            )

            if let matched {
                try service.assign(
                    spoolID: matched.id,
                    to: slotIndex,
                    operationID: UUID(),
                    source: ext.rfid == nil ? .manual : .rfidSuggestion,
                    externalRFID: ext.rfid
                )
                lockedSpoolIDs.insert(matched.id)
                matchedExistingCount += 1
            } else {
                let brand = ext.vendor ?? defaultBrand
                let created = try createSpool(
                    for: ext,
                    brand: brand,
                    nominalWeightG: 1_000,
                    note: "由 K2 CFS \(ext.name) 一键同步创建"
                )
                try service.assign(
                    spoolID: created.id,
                    to: slotIndex,
                    operationID: UUID(),
                    source: ext.rfid == nil ? .manual : .rfidSuggestion,
                    externalRFID: ext.rfid
                )
                lockedSpoolIDs.insert(created.id)
                createdSpoolCount += 1
            }
        }

        let summary = CFSSyncSummary(
            unchangedCount: unchangedCount,
            matchedExistingCount: matchedExistingCount,
            createdSpoolCount: createdSpoolCount,
            unassignedEmptyCount: unassignedEmptyCount
        )
        refresh(externalAvailability: .verified(telemetry))
        lastSyncSummary = summary.message
        return summary
    }

    @discardableResult
    func performOneClickSync() async -> Bool {
        guard !isSyncingCFS else { return false }
        guard let printerController else {
            errorMessage = "未配置打印机控制器"
            return false
        }
        isSyncingCFS = true
        defer { isSyncingCFS = false }
        do {
            let telemetry = try await printerController.ensureConnectedAndFetchCFS()
            _ = try syncWithTelemetry(telemetry)
            errorMessage = nil
            return true
        } catch {
            if AsyncCancellation.isCancellation(error) {
                return false
            }
            errorMessage = error.localizedDescription
            refresh()
            return false
        }
    }

    private func createSpool(
        for externalSlot: ExternalCFSSlot,
        brand: String,
        nominalWeightG: Decimal,
        note: String? = nil
    ) throws -> FilamentSpoolModel {
        let trimmedBrand = brand.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedBrand = trimmedBrand.isEmpty ? "CFS 同步耗材" : trimmedBrand
        let resolvedMaterialName = externalSlot.material?.trimmingCharacters(in: .whitespacesAndNewlines)
        let material = MaterialType(
            rawValue: (resolvedMaterialName?.isEmpty == false ? resolvedMaterialName! : "PLA")
        )
        let hex = externalSlot.colorHex ?? FilamentColorPreset.defaultPreset.hex
        let colorName = K2CFSParser.inferColorName(for: hex)
        let validWeight = nominalWeightG > 0 ? nominalWeightG : 1_000

        let draft = SpoolDraft(
            brand: resolvedBrand,
            productLine: "",
            materialType: material,
            colorName: colorName,
            colorHex: hex,
            diameterMM: 1.75,
            densityGPerCM3: material.defaultDensityGPerCM3,
            nominalNetWeightG: validWeight,
            remainingWeightG: validWeight,
            emptySpoolWeightG: nil,
            lotNumber: "",
            notes: note ?? "由 K2 CFS \(externalSlot.name) 检测创建"
        )
        return try inventory.createSpool(draft, operationID: UUID())
    }

    private static func matches(
        spool: FilamentSpoolModel,
        external: ExternalCFSSlot,
        assignment: CFSSlotAssignmentModel?
    ) -> Bool {
        if let rfid = external.rfid, !rfid.isEmpty, assignment?.externalRFID == rfid {
            return true
        }
        let materialMatched = external.material.map {
            !$0.isEmpty && spool.materialType.rawValue.caseInsensitiveCompare($0) == .orderedSame
        } ?? true
        let colorMatched = external.colorHex.map {
            (K2CFSParser.colorDistanceSquared(spool.colorHex, $0) ?? Int.max) <= 6_000
        } ?? true
        return materialMatched && colorMatched
    }

    private func findBestAvailableSpool(
        for externalSlot: ExternalCFSSlot,
        eligibleSpools: [FilamentSpoolModel],
        assignments: [CFSSlotAssignmentModel],
        excludedSpoolIDs: Set<UUID>
    ) -> FilamentSpoolModel? {
        if let rfid = externalSlot.rfid,
           !rfid.isEmpty,
           let matchedSpoolID = assignments.first(where: { $0.externalRFID == rfid })?.spoolID,
           !excludedSpoolIDs.contains(matchedSpoolID),
           let spool = eligibleSpools.first(where: { $0.id == matchedSpoolID }) {
            return spool
        }

        let candidates = eligibleSpools.filter { spool in
            guard !excludedSpoolIDs.contains(spool.id) else { return false }
            if let material = externalSlot.material, !material.isEmpty {
                return spool.materialType.rawValue.caseInsensitiveCompare(material) == .orderedSame
            }
            return true
        }

        guard let extColor = externalSlot.colorHex else { return nil }
        return candidates
            .compactMap { spool -> (FilamentSpoolModel, Int)? in
                guard let dist = K2CFSParser.colorDistanceSquared(spool.colorHex, extColor),
                      dist <= 12_000
                else { return nil }
                return (spool, dist)
            }
            .min(by: { $0.1 < $1.1 })?
            .0
    }

    private func findSuggestedSpool(
        for externalSlot: ExternalCFSSlot?,
        boundSpool: FilamentSpoolModel?,
        isMatchingExternal: Bool,
        assignments: [CFSSlotAssignmentModel],
        reservedSpoolIDs: Set<UUID>,
        suggestedSpoolIDs: Set<UUID>
    ) -> FilamentSpoolModel? {
        guard let externalSlot,
              externalSlot.isPresent,
              boundSpool == nil || !isMatchingExternal
        else { return nil }
        return findBestAvailableSpool(
            for: externalSlot,
            eligibleSpools: eligibleSpools,
            assignments: assignments,
            excludedSpoolIDs: reservedSpoolIDs.union(suggestedSpoolIDs)
        )
    }
}
