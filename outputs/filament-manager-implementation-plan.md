# Filament Manager Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (- [ ]) syntax for tracking.

**Goal:** Build a native SwiftUI app for iOS 26, iPadOS 26, and macOS 26 that manages filament inventory, maps spools to a Creality K2 Combo CFS, imports read-only print status, and synchronizes through a Mac hub on the local network.

**Architecture:** One multiplatform Xcode project contains focused feature folders plus pure domain logic. Every device has a SwiftData store; the Mac store is authoritative, receives idempotent offline operations from iPhone/iPad, and is the only process that reads K2 status. MultipeerConnectivity provides encrypted LAN discovery and transport, while K2 access is isolated behind read-only Moonraker and Creality adapter protocols.

**Tech Stack:** Xcode 26, Swift 6, SwiftUI, SwiftData, Observation, URLSession, URLSessionWebSocketTask, MultipeerConnectivity, Security/Keychain, OSLog, XCTest, XCUITest.

## Global Constraints

- Deployment targets are exactly iOS 26, iPadOS 26, and macOS 26.
- The UI is Simplified Chinese first and uses a String Catalog for every user-facing string.
- Use only Apple frameworks; do not add third-party runtime dependencies.
- Do not enable CloudKit, iCloud containers, Supabase, analytics, or any internet service.
- The user accepts Xcode Personal Team signing and a seven-day reinstall cycle.
- Support exactly one Creality K2 Combo and one four-slot CFS in the first release.
- K2 integration is read-only: never call start, pause, resume, cancel, upload, delete, restart, shutdown, or arbitrary G-code APIs.
- Mac is the authoritative database, the LAN hub, and the only K2 listener.
- iPhone/iPad remain usable offline and synchronize only while the app is active.
- Never guess per-slot filament usage. Incomplete data creates a pending-confirmation job.
- Do not claim CFS auto-detection works until a real K2 response has been captured, sanitized, and covered by a fixture test.
- Keep files focused; avoid feature files larger than roughly 250 lines.
- Implement behavior test-first and commit after every task.

## File Structure

Create the following project shape. The Xcode project should use folder references/groups that match the filesystem:

~~~
FilamentManager/
├── FilamentManager.xcodeproj
├── App/
│   ├── FilamentManagerApp.swift
│   ├── AppDependencies.swift
│   ├── RootView.swift
│   └── PlatformRootView.swift
├── Domain/
│   ├── MaterialType.swift
│   ├── DomainEnums.swift
│   ├── FilamentMassCalculator.swift
│   ├── InventoryRules.swift
│   └── PrintDeductionPlanner.swift
├── Persistence/
│   ├── Models/
│   │   ├── FilamentSpoolModel.swift
│   │   ├── FilamentTemplateModel.swift
│   │   ├── PrinterModel.swift
│   │   ├── CFSSlotAssignmentModel.swift
│   │   ├── PrintJobModel.swift
│   │   ├── JobFilamentUsageModel.swift
│   │   └── InventoryOperationModel.swift
│   ├── ModelContainerFactory.swift
│   ├── InventoryRepository.swift
│   ├── JobRepository.swift
│   └── OperationRepository.swift
├── Features/
│   ├── Inventory/
│   │   ├── InventoryViewModel.swift
│   │   ├── InventoryListView.swift
│   │   ├── SpoolEditorView.swift
│   │   ├── SpoolDetailView.swift
│   │   └── CalibrationSheet.swift
│   ├── Templates/
│   │   ├── TemplateListView.swift
│   │   └── TemplateEditorView.swift
│   ├── CFS/
│   │   ├── CFSSlotService.swift
│   │   ├── CFSViewModel.swift
│   │   ├── CFSOverviewView.swift
│   │   └── SlotBindingSheet.swift
│   ├── Jobs/
│   │   ├── JobsViewModel.swift
│   │   ├── JobsListView.swift
│   │   └── JobConfirmationView.swift
│   └── Settings/
│       ├── SettingsView.swift
│       ├── PrinterSettingsView.swift
│       └── SyncSettingsView.swift
├── K2Integration/
│   ├── PrinterProtocols.swift
│   ├── MoonrakerDTOs.swift
│   ├── MoonrakerHTTPClient.swift
│   ├── MoonrakerWebSocketClient.swift
│   ├── UnsupportedCFSProvider.swift
│   ├── K2ReadOnlyService.swift
│   └── PrintJobImportCoordinator.swift
├── LANSync/
│   ├── SyncDTOs.swift
│   ├── SyncEnvelope.swift
│   ├── SyncChunker.swift
│   ├── Outbox.swift
│   ├── HubChangeLog.swift
│   ├── SyncEngine.swift
│   ├── PeerSession.swift
│   ├── MacHubAdvertiser.swift
│   ├── MobileHubBrowser.swift
│   ├── PairingService.swift
│   └── LANSyncCoordinator.swift
├── Security/
│   └── KeychainStore.swift
├── Resources/
│   ├── Localizable.xcstrings
│   └── Assets.xcassets
├── FilamentManagerTests/
│   ├── Domain/
│   ├── Persistence/
│   ├── K2Integration/
│   │   └── Fixtures/
│   └── LANSync/
├── FilamentManagerUITests/
│   └── CoreFlowsUITests.swift
└── README.md
~~~

