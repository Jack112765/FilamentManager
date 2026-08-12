import SwiftData

enum ModelContainerFactory {
    static let schema = Schema([
        FilamentSpoolModel.self,
        FilamentTemplateModel.self,
        PrinterModel.self,
        CFSSlotAssignmentModel.self,
        PrintJobModel.self,
        JobFilamentUsageModel.self,
        InventoryOperationModel.self
    ])

    static func makeDiskBacked() throws -> ModelContainer {
        let configuration = ModelConfiguration(
            "FilamentManager",
            schema: schema,
            isStoredInMemoryOnly: false
        )
        return try ModelContainer(for: schema, configurations: [configuration])
    }

    static func makeInMemory() throws -> ModelContainer {
        let configuration = ModelConfiguration(
            "FilamentManagerTests",
            schema: schema,
            isStoredInMemoryOnly: true
        )
        return try ModelContainer(for: schema, configurations: [configuration])
    }
}

