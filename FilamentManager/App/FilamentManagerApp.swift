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
            _dependencies = State(
                initialValue: try isUITesting
                    ? AppDependencies.makeInMemory()
                    : AppDependencies.makeDefault()
            )
        } catch {
            fatalError("无法创建本地数据库：\(error)")
        }
    }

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