---

### Task 1: Scaffold the multiplatform app and test targets

**Files:**
- Create: FilamentManager/FilamentManager.xcodeproj
- Create: FilamentManager/App/FilamentManagerApp.swift
- Create: FilamentManager/App/AppDependencies.swift
- Create: FilamentManager/App/RootView.swift
- Create: FilamentManager/App/PlatformRootView.swift
- Create: FilamentManager/Resources/Localizable.xcstrings
- Test: FilamentManager/FilamentManagerTests/AppSmokeTests.swift

**Interfaces:**
- Produces: AppDependencies.makeDefault() -> AppDependencies
- Produces: RootView(dependencies: AppDependencies)
- Produces: one shared FilamentManager scheme with macOS and iOS destinations

- [ ] **Step 1: Create the Xcode project**

Create a Multiplatform App named FilamentManager with SwiftUI and SwiftData enabled. Add unit-test and UI-test targets. Set Swift Language Version to Swift 6 and deployment targets to 26.0. Keep automatic signing enabled but do not hard-code a team ID.

- [ ] **Step 2: Add a failing smoke test**

~~~swift
import XCTest
@testable import FilamentManager

final class AppSmokeTests: XCTestCase {
    func testDefaultDependenciesCanBeCreated() throws {
        XCTAssertNoThrow(try AppDependencies.makeInMemory())
    }
}
~~~

- [ ] **Step 3: Run the test and verify the missing type failure**

Run:

~~~bash
xcodebuild -project FilamentManager/FilamentManager.xcodeproj -scheme FilamentManager -destination 'platform=macOS' test
~~~

Expected: compilation fails because AppDependencies does not exist.

- [ ] **Step 4: Add the minimal app shell**

Define AppDependencies as a struct with an in-memory constructor for tests and a default disk-backed constructor for the app. RootView should initially render a four-item selection shell named 库存, CFS, 任务, 设置. Use TabView on compact iOS and NavigationSplitView on macOS/regular-width iPad.

- [ ] **Step 5: Configure local-network declarations**

Add NSLocalNetworkUsageDescription with the Chinese explanation “用于发现并连接你自己的 Mac 同步中心和 K2 打印机。” Add the Bonjour service _filamenthub._tcp to NSBonjourServices. Do not request unrelated permissions.

- [ ] **Step 6: Run the smoke test**

Run the same xcodebuild command. Expected: PASS.

- [ ] **Step 7: Commit**

~~~bash
git add FilamentManager
git commit -m "chore: scaffold multiplatform filament manager"
~~~

---

### Task 2: Implement pure filament and deduction rules

**Files:**
- Create: FilamentManager/Domain/MaterialType.swift
- Create: FilamentManager/Domain/DomainEnums.swift
- Create: FilamentManager/Domain/FilamentMassCalculator.swift
- Create: FilamentManager/Domain/InventoryRules.swift
- Create: FilamentManager/Domain/PrintDeductionPlanner.swift
- Test: FilamentManager/FilamentManagerTests/Domain/FilamentMassCalculatorTests.swift
- Test: FilamentManager/FilamentManagerTests/Domain/PrintDeductionPlannerTests.swift

