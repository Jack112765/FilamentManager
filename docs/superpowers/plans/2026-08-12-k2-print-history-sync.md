# K2 打印历史同步 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 从 K2 的 Moonraker 历史接口增量同步打印列表，并安全地生成幂等、待确认的耗材用量记录。

**Architecture:** `MoonrakerHTTPClient` 只负责单页 GET，`K2ReadOnlyService` 负责分页，`PrintJobImportCoordinator` 负责把领域记录写入现有仓储，`PrinterConnectionController` 管理 60 秒同步循环和状态。实时任务与历史任务共享打印机 ID 和近似开始时间匹配，避免重复。

**Tech Stack:** Swift 6、Foundation URLSession、SwiftData、Swift Testing、Xcode 26 / iOS 26 / macOS 26。

## Global Constraints

- K2 请求保持只读；只新增 `GET /server/history/list`。
- 标准历史总用量不得自动分槽扣减。
- 一条打印机历史 `job_id` 在本地只生成一条任务。
- 历史同步只在 Mac 端运行，任务通过现有局域网同步到 iPhone/iPad。

---

### Task 1: 历史 DTO 与只读接口

**Files:**
- Modify: `FilamentManager/K2Integration/MoonrakerDTOs.swift`
- Modify: `FilamentManager/K2Integration/PrinterProtocols.swift`
- Modify: `FilamentManager/K2Integration/ReadOnlyEndpointPolicy.swift`
- Modify: `FilamentManager/K2Integration/MoonrakerHTTPClient.swift`
- Test: `FilamentManager/FilamentManagerTests/K2Integration/MoonrakerCoreTests.swift`

**Interfaces:**
- Produces: `MoonrakerHistoryListResponse`、`PrinterHistoryEntry`、`MoonrakerHTTPClient.historyList(limit:start:since:)`。

- [ ] **Step 1:** 写失败测试，解码官方字段 `job_id/start_time/end_time/filament_used/status`，并断言 GET 历史接口允许、DELETE 拒绝。
- [ ] **Step 2:** 运行 `MoonrakerCoreTests`，预期因历史类型和策略缺失而失败。
- [ ] **Step 3:** 实现 Codable DTO、领域状态映射和只读 GET 方法；URL 查询固定包含 `order=asc`。
- [ ] **Step 4:** 重跑 `MoonrakerCoreTests`，预期全部通过。

### Task 2: 分页与能力降级

**Files:**
- Modify: `FilamentManager/K2Integration/K2ReadOnlyService.swift`
- Create: `FilamentManager/FilamentManagerTests/K2Integration/PrintHistoryPagingTests.swift`
- Modify: `FilamentManager.xcodeproj/project.pbxproj`

**Interfaces:**
- Produces: `PrinterHistoryProviding.history(since:) async throws -> [PrinterHistoryEntry]`。

- [ ] **Step 1:** 写两页假客户端测试：第一页 100 条、第二页少于 100 条，结果按开始时间升序且不再请求第三页。
- [ ] **Step 2:** 运行测试，预期因分页器缺失而失败。
- [ ] **Step 3:** 提取 `MoonrakerHistoryPaging`，循环调用单页闭包并在返回数小于 100 时停止。
- [ ] **Step 4:** 重跑分页测试，预期通过。

### Task 3: 历史幂等导入

**Files:**
- Modify: `FilamentManager/Persistence/JobRepository.swift`
- Modify: `FilamentManager/K2Integration/PrintJobImportCoordinator.swift`
- Modify: `FilamentManager/FilamentManagerTests/K2Integration/PrintJobImportCoordinatorTests.swift`

**Interfaces:**
- Produces: `JobRepository.job(printerID:filename:startedAt:tolerance:)`、`PrintJobImportCoordinator.importHistory(_:)`。

- [ ] **Step 1:** 写失败测试：同一历史条目导入两次只保留一条任务，并生成一个 `slotIndex=-1` 的待确认用量。
- [ ] **Step 2:** 写失败测试：已有相近开始时间的实时任务时，历史导入更新原任务而不新增。
- [ ] **Step 3:** 实现打印机/文件/开始时间匹配、稳定历史外部键、长度转 PLA 估算重量及待确认 usage。
- [ ] **Step 4:** 重跑协调器测试，预期全部通过。

### Task 4: 自动同步与可见状态

**Files:**
- Modify: `FilamentManager/K2Integration/PrinterConnectionController.swift`
- Modify: `FilamentManager/Features/Settings/PrinterSettingsView.swift`

**Interfaces:**
- Produces: `historyStatusText`、`lastHistorySyncAt`、连接后的后台历史同步循环。

- [ ] **Step 1:** 连接成功后立即启动历史同步，不阻塞实时 WebSocket。
- [ ] **Step 2:** 成功后更新游标和时间，等待 60 秒后带 `since=cursor-1` 再同步。
- [ ] **Step 3:** 404 显示不支持，其它错误显示失败但保留实时连接；断开时取消同步任务。
- [ ] **Step 4:** 设置页显示“历史列表”和“最后历史同步”。

### Task 5: 完整验证与交付

**Files:**
- Modify: `outputs/filament-manager-installation.md`
- Modify: `outputs/filament-manager-requirements-and-prompt.md`
- Update: `outputs/FilamentManager-Xcode-Project.zip`

**Interfaces:**
- Produces: 可测试、可安装且说明真实能力边界的 Xcode 工程。

- [ ] **Step 1:** 运行完整 Xcode 模拟器测试与 `swift test`，预期 0 failures。
- [ ] **Step 2:** 运行 iOS 干净构建启动与 macOS 编译，预期 BUILD SUCCEEDED。
- [ ] **Step 3:** 从最终提交生成 ZIP，运行 `unzip -t` 并确认历史源文件/测试均在包内。
