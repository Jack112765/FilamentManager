# Print Job Filament Allocation Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Let a screenshot-imported or pending print job associate one spool in single-color mode or up to sixteen distinct spools in multi-color mode, then deduct every selected spool atomically without requiring the per-spool total to equal the OCR estimate.

**Architecture:** Add a small pure allocation domain layer, persist the print color mode on `PrintJobModel`, and reuse stable `JobFilamentUsageModel` rows for both pending and applied allocations. `JobRepository` owns validation, deterministic identities, pending saves, idempotent all-or-nothing deduction, and sync operation recording; a reusable SwiftUI editor is shared by screenshot review and pending confirmation.

**Tech Stack:** Swift 6.2, SwiftUI, Observation, SwiftData, Swift Testing, XCTest UI tests, existing LAN sync DTO/engine, Xcode 26 simulator and iPhone device workflows.

## Global Constraints

- Follow strict red-green-refactor: add one behavior test, run it and observe the intended failure, then add only enough production code to pass.
- Treat OCR total weight as reference data only. Never compare it to allocation totals as a validity condition.
- New allocation slots use indices `0...15`; reading legacy slot `-1` remains supported.
- All new usage identifiers and confirmation operation identifiers are deterministic from job ID and slot index.
- Do not stage or overwrite the developer team's local `project.pbxproj` signing changes, `Localizable.xcstrings`, or the untracked `outputs/FilamentManager/` directory.
- Run targeted tests after each red-green cycle and the full suite before device installation.

---

## Task 1: Add allocation domain rules and legacy-compatible print mode

**Files:**

- Modify: `FilamentManager/Domain/DomainEnums.swift`
- Create: `FilamentManager/Domain/FilamentAllocation.swift`
- Modify: `FilamentManager/Persistence/Models/PrintJobModel.swift`
- Test: `FilamentManager/FilamentManagerTests/Domain/FilamentAllocationTests.swift`

- [ ] Add failing table-driven tests proving: single mode requires exactly one allocation; multi mode accepts 1 and 16 and rejects 17; zero/negative weight and duplicate spool IDs fail; an unrelated OCR total never affects validation.
- [ ] Run only `FilamentAllocationTests` and confirm compilation/test failure is caused by missing allocation types.
- [ ] Add `PrintColorMode: String, Codable, CaseIterable, Sendable` with `.single` and `.multi`.
- [ ] Add `FilamentAllocation: Equatable, Sendable` with `slotIndex`, `spoolID`, and positive `weightG`, plus `FilamentAllocationValidationError` and `FilamentAllocationValidator.validate(mode:allocations:)`.
- [ ] Add optional persisted `colorModeRaw` to `PrintJobModel`, a computed `colorMode` whose missing/unknown value becomes `.single`, and `colorMode: PrintColorMode = .single` to `PrintJobDraft`.
- [ ] Update `JobRepository.upsertJob` to persist the draft mode and rerun the targeted tests to green.
- [ ] Commit domain and model changes.

## Task 2: Persist pending allocations with deterministic rows

**Files:**

- Modify: `FilamentManager/Persistence/JobRepository.swift`
- Modify: `FilamentManager/Persistence/Models/JobFilamentUsageModel.swift`
- Test: `FilamentManager/FilamentManagerTests/Persistence/PersistenceTests.swift`

- [ ] Add failing persistence tests proving `savePendingAllocations(jobID:mode:allocations:)` stores complete rows without changing inventory, replaces removed pending rows, updates task mode, and creates IDs equal to `StableUUID.make(namespace: "job-filament-usage", value: "<job-id>:<slot>")`.
- [ ] Run the new persistence tests and verify the missing API is the failure.
- [ ] Add a `JobFilamentUsageModel` initializer that accepts a deterministic ID and preserve the existing initializer for compatibility.
- [ ] Implement `savePendingAllocations` in one SwiftData transaction: locate a pending job, validate only complete submitted allocations, upsert slots `0...15`, soft-delete stale pending slots, set task mode/state, update versions, and save no inventory changes.
- [ ] Add `normalizedUsages(jobID:)` so legacy slot `-1` is exposed as the first allocation when no new slot-0 row exists.
- [ ] Run persistence tests to green and commit.