**Interfaces:**
- Produces: FilamentMassCalculator.grams(lengthMM:diameterMM:densityGPerCM3:) throws -> Decimal
- Produces: InventoryRules.validateCalibration(netWeightG:nominalWeightG:) -> CalibrationValidation
- Produces: PrintDeductionPlanner.plan(job:slotBindings:) -> DeductionPlan
- Produces: MaterialType, SpoolStatus, PrintJobStatus, DeductionState, ImportState

- [ ] **Step 1: Write failing mass-conversion tests**

~~~swift
func testOneMeterOfPLAAt175mmIsAbout2Point98Grams() throws {
    let grams = try FilamentMassCalculator.grams(
        lengthMM: 1000,
        diameterMM: 1.75,
        densityGPerCM3: 1.24
    )
    XCTAssertEqual(NSDecimalNumber(decimal: grams).doubleValue, 2.98, accuracy: 0.01)
}

func testRejectsNegativeLength() {
    XCTAssertThrowsError(
        try FilamentMassCalculator.grams(
            lengthMM: -1,
            diameterMM: 1.75,
            densityGPerCM3: 1.24
        )
    )
}
~~~

- [ ] **Step 2: Run tests and verify failure**

Run the Domain test class. Expected: missing FilamentMassCalculator.

- [ ] **Step 3: Implement the formula**

Use Decimal inputs and compute π × radius² × length / 1000 × density. Reject negative length, nonpositive diameter, and nonpositive density with typed FilamentCalculationError cases.

- [ ] **Step 4: Write failing deduction-plan tests**

Cover these exact cases: complete job with per-slot amounts and confirmed bindings returns automatic operations; total-only usage returns pendingConfirmation; cancelled/error returns pendingConfirmation; missing binding returns pendingConfirmation; any deduction larger than the spool balance returns pendingConfirmation.

- [ ] **Step 5: Implement the minimal planner**

DeductionPlan must be one of:

~~~swift
enum DeductionPlan: Equatable, Sendable {
    case automatic([PlannedDeduction])
    case pending(reason: PendingReason)
}
~~~

Do not split a total evenly across slots.

- [ ] **Step 6: Run Domain tests**

Expected: all Domain tests pass.

- [ ] **Step 7: Commit**

~~~bash
git add FilamentManager/Domain FilamentManager/FilamentManagerTests/Domain
git commit -m "feat: add filament mass and deduction rules"
~~~

---

### Task 3: Build the SwiftData schema and repositories

**Files:**
- Create: every file under FilamentManager/Persistence/Models listed in File Structure
- Create: FilamentManager/Persistence/ModelContainerFactory.swift
- Create: FilamentManager/Persistence/InventoryRepository.swift
- Create: FilamentManager/Persistence/JobRepository.swift
- Create: FilamentManager/Persistence/OperationRepository.swift
- Test: FilamentManager/FilamentManagerTests/Persistence/PersistenceTests.swift

**Interfaces:**
- Produces: ModelContainerFactory.makeDiskBacked() throws -> ModelContainer
- Produces: ModelContainerFactory.makeInMemory() throws -> ModelContainer
- Produces: @MainActor InventoryRepository
- Produces: @MainActor JobRepository
- Produces: @MainActor OperationRepository
- Consumes: enums and validation rules from Task 2

- [ ] **Step 1: Write failing persistence tests**

Create an in-memory container and verify: creating a spool persists all required fields; a soft-deleted spool is absent from active inventory; externalJobKey rejects or resolves duplicates; operationID is idempotent; one spool cannot have two active CFS slot assignments.

- [ ] **Step 2: Run tests and verify missing models**

Expected: compilation fails for the first missing model type.

- [ ] **Step 3: Implement focused SwiftData models**

Use @Model reference types. Persist every weight as Int64 milligrams and expose Decimal gram accessors at repository boundaries; reject values that overflow Int64. Put @Attribute(.unique) on operationID and externalJobKey. Store enum raw values, and expose typed computed properties that use safe fallback values when a future raw value is unknown.

