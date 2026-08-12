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
            Label(
                dependencies.syncCoordinator.statusText,
                systemImage: dependencies.peerSession.connectedPeers.isEmpty
                    ? "network.slash"
                    : "network"
            )
            if let printer = dependencies.printerController {
                Label(
                    printer.statusText,
                    systemImage: printer.isConnected ? "printer.fill" : "printer"
                )
            }
        }
#endif
    }
}