## Task 3: Confirm multiple spools atomically and idempotently

**Files:**

- Modify: `FilamentManager/Persistence/JobRepository.swift`
- Test: `FilamentManager/FilamentManagerTests/Persistence/PersistenceTests.swift`

- [ ] Add failing tests for two-spool deduction, one-spool shortage rolling back every spool/job/usage, duplicate submission deducting once, 16-spool confirmation, and total allocations differing from `totalEstimatedWeightG` while still succeeding.
- [ ] Run the targeted persistence tests and confirm failure against the single-spool implementation.
- [ ] Implement `confirmAllocations(jobID:mode:allocations:beforeCommit:)`: validate mode/count/uniqueness/positive weights, fetch every active spool, preflight each current balance, and apply all changes in one `context.transaction`.
- [ ] For each allocation, upsert its stable usage row, fill estimated/confirmed weight, mark `.applied`, and record a stable `printDeduction` operation derived from job ID plus slot index; record a separate stable task confirmation operation.
- [ ] Restore all registered in-memory objects on rollback so UI state cannot show partial deductions after failure.
- [ ] Keep `confirmUsage(jobID:spoolID:actualWeightG:)` as a legacy single-color wrapper.
- [ ] Run targeted and full persistence tests to green and commit.

## Task 4: Import screenshot allocations as pending or immediately confirmed

**Files:**

- Modify: `FilamentManager/Features/Jobs/ScreenshotTaskImport.swift`
- Test: `FilamentManager/FilamentManagerTests/Jobs/ScreenshotTaskImportTests.swift`

- [ ] Add failing tests proving screenshot drafts default to single mode with one empty editor row, pending import persists all complete allocation rows without deduction, direct confirmation deducts selected spools, and repeated import of the same screenshot is idempotent.
- [ ] Run only screenshot-import tests and observe the new submission API is missing.
- [ ] Add `FilamentAllocationDraft` with stable UI identity, optional spool ID, editable weight text, parsed positive `weightG`, and conversion to a domain allocation.
- [ ] Add `ScreenshotTaskSubmission` and `ScreenshotTaskImportIntent` (`savePending`, `confirmDeduction`) so each reviewed task carries its color mode and allocation drafts.
- [ ] Extend the import service to upsert the deterministic screenshot job, save complete pending rows, and invoke atomic confirmation only for the confirm intent; do not treat OCR total mismatch as an error.
- [ ] Keep the old `importDrafts(_:)` wrapper for compatibility and rerun screenshot tests to green.
- [ ] Commit the import service slice.

## Task 5: Build the reusable allocation editor

**Files:**

- Create: `FilamentManager/Features/Jobs/FilamentAllocationEditor.swift`
- Test: `FilamentManager/FilamentManagerTests/Jobs/FilamentAllocationDraftTests.swift`

- [ ] Add failing state tests for add/remove boundaries, single-to-multi preservation, multi-to-single discard detection, duplicate spool detection, and disabling confirmation for incomplete rows.
- [ ] Run the draft-state tests and confirm the state helper is absent.
- [ ] Implement a testable `FilamentAllocationEditorState` that keeps 1 row in single mode and 1–16 rows in multi mode, retains row one across mode changes, reports whether a switch would discard data, and exposes subtotal/completeness/duplicate information.
- [ ] Implement `FilamentAllocationEditor` with a segmented single/multi picker, spool selectors showing brand/material/color/remaining grams, one grams field per row, add/remove controls, a 16-row limit, duplicate selection feedback, OCR reference total, and entered subtotal.
- [ ] Give mode, add, remove, spool and grams controls stable accessibility identifiers for UI tests.
- [ ] Run draft-state tests to green and build the app target; commit.