- [ ] **Step 4: Implement repositories**

InventoryRepository must expose:

~~~swift
func activeSpools() throws -> [FilamentSpoolModel]
func createSpool(_ draft: SpoolDraft, operationID: UUID) throws -> FilamentSpoolModel
func updateSpool(id: UUID, patch: SpoolPatch, operationID: UUID) throws
func calibrate(id: UUID, netWeightG: Decimal, operationID: UUID) throws
func archive(id: UUID, operationID: UUID) throws
~~~

Each mutating function creates exactly one InventoryOperationModel in the same ModelContext save.

- [ ] **Step 5: Run persistence tests**

Expected: all Persistence tests pass without using a disk store.

- [ ] **Step 6: Commit**

~~~bash
git add FilamentManager/Persistence FilamentManager/FilamentManagerTests/Persistence
git commit -m "feat: add local inventory persistence"
~~~

---

### Task 4: Build inventory, templates, and calibration UI

**Files:**
- Create: all files under FilamentManager/Features/Inventory
- Create: all files under FilamentManager/Features/Templates
- Modify: FilamentManager/App/RootView.swift
- Test: FilamentManager/FilamentManagerTests/InventoryViewModelTests.swift
- Test: FilamentManager/FilamentManagerUITests/CoreFlowsUITests.swift

**Interfaces:**
- Produces: @MainActor @Observable InventoryViewModel
- Produces: SpoolEditorView.Mode.create and .edit(UUID)
- Consumes: InventoryRepository and SwiftData models from Task 3

- [ ] **Step 1: Write failing view-model tests**

Verify loading sorts active spools by updatedAt descending, search matches brand/product line/material/color, template selection populates defaults, and calibration displays the exact old/new/delta values before saving.

- [ ] **Step 2: Implement InventoryViewModel**

The view model owns search text, selected material filter, loading/error state, and editor presentation. It delegates every persistence mutation to InventoryRepository and maps errors to concise Chinese messages.

- [ ] **Step 3: Build inventory screens**

InventoryListView shows color swatch, brand/product line, material, remaining grams, percentage, and CFS badge. SpoolEditorView validates required brand, material, color name, nominal weight greater than zero, remaining weight at least zero, diameter greater than zero, and density greater than zero.

- [ ] **Step 4: Build template screens**

Allow create/edit/delete of local templates containing brand, series, material, diameter, density, nominal net weight, and optional empty-spool weight. Template selection copies values into a new spool draft and never links the spool to future template edits.

- [ ] **Step 5: Build calibration flow**

CalibrationSheet has two modes: enter net filament weight directly, or enter total measured weight and subtract the saved empty-spool weight. Show a confirmation before saving. Values below zero are rejected; values above nominal weight show a warning but may be confirmed.

- [ ] **Step 6: Add and run UI tests**

Launch with an in-memory store and deterministic seed data. Test creating a template, creating a spool from it, opening details, and calibrating remaining weight.

- [ ] **Step 7: Commit**

~~~bash
git add FilamentManager/Features/Inventory FilamentManager/Features/Templates FilamentManager/App/RootView.swift FilamentManager/FilamentManagerTests FilamentManager/FilamentManagerUITests
git commit -m "feat: add inventory and calibration flows"
~~~

---

### Task 5: Implement four-slot CFS binding

**Files:**
- Create: all files under FilamentManager/Features/CFS
- Test: FilamentManager/FilamentManagerTests/CFSSlotServiceTests.swift

**Interfaces:**
- Produces: @MainActor CFSSlotService.assign(spoolID: UUID, to slotIndex: Int, operationID: UUID) throws
- Produces: @MainActor CFSSlotService.unassign(slotIndex: Int, operationID: UUID) throws
- Produces: @MainActor @Observable CFSViewModel
- Consumes: InventoryRepository and CFSSlotAssignmentModel

- [ ] **Step 1: Write failing slot-rule tests**

Test valid indexes 0 through 3, reject every other index, move a spool from its previous slot when it is assigned elsewhere, replace an occupied slot only after explicit confirmation, and never allow an archived/empty spool to bind.

