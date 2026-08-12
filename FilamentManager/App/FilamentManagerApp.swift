import SwiftData
import SwiftUI

@main
struct FilamentManagerApp: App {
    @State private var dependencies: AppDependencies
#if os(iOS)
    @Environment(\.scenePhase) private var scenePhase
#endif

    init() {
        do {
            _dependencies = State(initialValue: try AppDependencies.makeDefault())
        } catch {
            fatalError("无法创建本地数据库：\(error)")
        }
    }

    var body: some Scene {
        WindowGroup("耗材管家", id: "main") {
            RootView(dependencies: dependencies)
                .modelContainer(dependencies.modelContainer)
                .task {
                    dependencies.startServices()
                }
#if os(iOS)
                .onChange(of: scenePhase) { _, phase in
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
