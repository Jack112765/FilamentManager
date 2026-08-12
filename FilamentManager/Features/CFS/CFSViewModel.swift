import Foundation
import Observation

struct CFSSlotDisplay: Identifiable {
    let slotIndex: Int
    let assignment: CFSSlotAssignmentModel?
    let spool: FilamentSpoolModel?
    var id: Int { slotIndex }
    var name: String { "A\(slotIndex + 1)" }
}

@MainActor
@Observable
final class CFSViewModel {
    private let service: CFSSlotService
    private let inventory: InventoryRepository
    var slots: [CFSSlotDisplay] = []
    var eligibleSpools: [FilamentSpoolModel] = []
    var errorMessage: String?

    init(service: CFSSlotService, inventory: InventoryRepository) {
        self.service = service
        self.inventory = inventory
        refresh()
    }

    func refresh() {
        do {
            let assignments = try service.assignments()
            eligibleSpools = try inventory.activeSpools()
                .filter { $0.status != .empty && $0.status != .archived }
            slots = (0...3).map { slotIndex in
                let assignment = assignments.first { $0.slotIndex == slotIndex }
                let spool = eligibleSpools.first { $0.id == assignment?.spoolID }
                return CFSSlotDisplay(slotIndex: slotIndex, assignment: assignment, spool: spool)
            }
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func assign(spoolID: UUID, slotIndex: Int) throws {
        try service.assign(spoolID: spoolID, to: slotIndex, operationID: UUID())
        refresh()
    }

    func unassign(slotIndex: Int) throws {
        try service.unassign(slotIndex: slotIndex, operationID: UUID())
        refresh()
    }
}