- [ ] **Step 2: Implement CFSSlotService**

All assignment changes and their InventoryOperationModel must save atomically. Store source as manual or rfidSuggestion and confidence as confirmed or needsConfirmation.

- [ ] **Step 3: Build CFS UI**

CFSOverviewView always shows A1, A2, A3, A4. Each slot displays unbound, confirmed binding, or needs-confirmation state. SlotBindingSheet lists eligible active spools and provides an explicit replacement confirmation.

- [ ] **Step 4: Run tests**

Expected: all CFS service tests pass.

- [ ] **Step 5: Commit**

~~~bash
git add FilamentManager/Features/CFS FilamentManager/FilamentManagerTests/CFSSlotServiceTests.swift
git commit -m "feat: add CFS slot binding"
~~~

---

### Task 6: Implement the read-only K2/Moonraker adapter

**Files:**
- Create: FilamentManager/K2Integration/PrinterProtocols.swift
- Create: FilamentManager/K2Integration/MoonrakerDTOs.swift
- Create: FilamentManager/K2Integration/MoonrakerHTTPClient.swift
- Create: FilamentManager/K2Integration/MoonrakerWebSocketClient.swift
- Create: FilamentManager/K2Integration/UnsupportedCFSProvider.swift
- Create: FilamentManager/K2Integration/K2ReadOnlyService.swift
- Test: FilamentManager/FilamentManagerTests/K2Integration/MoonrakerDecodingTests.swift
- Test: FilamentManager/FilamentManagerTests/K2Integration/MoonrakerReadOnlyTests.swift
- Create: FilamentManager/FilamentManagerTests/K2Integration/Fixtures/printer-info.json
- Create: FilamentManager/FilamentManagerTests/K2Integration/Fixtures/print-stats.json

**Interfaces:**
- Produces: PrinterStatusProviding, PrintJobProviding, CFSStatusProviding
- Produces: actor K2ReadOnlyService
- Produces: AsyncThrowingStream<PrinterSnapshot, Error>
- Consumes: URLSession and port 4408 configuration

- [ ] **Step 1: Define protocols before transport**

~~~swift
protocol PrinterStatusProviding: Sendable {
    func verifyConnection() async throws -> PrinterCapabilities
    func statusUpdates() async -> AsyncThrowingStream<PrinterSnapshot, Error>
}

protocol CFSStatusProviding: Sendable {
    func currentSlots() async throws -> [ExternalCFSSlot]
}
~~~

UnsupportedCFSProvider returns an empty unsupported result, not fabricated data.

- [ ] **Step 2: Write fixture decoding tests**

Fixtures must cover ready printer info, printing/complete/cancelled/error states, missing optional fields, unknown extra fields, and filament_used in millimeters.

- [ ] **Step 3: Implement safe DTO decoding**

Decode only documented standard fields. Map unknown job state strings to unknown. Never make Codable decoding fail because an optional field or unknown JSON field is present.

- [ ] **Step 4: Write a failing read-only request audit**

Inject a URLProtocol recorder. Allow GET /printer/info, GET /printer/objects/list, and GET or POST /printer/objects/query; for POST, require a body containing only the objects query. Reject every other HTTP method/path. Inspect every JSON-RPC method sent over the mock websocket and allow only printer.info, printer.objects.list, printer.objects.query, printer.objects.subscribe, and server.connection.identify.

- [ ] **Step 5: Implement HTTP and WebSocket clients**

Use URLSession for GET requests and URLSessionWebSocketTask for ws://host:4408/websocket. Verify available objects before subscribing. Reconnect with bounded exponential backoff of 1, 2, 4, 8, then 15 seconds while the Mac app is active. Cancel cleanly on app termination or settings change.

- [ ] **Step 6: Keep Creality CFS behind a hard boundary**

Do not add a production Creality CFS decoder without real sanitized K2 fixture data. Expose unsupported status so manual slot binding remains fully usable.

- [ ] **Step 7: Run K2 tests and commit**

~~~bash
git add FilamentManager/K2Integration FilamentManager/FilamentManagerTests/K2Integration
git commit -m "feat: add read-only K2 status adapter"
~~~

