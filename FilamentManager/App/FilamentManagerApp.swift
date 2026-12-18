#if os(macOS)
import AppKit
#endif
import SwiftData
import SwiftUI

@main
struct FilamentManagerApp: App {
    @State private var dependencies: AppDependencies
    private let isUITesting: Bool
#if os(iOS)
    @Environment(\.scenePhase) private var scenePhase
#endif

    init() {
#if DEBUG
        isUITesting = ProcessInfo.processInfo.arguments.contains("-ui-testing")
#else
        isUITesting = false
#endif
        do {
            let dependencies = try isUITesting
                ? AppDependencies.makeInMemory()
                : AppDependencies.makeDefault()
#if DEBUG
            if ProcessInfo.processInfo.arguments.contains("-ui-testing-screenshot-review")
                || ProcessInfo.processInfo.arguments.contains("-ui-testing-manual-job") {
                try Self.seedScreenshotReviewFixture(in: dependencies)
            }
#endif
            _dependencies = State(initialValue: dependencies)
        } catch {
            fatalError("无法创建本地数据库：\(error)")
        }
    }

#if DEBUG
    private static func seedScreenshotReviewFixture(in dependencies: AppDependencies) throws {
        let colors = [("黑色", "#111111"), ("红色", "#E53935")]
        for (index, color) in colors.enumerated() {
            _ = try dependencies.inventoryRepository.createSpool(
                SpoolDraft(
                    brand: "测试耗材 \(index + 1)",
                    productLine: "PLA",
                    materialType: .pla,
                    colorName: color.0,
                    colorHex: color.1,
                    diameterMM: 1.75,
                    densityGPerCM3: 1.24,
                    nominalNetWeightG: 1_000,
                    remainingWeightG: 1_000,
                    emptySpoolWeightG: nil,
                    lotNumber: "",
                    notes: ""
                ),
                operationID: UUID()
            )
        }
    }
#endif

    var body: some Scene {
        WindowGroup("耗材管家", id: "main") {
            RootView(dependencies: dependencies)
                .modelContainer(dependencies.modelContainer)
                .task {
                    if !isUITesting {
                        dependencies.startServices()
                    }
                }
#if os(iOS)
                .onChange(of: scenePhase) { _, phase in
                    guard !isUITesting else { return }
                    if phase == .active {
                        dependencies.startServices()
                    } else {
                        dependencies.stopServices()
                    }
                }
#endif
        }

#if os(macOS)
        MenuBarExtra("耗材管家", systemImage: "shippingbox") {
            MacMenuBarContent(dependencies: dependencies)
        }
#endif
    }
}

#if os(macOS)
private struct MacMenuBarContent: View {
    @Environment(\.openWindow) private var openWindow
    let dependencies: AppDependencies

    var body: some View {
        Label(
            dependencies.syncCoordinator.statusText,
            systemImage: dependencies.peerSession.connectedPeers.isEmpty
                ? "network.slash"
                : "network"
        )
        if let printer = Optional(dependencies.printerController) {
            Label(
                printer.statusText,
                systemImage: printer.isConnected ? "printer.fill" : "printer"
            )
        }
        Divider()
        Button("一键同步 CFS") {
            Task { @MainActor in
                let vm = CFSViewModel(
                    service: dependencies.cfsSlotService,
                    inventory: dependencies.inventoryRepository,
                    printerController: dependencies.printerController
                )
                if await vm.performOneClickSync() {
                    dependencies.notifyLocalDataChanged()
                }
            }
        }
        .disabled(dependencies.printerController.isBusy)
        Button("打开主窗口") {
            openWindow(id: "main")
            NSApp.activate(ignoringOtherApps: true)
        }
        Button("刷新配对码") {
            dependencies.pairingService.refreshCode()
        }
        Divider()
        Button("退出耗材管家") {
            NSApplication.shared.terminate(nil)
        }
    }
}
#endif
