# Manual Print Job Entry Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add a manual task form that always creates a fresh print history entry per new form, supports pending save or immediate multi-spool deduction, and never leaves a partial task after failed direct deduction.

**Architecture:** A focused `ManualPrintJobDraft` and `ManualPrintJobEntryService` translate form state into the existing `PrintJobDraft` and allocation APIs. `JobRepository` gains one cleanup boundary for a newly-created manual job when direct confirmation fails; the SwiftUI form reuses `FilamentAllocationEditorModel`, and `JobsListView` only owns presentation and refresh.

**Tech Stack:** Swift 6.2, SwiftUI, Observation, SwiftData, Swift Testing, XCTest UI tests, Xcode 26, existing `JobRepository` and `FilamentAllocationEditor`.

## Global Constraints

- Every newly opened manual form receives a new UUID submission ID; reopening with identical content must create another history entry.
- Repeating the same submission ID is idempotent and must not deduct twice.
- Single-color mode has exactly one allocation; multi-color mode has 1–16 distinct spools.
- Per-spool weights are independent and do not need to equal the optional total weight.
- Pending save persists only complete allocation rows and never changes inventory.
- Failed immediate confirmation must leave no new job, usage, operation, or partial inventory deduction.
- Preserve local signing changes in `FilamentManager.xcodeproj/project.pbxproj`, generated `Localizable.xcstrings`, and untracked `outputs/FilamentManager/`.

---

### Task 1: Manual task domain and service

**Files:**

- Create: `FilamentManager/Features/Jobs/ManualPrintJobEntry.swift`
- Modify: `FilamentManager/Persistence/JobRepository.swift`
- Test: `FilamentManager/FilamentManagerTests/Jobs/ScreenshotTaskImportTests.swift`

**Interfaces:**

- Produces: `ManualPrintJobDraft`, `ManualPrintJobIntent`, and `ManualPrintJobEntryService.submit(draft:allocationState:intent:) -> PrintJobModel`.
- Consumes: `PrintJobDraft`, `FilamentAllocationEditorState`, `JobRepository.upsertJob`, `savePendingAllocations`, and `confirmAllocations`.

- [ ] Add a failing test creating two drafts with the same fields but different submission IDs, submitting both with `.confirmDeduction`, and asserting two recent jobs plus two deductions.
- [ ] Run `ScreenshotTaskImportTests` and confirm failure because manual entry types are missing.
- [ ] Implement `ManualPrintJobDraft` with `submissionID`, filename, status, occurred time, editable total weight text, non-negative parser, and `isValid`.
- [ ] Implement `ManualPrintJobEntryService` with `externalJobKey = "manual:<lowercase-uuid>"`, deterministic job/create operation IDs, pending save, and direct confirmation.
- [ ] Add `JobRepository.removeUnconfirmedManualJob(jobID:)` that removes only an unconfirmed new manual job, its usage rows, and related creation/usage operations; invoke it if direct confirmation throws.
- [ ] Add tests for same-submission idempotency, pending save without deduction, and failed deduction leaving no task; run the job test suite to green.
- [ ] Commit the service and repository slice.

### Task 2: Manual task form

**Files:**

- Create: `FilamentManager/Features/Jobs/ManualPrintJobView.swift`
- Modify: `FilamentManager/FilamentManagerUITests/CoreFlowsUITests.swift`

**Interfaces:**

- Consumes: `ManualPrintJobDraft`, `ManualPrintJobIntent`, `FilamentAllocationEditorModel`, and active `[FilamentSpoolModel]`.
- Produces: `ManualPrintJobView` callbacks carrying the draft, allocation state, and intent.

- [ ] Add a failing UI test that opens the task action menu, chooses `手动添加任务`, and expects the manual form, name field, color-mode control, pending button, and direct-deduction button.
- [ ] Run the single UI test and confirm the manual entry control is absent.
- [ ] Implement a form with name, default completed status, date/time, optional total grams, reused allocation editor, cancel action, `保存为待确认`, and `添加并扣减`.
- [ ] Disable pending save for an empty name or invalid optional total; disable direct deduction until the draft and all allocation rows are valid and stock is sufficient.
- [ ] Preserve field values and show the localized repository/service error if submission fails.
- [ ] Build the app and rerun the UI test to green.
- [ ] Commit the manual form slice.

### Task 3: Task screen integration and history refresh

**Files:**

- Modify: `FilamentManager/Features/Jobs/JobsListView.swift`
- Modify: `FilamentManager/Features/Jobs/JobsViewModel.swift`
- Modify: `FilamentManager/App/FilamentManagerApp.swift`
- Test: `FilamentManager/FilamentManagerUITests/CoreFlowsUITests.swift`

**Interfaces:**

- Consumes: `ManualPrintJobEntryService`, `ManualPrintJobView`, and `JobsViewModel.refresh()`.
- Produces: a task toolbar menu with `导入任务截图` and `手动添加任务`.

- [ ] Add a UI test fixture with two active spools and verify a successful manual sheet can be opened repeatedly with a fresh form identity.
- [ ] Replace the standalone screenshot toolbar action with an accessible task-actions menu containing both entry paths.
- [ ] Present `ManualPrintJobView` with a newly initialized draft each time, call the service on submit, refresh `JobsViewModel`, and dismiss only on success.
- [ ] Update empty-state help text to mention screenshot import and manual addition.
- [ ] Run all UI tests and job tests to green; commit integration.

### Task 4: Verification, device installation, and package

**Files:**

- Replace: `outputs/FilamentManager-Xcode-Project.zip`

**Interfaces:**

- Consumes: the complete app, tests, existing iPhone signing configuration, and tracked portable project.
- Produces: a verified simulator build, an installed iPhone build, and an updated portable ZIP.

- [ ] Run `git diff --check` and confirm no user-owned local signing/localization/output folder is staged.
- [ ] Run the complete Xcode simulator test suite and require zero failures.
- [ ] Build for iPhone `00008110-00094D02020A401E`, install on CoreDevice `BC43896C-0394-542E-95D7-795390180D57`, launch `com.local.FilamentManager`, and confirm the process remains running.
- [ ] Rebuild `outputs/FilamentManager-Xcode-Project.zip` from committed `HEAD`, test the archive, and verify it contains manual-entry sources without a personal `DEVELOPMENT_TEAM`.
- [ ] Report the feature behavior, test count, device result, package link, and intentionally preserved local files.