---

### Task 7: Import print jobs and apply safe deductions

**Files:**
- Create: FilamentManager/K2Integration/PrintJobImportCoordinator.swift
- Create: all files under FilamentManager/Features/Jobs
- Test: FilamentManager/FilamentManagerTests/K2Integration/PrintJobImportCoordinatorTests.swift

**Interfaces:**
- Produces: actor PrintJobImportCoordinator.start() async
- Produces: actor PrintJobImportCoordinator.stop() async
- Produces: @MainActor @Observable JobsViewModel
- Consumes: K2ReadOnlyService, JobRepository, InventoryRepository, PrintDeductionPlanner

- [ ] **Step 1: Write failing coordinator tests**

Use an AsyncStream test provider. Verify printing to complete imports once; repeated complete events do not duplicate; complete with trusted per-slot usage applies one operation per slot; total-only usage stays pending; cancelled/error stays pending; missing binding stays pending; insufficient balance stays pending.

- [ ] **Step 2: Implement stable external job keys**

Create externalJobKey with CryptoKit SHA256 over the UTF-8 string made from printer UUID, normalized filename, and captured UTC start timestamp joined by line-feed characters. Persist the start timestamp when the first printing state arrives so reconnects reuse the same input.

- [ ] **Step 3: Implement coordinator state handling**

The Mac-only coordinator observes read-only status and writes through repositories on MainActor. It must not infer completion from idle_timeout; use print_stats.state. Preserve the task even if usage is unavailable.

- [ ] **Step 4: Build Jobs UI**

JobsListView contains Current, Needs Confirmation, and Recent sections. JobConfirmationView lets the user select bound spool(s) and enter actual grams. Confirmation creates idempotent deduction operations and updates the job import state.

- [ ] **Step 5: Run tests and commit**

~~~bash
git add FilamentManager/K2Integration/PrintJobImportCoordinator.swift FilamentManager/Features/Jobs FilamentManager/FilamentManagerTests/K2Integration
git commit -m "feat: import K2 jobs and deduct filament safely"
~~~

---

### Task 8: Define synchronization protocol and merge engine

**Files:**
- Create: FilamentManager/LANSync/SyncDTOs.swift
- Create: FilamentManager/LANSync/SyncEnvelope.swift
- Create: FilamentManager/LANSync/SyncChunker.swift
- Create: FilamentManager/LANSync/Outbox.swift
- Create: FilamentManager/LANSync/HubChangeLog.swift
- Create: FilamentManager/LANSync/SyncEngine.swift
- Test: FilamentManager/FilamentManagerTests/LANSync/SyncEngineTests.swift
- Test: FilamentManager/FilamentManagerTests/LANSync/SyncChunkerTests.swift

**Interfaces:**
- Produces: SyncEnvelope with protocolVersion = 1, messageID, kind, chunkIndex, chunkCount, payload
- Produces: actor SyncEngine
- Produces: Outbox.enqueue(_ operation: OperationDTO)
- Produces: HubChangeLog.changes(after sequence: Int64)
- Consumes: operation and repository APIs from Task 3

- [ ] **Step 1: Write envelope and chunk tests**

Verify encode/decode round-trip, reject protocol versions other than 1, split payloads above 256 KiB, reassemble chunks in any arrival order, reject duplicate/missing chunks, and enforce a 10 MiB snapshot safety limit.

- [ ] **Step 2: Implement versioned Codable DTOs**

Never serialize SwiftData model objects directly. Create explicit DTOs for spools, templates, slots, jobs, usages, operations, snapshot, pushOperations, pullChanges, changes, acknowledgment, and protocolError.

- [ ] **Step 3: Write merge tests**

Cover first snapshot, incremental pull, duplicate operation retry, monotonically increasing hubSequence, soft delete propagation, client outbox retention until acknowledgment, and full snapshot recovery after a sequence gap.

- [ ] **Step 4: Implement Mac and client roles**

Mac receives operations, ignores known operation IDs, applies new operations atomically, assigns hubSequence, records change DTOs, and replies with acknowledgments. Client pushes outbox first, deletes only acknowledged items, then pulls changes after lastHubSequence.

