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
            sources: [
                "Domain/DomainRulesTests.swift",
                "Domain/FilamentColorPresetTests.swift",
                "LANSync/SyncCoreTests.swift",
                "K2Integration/MoonrakerCoreTests.swift"
            ]
        )
    ]
)
