// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "FilamentManagerCore",
    platforms: [.macOS(.v26)],
    products: [
        .library(name: "FilamentManagerCore", targets: ["FilamentManagerCore"])
    ],
    targets: [
        .target(
            name: "FilamentManagerCore",
            path: "FilamentManager",
            exclude: [
                "App",
                "Features",
                "Persistence",
                "Resources",
                "Security",
                "FilamentManagerTests",
                "FilamentManagerUITests",
                "Info.plist",
                "K2Integration/K2LANDiscovery.swift",
                "K2Integration/K2ReadOnlyService.swift",
                "K2Integration/MoonrakerHTTPClient.swift",
                "K2Integration/PrinterConnectionController.swift",
                "K2Integration/UnsupportedCFSProvider.swift",
                "LANSync/LANSyncCoordinator.swift",
                "LANSync/MacHubAdvertiser.swift",
                "LANSync/MobileHubBrowser.swift",
                "LANSync/PairingService.swift",
                "LANSync/PeerSession.swift",
                "LANSync/SyncEngine.swift"
            ],
            sources: [
                "Domain",
                "K2Integration/PrinterProtocols.swift",
                "K2Integration/MoonrakerDTOs.swift",
                "K2Integration/ReadOnlyEndpointPolicy.swift",
                "LANSync/SyncDTOs.swift",
                "LANSync/SyncEnvelope.swift",
                "LANSync/SyncChunker.swift",
                "LANSync/PairingCode.swift"
            ]
        ),
        .testTarget(
            name: "FilamentManagerCoreTests",
            dependencies: ["FilamentManagerCore"],
            path: "FilamentManager/FilamentManagerTests",
            exclude: [
                "AppSmokeTests.swift",
                "CFSSlotServiceTests.swift",
                "Jobs",
                "LANSync/SyncEngineTests.swift",
                "Performance",
                "Persistence"
            ],
            sources: [
                "Domain/DomainRulesTests.swift",
                "Domain/FilamentColorPresetTests.swift",
                "LANSync/SyncCoreTests.swift",
                "K2Integration/MoonrakerCoreTests.swift"
            ]
        )
    ]
)