- [ ] **Step 5: Run LANSync unit tests and commit**

~~~bash
git add FilamentManager/LANSync FilamentManager/FilamentManagerTests/LANSync
git commit -m "feat: add idempotent LAN sync protocol"
~~~

---

### Task 9: Add encrypted MultipeerConnectivity transport and pairing

**Files:**
- Create: FilamentManager/LANSync/PeerSession.swift
- Create: FilamentManager/LANSync/MacHubAdvertiser.swift
- Create: FilamentManager/LANSync/MobileHubBrowser.swift
- Create: FilamentManager/LANSync/PairingService.swift
- Create: FilamentManager/LANSync/LANSyncCoordinator.swift
- Create: FilamentManager/Security/KeychainStore.swift
- Test: FilamentManager/FilamentManagerTests/LANSync/PairingServiceTests.swift
- Test: FilamentManager/FilamentManagerTests/LANSync/LANSyncCoordinatorTests.swift

**Interfaces:**
- Produces: actor LANSyncCoordinator
- Produces: MacHubAdvertiser serviceType filamenthub
- Produces: MobileHubBrowser discovered hubs as AsyncStream<[DiscoveredHub]>
- Produces: KeychainStore.save/read/delete
- Consumes: SyncEngine and SyncEnvelope

- [ ] **Step 1: Write pairing tests**

Use a deterministic clock and random-code provider. Verify six numeric digits, five-minute expiration, single use, rejected incorrect codes, revoked device rejection, and persisted trusted device token.

- [ ] **Step 2: Implement Keychain and pairing**

Store pairing tokens and K2 credentials with kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly. Never write secrets to UserDefaults, logs, SwiftData, sync DTOs, or screenshots.

- [ ] **Step 3: Implement encrypted sessions**

Create MCSession with encryptionPreference .required. Mac advertises filamenthub; mobile devices browse only that service. Require the application-layer pairing exchange before accepting sync messages.

- [ ] **Step 4: Connect transport to SyncEngine**

Mac starts advertising when sync center is enabled. Mobile reconnects while active, pushes outbox, pulls changes, and publishes last-sync status. Stop browsing and sessions when disabled. Do not promise background execution.

- [ ] **Step 5: Test with an in-memory peer transport**

The coordinator tests must not depend on real radios. Inject PeerTransport, simulate disconnect after send and before acknowledgment, reconnect, and verify no duplicate operation is applied.

- [ ] **Step 6: Commit**

~~~bash
git add FilamentManager/LANSync FilamentManager/Security FilamentManager/FilamentManagerTests/LANSync
git commit -m "feat: add encrypted Mac hub synchronization"
~~~

---

### Task 10: Assemble settings, platform behavior, and accessibility

**Files:**
- Create: all files under FilamentManager/Features/Settings
- Modify: FilamentManager/App/AppDependencies.swift
- Modify: FilamentManager/App/RootView.swift
- Modify: FilamentManager/App/FilamentManagerApp.swift
- Modify: FilamentManager/Resources/Localizable.xcstrings
- Test: FilamentManager/FilamentManagerUITests/CoreFlowsUITests.swift

**Interfaces:**
- Consumes: all services from Tasks 3 through 9
- Produces: working Mac hub settings, mobile pairing settings, and K2 settings

- [ ] **Step 1: Wire production dependencies**

Mac creates disk repositories, SyncEngine in hub mode, MacHubAdvertiser, K2ReadOnlyService, and PrintJobImportCoordinator. iPhone/iPad create local repositories, SyncEngine in client mode, and MobileHubBrowser; they must not construct the K2 client.

- [ ] **Step 2: Build settings**

Mac SyncSettingsView shows hub enabled state, device name, fresh pairing code, connected clients, trusted clients, revoke action, and last sync. Mobile shows discovered Mac hubs, pairing input, paired hub, last sync, queued operations, reconnect, and forget-hub action.

PrinterSettingsView exists on Mac only and accepts host plus port default 4408. Test Connection calls only read-only verification. Show available Moonraker objects, last seen time, and whether CFS automatic status is verified or unsupported.

- [ ] **Step 3: Add system-native platform UI**

