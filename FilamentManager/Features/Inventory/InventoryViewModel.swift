import Foundation
import Observation

enum InventoryStatusFilter: Sendable {
    case all
    case available
    case depleted
}

@MainActor
@Observable
final class InventoryViewModel {
    private let inventory: InventoryRepository
    private let templatesRepository: TemplateRepository
    private let slotsService: CFSSlotService

    var spools: [FilamentSpoolModel] = []
    var templates: [FilamentTemplateModel] = []
    var searchText = ""
    var materialFilter: MaterialType?
    var statusFilter: InventoryStatusFilter = .all
    var errorMessage: String?
    private var slotNamesBySpoolID: [UUID: String] = [:]

    init(
        inventory: InventoryRepository,
        templates: TemplateRepository,
        slots: CFSSlotService
    ) {
        self.inventory = inventory
        templatesRepository = templates
        slotsService = slots
    }

    var filteredSpools: [FilamentSpoolModel] {
        spools.filter { spool in
            let matchesStatus = switch statusFilter {
            case .all: true
            case .available: spool.status != .empty
            case .depleted: spool.status == .empty
            }
            let matchesMaterial = materialFilter == nil || spool.materialType == materialFilter
            let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
            let matchesSearch = query.isEmpty || [
                spool.brand,
                spool.productLine,
                spool.materialType.rawValue,
                spool.colorName
            ].contains { $0.localizedCaseInsensitiveContains(query) }
            return matchesStatus && matchesMaterial && matchesSearch
        }
    }

    var availableFilteredSpools: [FilamentSpoolModel] {
        filteredSpools.filter { $0.status != .empty }
    }

    var depletedFilteredSpools: [FilamentSpoolModel] {
        filteredSpools.filter { $0.status == .empty }
    }

    func refresh() {
        do {
            spools = try inventory.activeSpools()
            templates = try templatesRepository.activeTemplates()
            slotNamesBySpoolID = [:]
            for assignment in try slotsService.assignments() {
                if let spoolID = assignment.spoolID {
                    slotNamesBySpoolID[spoolID] = "A\(assignment.slotIndex + 1)"
                }
            }
            errorMessage = nil
        } catch {
            errorMessage = "读取库存失败：\(error.localizedDescription)"
        }
    }

    func create(_ draft: SpoolDraft) throws {
        _ = try inventory.createSpool(draft, operationID: UUID())
        refresh()
    }

    func update(spoolID: UUID, draft: SpoolDraft) throws {
        try inventory.replaceSpool(id: spoolID, with: draft, operationID: UUID())
        refresh()
    }

    func slotName(for spoolID: UUID) -> String? {
        slotNamesBySpoolID[spoolID]
    }

    func calibrate(spoolID: UUID, netWeightG: Decimal) throws {
        try inventory.calibrate(id: spoolID, netWeightG: netWeightG, operationID: UUID())
        refresh()
    }

    func markDepleted(spoolID: UUID) throws {
        try inventory.markDepleted(id: spoolID, operationID: UUID())
        refresh()
    }

    func archive(spoolID: UUID) throws {
        try inventory.archive(id: spoolID, operationID: UUID())
        refresh()
    }
}
