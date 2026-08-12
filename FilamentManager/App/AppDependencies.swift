import Foundation
import Observation
import SwiftData
#if os(iOS)
import UIKit
#endif

@MainActor
@Observable
final class AppDependencies {
    let modelContainer: ModelContainer
    let inventoryRepository: InventoryRepository
    let templateRepository: TemplateRepository
    let jobRepository: JobRepository
    let operationRepository: OperationRepository
    let cfsSlotService: CFSSlotService
    let pairingService: PairingService
    let peerSession: PeerSession
    let syncEngine: SyncEngine
    let syncCoordinator: LANSyncCoordinator
    let printerController: PrinterConnectionController?
#if os(macOS)
    let hubAdvertiser: MacHubAdvertiser
#else
    let hubBrowser: MobileHubBrowser
#endif
    private var servicesStarted = false

    private init(modelContainer: ModelContainer) {
        self.modelContainer = modelContainer
        let context = modelContainer.mainContext
        inventoryRepository = InventoryRepository(context: context)
        templateRepository = TemplateRepository(context: context)
        jobRepository = JobRepository(context: context)
        operationRepository = OperationRepository(context: context)
        cfsSlotService = CFSSlotService(context: context)
        pairingService = PairingService()
        let displayName: String
#if os(macOS)
        displayName = Host.current().localizedName ?? "耗材管家 Mac"
#else
        displayName = UIDevice.current.name
#endif
        peerSession = PeerSession(displayName: displayName)
#if os(macOS)
        syncEngine = SyncEngine(role: .hub, context: context, deviceID: DeviceIdentity.current)
        hubAdvertiser = MacHubAdvertiser(peerSession: peerSession)
        printerController = PrinterConnectionController(
            jobs: jobRepository,
            inventory: inventoryRepository,
            slots: cfsSlotService
        )
        syncCoordinator = LANSyncCoordinator(
            role: .hub,
            peerSession: peerSession,
            pairing: pairingService,
            engine: syncEngine
        )
#else
        syncEngine = SyncEngine(role: .client, context: context, deviceID: DeviceIdentity.current)
        hubBrowser = MobileHubBrowser(peerSession: peerSession)
        printerController = nil
        syncCoordinator = LANSyncCoordinator(
            role: .client,
            peerSession: peerSession,
            pairing: pairingService,
            engine: syncEngine
        )
        hubBrowser.onHubFound = { [weak browser = hubBrowser, weak pairing = pairingService] hub in
            guard pairing?.savedHubToken(hubName: hub.peerID.displayName) != nil else { return }
            browser?.connect(hub)
        }
#endif
    }

    static func makeDefault() throws -> AppDependencies {
        AppDependencies(modelContainer: try ModelContainerFactory.makeDiskBacked())
    }

    static func makeInMemory() throws -> AppDependencies {
        AppDependencies(modelContainer: try ModelContainerFactory.makeInMemory())
    }

    func startServices() {
        guard !servicesStarted else { return }
        servicesStarted = true
#if os(macOS)
        hubAdvertiser.start()
        if let printerController, !printerController.host.isEmpty {
            Task { await printerController.connect() }
        }
#else
        hubBrowser.start()
        syncCoordinator.startAutomaticSync()
#endif
    }

    func stopServices() {
        guard servicesStarted else { return }
        servicesStarted = false
#if os(macOS)
        hubAdvertiser.stop()
        printerController?.disconnect()
#else
        hubBrowser.stop()
        syncCoordinator.stopAutomaticSync()
#endif
        peerSession.disconnect()
    }
}