Use TabView on iPhone and NavigationSplitView on iPad/macOS. Add a macOS MenuBarExtra that only displays hub/K2 status and opens the main window; it must not add printer controls.

- [ ] **Step 4: Complete Chinese localization and accessibility**

Move every user-facing string into Localizable.xcstrings. Add accessibility labels for color swatches that speak color name, progress values that speak grams and percentage, and slot cards that speak slot plus bound spool. Verify Dynamic Type does not clip forms or primary actions.

- [ ] **Step 5: Run all unit and UI tests**

Run macOS tests first, then list installed iOS simulators and run on one iOS 26 simulator:

~~~bash
xcodebuild -project FilamentManager/FilamentManager.xcodeproj -scheme FilamentManager -destination 'platform=macOS' test
xcrun simctl list devices available
~~~

Expected: tests pass; the simulator list contains at least one iOS 26 device before the iOS UI test command is run.

- [ ] **Step 6: Commit**

~~~bash
git add FilamentManager
git commit -m "feat: assemble multiplatform filament manager"
~~~

---

### Task 11: Verify real-device behavior and document installation

**Files:**
- Create: FilamentManager/README.md
- Create only after real capture: FilamentManager/FilamentManagerTests/K2Integration/Fixtures/k2-cfs-sanitized.json
- Modify only after fixture test passes: a focused Creality CFS provider under FilamentManager/K2Integration
- Modify: FilamentManager/FilamentManagerTests/K2Integration/MoonrakerReadOnlyTests.swift

**Interfaces:**
- Consumes: completed app
- Produces: documented installation and evidence-backed K2 compatibility

- [ ] **Step 1: Write README before final verification**

Document prerequisites, Xcode 26 opening/building, selecting a Personal Team, connecting/trusting iPhone, enabling Developer Mode if prompted, selecting the physical iPhone, Build & Run, seven-day reinstall requirement, Mac hub behavior, local-network permission, pairing, K2 IP/port 4408, and manual fallback when CFS auto-data is unavailable.

- [ ] **Step 2: Run the complete automated suite**

Run clean builds for generic iOS Simulator and macOS plus all tests. Record exact commands and results in the final handoff. Do not treat a build blocked by an unaccepted Xcode license as a passing build.

- [ ] **Step 3: Test on iPhone 14 and Mac**

Install with the user's Personal Team. Pair over the same Wi-Fi. Create a spool on iPhone while Mac is disconnected, reconnect Mac, and verify eventual equality without duplicate operations.

- [ ] **Step 4: Verify K2 standard status**

On Mac, connect to the user's K2 at port 4408. Verify /printer/info, object listing, print_stats subscription, current filename, status transitions, print time, and filament_used. Confirm network logs contain no control endpoints or arbitrary G-code requests.

- [ ] **Step 5: Gate CFS automatic support on evidence**

Inspect read-only requests made by the official local Fluidd/Creality interface or official documentation. If a stable CFS response is available, sanitize identifiers, add k2-cfs-sanitized.json, write the failing decoder test, implement only those verified fields, and rerun tests. If no stable response is available, keep UnsupportedCFSProvider and ship manual CFS binding; document this accurately.

- [ ] **Step 6: Perform final acceptance**

Verify every completion criterion in the design spec, including offline outbox, reconnection, duplicate job protection, pending-confirmation behavior, calibration, Chinese UI, dark mode, Dynamic Type, VoiceOver labels, and absence of cloud services.

- [ ] **Step 7: Commit**

~~~bash
git add FilamentManager
git commit -m "docs: verify installation and K2 compatibility"
~~~

## Final Review Checklist

- [ ] Every requirement in docs/superpowers/specs/2026-08-12-filament-manager-design.md maps to a task above.
- [ ] No production code sends printer control commands.
- [ ] No CFS API path or field exists without a sanitized fixture test.
- [ ] All persistent mutations create idempotent operation IDs.
- [ ] Mac is the sole hub and K2 listener.
- [ ] CloudKit, iCloud, Supabase, analytics, and third-party packages are absent.
- [ ] Free Personal Team limitations are documented.
- [ ] Automated tests and real-device tests have recorded results.
