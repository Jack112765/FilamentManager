# 耗材经典颜色选择 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 为耗材编辑器增加经典色卡和自定义颜色入口，并用稳定的端到端测试验证保存流程。

**Architecture:** 用纯值类型 `FilamentColorPreset` 维护颜色目录，SwiftUI 编辑器只负责选择与展示。打印机颜色继续通过已有的已验证 CFS 数据边界接入，本轮不解释未验证的 K2 私有响应。

**Tech Stack:** Swift 6、SwiftUI、Swift Testing、XCTest UI、SwiftData、Xcode 26 / iOS 26。

## Global Constraints

- iPhone 最低系统为 iOS 26。
- 不增加第三方依赖。
- K2/CFS 集成保持只读；未验证字段不得进入生产逻辑。
- 局域网同步的数据结构保持向后兼容。

---

### Task 1: 经典颜色目录

**Files:**
- Create: `FilamentManager/Domain/FilamentColorPreset.swift`
- Create: `FilamentManager/FilamentManagerTests/Domain/FilamentColorPresetTests.swift`
- Modify: `FilamentManager.xcodeproj/project.pbxproj`

**Interfaces:**
- Consumes: 无。
- Produces: `FilamentColorPreset`, `FilamentColorPreset.classic`, `FilamentColorPreset.defaultPreset`。

- [ ] **Step 1: Write the failing test**

```swift
@Test("经典颜色名称、标识唯一且 Hex 合法")
func classicColorsAreStable() {
    let presets = FilamentColorPreset.classic
    #expect(Set(presets.map(\.id)).count == presets.count)
    #expect(Set(presets.map(\.name)).count == presets.count)
    #expect(presets.allSatisfy { $0.hex.range(of: #"^#[0-9A-F]{6}$"#, options: .regularExpression) != nil })
    #expect(FilamentColorPreset.defaultPreset.name == "黑色")
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: XcodeBuildMCP `test_sim`。

Expected: FAIL，提示找不到 `FilamentColorPreset`。

- [ ] **Step 3: Write minimal implementation**

```swift
struct FilamentColorPreset: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let hex: String

    static let classic: [FilamentColorPreset] = [
        .init(id: "black", name: "黑色", hex: "#111111"),
        .init(id: "white", name: "白色", hex: "#F5F5F5"),
        .init(id: "gray", name: "灰色", hex: "#808080"),
        .init(id: "red", name: "红色", hex: "#E53935"),
        .init(id: "orange", name: "橙色", hex: "#FB8C00"),
        .init(id: "yellow", name: "黄色", hex: "#FDD835"),
        .init(id: "green", name: "绿色", hex: "#43A047"),
        .init(id: "blue", name: "蓝色", hex: "#1E88E5"),
        .init(id: "purple", name: "紫色", hex: "#8E24AA"),
        .init(id: "pink", name: "粉色", hex: "#EC407A"),
        .init(id: "brown", name: "棕色", hex: "#795548"),
        .init(id: "natural", name: "自然色", hex: "#E8DCC2"),
        .init(id: "transparent", name: "透明", hex: "#DDE7EE")
    ]

    static let defaultPreset = classic[0]
}
```

- [ ] **Step 4: Run test to verify it passes**

Run: XcodeBuildMCP `test_sim`。

Expected: 新增单元测试 PASS。

### Task 2: 色卡编辑界面

**Files:**
- Modify: `FilamentManager/Features/Inventory/SpoolEditorView.swift`

**Interfaces:**
- Consumes: `FilamentColorPreset.classic`、`Color.init(hex:)`。
- Produces: `ClassicColorPicker`，点击时通过两个 `@Binding` 同步名称和 Hex。

- [ ] **Step 1: Add color picker interaction**

```swift
struct ClassicColorPicker: View {
    @Binding var colorName: String
    @Binding var colorHex: String

    private let columns = [GridItem(.adaptive(minimum: 68), spacing: 8)]

    var body: some View {
        LazyVGrid(columns: columns, spacing: 8) {
            ForEach(FilamentColorPreset.classic) { preset in
                Button {
                    colorName = preset.name
                    colorHex = preset.hex
                } label: {
                    Text(preset.name)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("color-preset-\(preset.id)")
            }
        }
    }
}
```

- [ ] **Step 2: Add selection and accessibility state**

每个按钮使用 `color-preset-<id>` 标识；名称和 Hex 都相等时显示描边与勾选图标。

- [ ] **Step 3: Build for iOS Simulator**

Run: XcodeBuildMCP `build_sim`。

Expected: BUILD SUCCEEDED。

### Task 3: 稳定的新增耗材 UI 流程

**Files:**
- Modify: `FilamentManager/FilamentManagerUITests/CoreFlowsUITests.swift`

**Interfaces:**
- Consumes: `spool-brand`、`color-preset-black`、`save-spool` 可访问性标识。
- Produces: `testCreatesFilamentSpoolUsingClassicColor()`。

- [ ] **Step 1: Replace keyboard-dependent color entry**

```swift
let brandValue = "CFS"
app.textFields["spool-brand"].tap()
app.textFields["spool-brand"].typeText(brandValue)
app.buttons["color-preset-black"].tap()
app.buttons["save-spool"].tap()
```

- [ ] **Step 2: Assert the saved row**

等待 `PLA · 黑色` 出现，并验证包含已输入的短品牌 `CFS`。

- [ ] **Step 3: Run the full test suite**

Run: XcodeBuildMCP `test_sim`。

Expected: 所有单元测试和 UI 测试通过，0 failures。

### Task 4: 交付验证

**Files:**
- Update: `outputs/FilamentManager-Xcode-Project.zip`

**Interfaces:**
- Consumes: 已通过测试的工程。
- Produces: 可由 Xcode 26 打开并安装到 iPhone 的压缩包。

- [ ] **Step 1: Run a clean simulator build and launch**

Run: XcodeBuildMCP `clean`，随后 `build_run_sim`。

Expected: 应用在 iOS 26 模拟器启动，库存页可见。

- [ ] **Step 2: Recheck launch timing**

连续启动三次并记录 XcodeBuildMCP 工具耗时，与优化前约 1.80 秒基线比较。

- [ ] **Step 3: Package and validate**

用 `git archive` 生成交付 ZIP，再用 `unzip -t` 验证无损坏且包含颜色目录、界面与测试文件。