## Task 6: Integrate the editor into screenshot review and pending confirmation

**Files:**

- Modify: `FilamentManager/Features/Jobs/ScreenshotTaskReviewView.swift`
- Modify: `FilamentManager/Features/Jobs/JobConfirmationView.swift`
- Modify: `FilamentManager/Features/Jobs/JobsViewModel.swift`
- Modify: `FilamentManager/Features/Jobs/JobsListView.swift`
- Test: `FilamentManager/FilamentManagerUITests/CoreFlowsUITests.swift`

- [ ] Add a failing UI smoke test that opens screenshot review fixtures, switches to multi-color, adds a second row, and sees both “保存为待确认” and “导入并确认扣减”.
- [ ] Add screenshot-review support for active spools and per-task editor state. Make pending save accept incomplete rows (persist only complete ones) and enable immediate confirmation only when every row is valid and stock is sufficient.
- [ ] Rebuild `JobConfirmationView` around the same editor, seeded from persisted pending/legacy usage rows, and confirm with `confirmAllocations`.
- [ ] Extend `JobsViewModel` to cache usages by job ID, expose pending/applied summary text, save pending allocations, and confirm multiple allocations.
- [ ] Update `JobRow` to display `未关联耗材 · 点击设置`, `已关联 N 卷 · 待确认扣减`, or applied roll count plus confirmed gram subtotal.
- [ ] Show a confirmation alert before a multi-to-single change discards additional filled rows.
- [ ] Run the UI smoke test and all job tests to green; commit.

## Task 7: Synchronize print mode and usage rows over LAN

**Files:**

- Modify: `FilamentManager/LANSync/SyncDTOs.swift`
- Modify: `FilamentManager/LANSync/SyncEngine.swift`
- Test: `FilamentManager/FilamentManagerTests/LANSync/SyncCoreTests.swift`
- Test: `FilamentManager/FilamentManagerTests/LANSync/SyncEngineTests.swift`

- [ ] Add failing codec tests proving an older job payload without `colorMode` decodes as single and a new snapshot round-trips job modes plus usage rows.
- [ ] Add a failing two-client integration test: the same screenshot and stable allocation slots merge at the hub without duplicate usage rows or double deduction operations.
- [ ] Add backward-compatible optional `colorMode` to `JobDTO`, a `JobUsageDTO`, `.upsertJobUsage`, and `usages` in `SyncSnapshot` with custom decoding defaults where needed.
- [ ] Include usage models in snapshot creation, mutation lookup, snapshot application, and version-based merge by stable row ID; sync `colorModeRaw` on jobs.
- [ ] Ensure usage writes create syncable operations with stable IDs without breaking the existing same-screenshot job operation count assertions.
- [ ] Run LAN sync tests and the full unit suite to green; commit.

## Task 8: Final verification, packaging, and iPhone installation

**Files:**

- Modify if needed: `README.md`
- Replace deliverable: `outputs/FilamentManager-Xcode-Project.zip`

- [ ] Run `git diff --check` and inspect `git status --short`; verify only intentional source/test/docs changes are staged and local signing/localization/untracked extracted output remain untouched.
- [ ] Run the complete Xcode simulator suite and record the fresh pass/fail count.
- [ ] Build and launch the simulator app, use UI automation to verify task navigation and the single/multi allocation controls, and capture a screenshot if useful.
- [ ] Build for device using the existing personal development team, install on device `BC43896C-0394-542E-95D7-795390180D57`, launch `com.local.FilamentManager`, and confirm its process stays running.
- [ ] Recreate `outputs/FilamentManager-Xcode-Project.zip` from committed portable project sources without adding personal signing credentials or stale extracted output.
- [ ] Run a final `git status --short --branch`, summarize the feature, tests, device verification, and any remaining user-owned dirty files.
