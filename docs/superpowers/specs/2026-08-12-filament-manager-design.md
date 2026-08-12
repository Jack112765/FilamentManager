# 3D 打印耗材管理 App 设计规格

日期：2026-08-12  
暂定名称：耗材管家（Filament Manager）

## 1. 产品定位

为个人用户设计一款原生 Apple 平台 App，管理 Creality K2 Combo + 单台 CFS 中的 3D 打印耗材卷。Mac 是家庭局域网内的主数据库和同步中心，iPhone/iPad 是可离线使用的客户端。应用不使用 CloudKit、第三方云数据库、账号系统或互联网服务。

首版只解决四件事：

1. 建立准确的耗材库存。
2. 把库存卷与 CFS 的四个槽位关联。
3. 从 K2 获取打印任务，并在信息可靠时扣减用量。
4. 在 Mac、iPhone、iPad 之间通过局域网同步。

## 2. 已确认约束

- 个人使用，不考虑多人协作和 App Store 上架。
- 设备为 iPhone 14，最低系统统一设为 iOS 26、iPadOS 26、macOS 26。
- 使用 SwiftUI 构建原生多平台 App。
- 用户没有付费 Apple Developer Program 账号，接受免费 Personal Team 签名每 7 天重新通过 Xcode 安装。
- 不使用 CloudKit。Apple 的 CloudKit 配置要求有效的开发者计划会员；免费 Personal Team 的设备与描述文件有效期为 7 天。
- 不使用 Supabase 或其他互联网同步服务。
- Mac 通常开机并处于家庭局域网，担任权威同步中心。
- 打印机为 Creality K2 Combo，配一台四槽 CFS。
- 同时使用 Creality RFID 原厂耗材和无 RFID 的第三方耗材。
- 新耗材采用手动录入和常用模板录入，不做二维码和在线商品库。
- 剩余量采用“打印用量扣减 + 称重校准”。

参考：

- [Apple 免费 Personal Team 限制](https://developer.apple.com/help/account/basics/about-your-developer-account)
- [Apple CloudKit 配置要求](https://developer.apple.com/documentation/cloudkit/enabling-cloudkit-in-your-app)
- [Creality K2 Fluidd 端口说明](https://wiki.creality.com/en/k2-flagship-series/k2/calibrate-servo-motor)
- [Moonraker 打印对象](https://moonraker.readthedocs.io/en/latest/printer_objects/)

## 3. 首版范围

### 3.1 包含

- 耗材卷新增、编辑、查看、归档。
- 品牌、系列、材质、颜色和标准重量模板。
- 剩余重量显示与手动称重校准。
- 一台 CFS 的四个槽位与库存卷绑定、换料和解绑。
- K2 连接配置、连接状态和当前打印任务状态。
- 打印完成后自动创建打印记录。
- 能可靠得到分槽用量时自动扣减；信息不完整时生成待确认记录。
- Mac 主库与 iPhone/iPad 本地镜像的局域网同步。
- 离线编辑、恢复连接后自动上传。
- 简体中文界面、深色模式、动态字体和 VoiceOver 基础支持。

### 3.2 不包含

- 打印机远程启动、暂停、取消或任何控制指令。
- 摄像头或实时视频。
- CloudKit、互联网同步、账号登录和多人共享。
- 低库存、烘干、湿度和购买提醒。
- 成本、电费、利润和高级统计。
- 二维码、商品条码、在线商品数据库。
- 模型文件库、切片、G-code 上传。
- 喷嘴寿命、打印机维护和打印农场调度。
- 专门的库存流水或撤销界面。内部仍保留幂等操作记录，以保证同步和扣减正确。

## 4. 核心用户流程

### 4.1 首次设置与配对

1. 在 Mac 启动 App，创建主数据库。
2. Mac 开启“同步中心”，显示设备名称和一次性六位配对码。
3. iPhone/iPad 在同一 Wi-Fi 中自动发现 Mac。
4. 用户选择 Mac 并输入配对码。
5. 双方保存设备身份和配对凭据；之后在同一局域网自动重连。
6. 首次连接下载完整库存快照，后续只同步变化。

### 4.2 连接 K2

1. 在 Mac 端输入 K2 的局域网 IP 或主机名，端口默认为 `4408`。
2. App 先请求 `/printer/info`，再请求 `/printer/objects/list` 判断 Moonraker/Creality OS 能力。
3. 成功后订阅 `print_stats`、`virtual_sdcard` 和可用的相关对象。
4. 如果固件要求认证，凭据只保存到 Mac Keychain，不发送到移动设备。
5. K2 不可达时显示原因和最后成功连接时间，不影响库存功能。

### 4.3 添加耗材

1. 从“库存”页面点击新增。
2. 选择空白录入或常用模板。
3. 填写品牌、系列、材质、颜色、标称净重和当前剩余重量。
4. 可选填写色值、密度、空卷重量、批次和备注。
5. 保存后立即进入本地库存；客户端离线时写入待同步队列。

### 4.4 CFS 槽位绑定

1. 在“CFS”页面查看 A1–A4 四个槽位。
2. 如果 K2 能提供 RFID/槽位数据，显示为建议值，不直接覆盖本地绑定。
3. 用户从库存中选择一卷耗材确认绑定。
4. 换料或检测到槽位信息变化时，将槽位标记为“需要确认”。
5. 同一耗材卷同一时间只能绑定一个槽位。

### 4.5 打印导入和扣减

1. Mac 监听 `print_stats.state` 从 `printing` 到 `complete`、`cancelled` 或 `error` 的变化。
2. 用打印机 ID、文件名和开始时间生成外部任务键，防止重复导入。
3. 保存文件名、状态、开始/结束时间、打印时长和可用的耗材数据。
4. 如果 API 或文件元数据提供可信的分槽用量，并且每个槽位都有明确绑定，则自动创建扣减事务。
5. 如果只有总耗材长度/重量、缺少分槽数据、槽位未绑定或任务状态不明确，则生成“待确认”记录，绝不平均分配或静默猜测。
6. `cancelled` 和 `error` 任务默认不自动扣减，只允许用户确认实际用量。
7. 自动扣减会先验证剩余重量；若任何卷将变成负数，则转为待确认。

Moonraker 标准 `print_stats.filament_used` 的单位为毫米。若只有长度，使用耗材直径和密度换算估算重量：

`质量(g) = π × (直径(mm) / 2)² × 长度(mm) / 1000 × 密度(g/cm³)`

材料密度是可编辑模板值，因此换算结果必须标记为“估算”。

### 4.6 称重校准

1. 打开耗材详情，点击“称重校准”。
2. 优先录入净料重量；若录入总重量且有空卷重量，则自动相减。
3. 显示旧值、新值和差额。
4. 确认后创建校准操作并更新剩余量。
5. 剩余量不能小于 0；高于标称重量时提示确认但允许保存。

## 5. 页面结构

### 5.1 iPhone

使用四个系统 Tab：

1. **库存**：搜索、材质筛选、耗材列表、新增入口。
2. **CFS**：四槽状态、绑定卷、换料确认、K2 当前任务摘要。
3. **任务**：当前任务、待确认记录和最近打印记录。
4. **设置**：Mac 配对与同步状态、K2 连接、模板和关于。

耗材列表项显示颜色圆点、品牌/系列、材质、剩余克数和剩余比例；绑定 CFS 时显示槽位徽标。

### 5.2 iPad

沿用同一功能，使用 `NavigationSplitView`：左侧栏目，中间列表，右侧详情。窄窗口退化为 iPhone 导航。

### 5.3 Mac

使用 `NavigationSplitView`，栏目与移动端一致。Mac 额外显示：

- 同步中心开关和在线客户端。
- 配对码与撤销设备入口。
- K2 实时连接与诊断信息。
- 菜单栏中的“同步中心运行中”状态。

### 5.4 视觉规范

- 使用 iOS/macOS 26 原生 SwiftUI 控件和系统材质，不自绘复杂组件。
- 颜色主要来自耗材本身；其他界面保持中性色。
- 同一状态同时使用图标、文字和颜色表达，避免只靠颜色。
- 所有关键操作都有明确结果反馈；删除/归档、槽位换料和扣减确认使用系统确认对话框。

## 6. 数据模型

所有实体使用 UUID、`createdAt`、`updatedAt`、版本号和可选 `deletedAt`。删除采用软删除，避免离线同步后复活。

领域层以 Decimal 克数处理重量；SwiftData 持久化层统一保存 Int64 毫克数并通过访问器转换，避免浮点累计误差。

### FilamentSpool

- `id`
- `brand`
- `productLine`
- `materialType`（内置类型 + 自定义）
- `colorName`
- `colorHex`
- `diameterMM`，默认 1.75
- `densityGPerCM3`
- `nominalNetWeightG`
- `remainingWeightG`
- `emptySpoolWeightG`
- `lotNumber`
- `notes`
- `status`：sealed、open、inUse、empty、archived
- `createdAt`、`updatedAt`、`version`、`deletedAt`

### FilamentTemplate

- `id`
- `name`
- `brand`
- `productLine`
- `materialType`
- `diameterMM`
- `densityGPerCM3`
- `nominalNetWeightG`
- `emptySpoolWeightG`

### Printer

- `id`
- `displayName`
- `model`，首版固定 K2
- `host`
- `port`，默认 4408
- `lastSeenAt`
- `connectionState`
- 认证凭据不进入 SwiftData，只引用 Keychain 项目 ID。

### CFSSlotAssignment

- `id`
- `cfsUnitIndex`，首版固定 0
- `slotIndex`，0–3
- `spoolID`
- `source`：manual、rfidSuggestion
- `externalRFID`
- `confidence`：confirmed、needsConfirmation
- `assignedAt`

### PrintJob

- `id`
- `printerID`
- `externalJobKey`，唯一索引语义
- `filename`
- `status`：printing、complete、cancelled、error、unknown
- `startedAt`
- `endedAt`
- `printDurationSeconds`
- `totalFilamentLengthMM`
- `totalEstimatedWeightG`
- `importState`：automatic、pendingConfirmation、confirmed

### JobFilamentUsage

- `id`
- `jobID`
- `slotIndex`
- `spoolID`
- `filamentLengthMM`
- `estimatedWeightG`
- `confirmedWeightG`
- `deductionState`：pending、applied、rejected

### InventoryOperation

内部同步与幂等实体，不提供独立首版页面：

- `operationID`
- `deviceID`
- `kind`：create、edit、printDeduction、calibration、archive、slotAssignment
- `entityID`
- `baseVersion`
- `payload`
- `clientCreatedAt`
- `hubSequence`
- `acknowledgedAt`

## 7. 技术架构

### 7.1 工程

- Xcode 26 多平台 SwiftUI 工程。
- Swift 6，启用严格并发检查。
- SwiftData 保存每台设备的本地数据。
- 使用 Observation、async/await 和 actor 隔离可变状态。
- 业务按 Swift Package 或工程内模块分层，UI 不直接调用网络或 SwiftData 细节。

建议模块：

- `Domain`：实体、值对象、用量计算和业务规则。
- `Persistence`：SwiftData schema、repository、迁移。
- `K2Integration`：Moonraker 客户端和 Creality CFS 适配器。
- `LANSync`：发现、配对、协议、outbox 和 Mac hub。
- `Features`：Inventory、CFS、Jobs、Settings。
- `AppShell`：平台入口、依赖注入和导航。

### 7.2 K2 适配器

定义只读协议，首版严禁发送打印控制命令：

- `PrinterStatusProviding`
- `PrintJobProviding`
- `CFSStatusProviding`

Moonraker 标准能力通过 HTTP 与 `ws://<host>:4408/websocket` 获取。先查询可用对象，不能假设 K2 固件暴露所有标准对象。CFS 属于 Creality 扩展能力，必须封装在单独适配器中。

实现 CFS 时遵守以下规则：

1. 不凭空编造接口路径或 JSON 字段。
2. 使用 K2 实机、Fluidd/Creality WebUI 请求或官方资料验证字段。
3. 把真实响应保存为脱敏测试 fixture。
4. API 不可用时返回“不支持”，界面退回手动槽位绑定。
5. 固件差异不得破坏库存和同步模块。

Moonraker 官方提供 HTTP/JSON-RPC、WebSocket 状态订阅、`/printer/info`、对象列表和对象查询；具体以 K2 实机返回为准：

- [Moonraker API 介绍](https://moonraker.readthedocs.io/en/latest/external_api/introduction/)
- [Moonraker 打印机查询](https://moonraker.readthedocs.io/en/latest/external_api/printer/)

### 7.3 局域网同步

使用 MultipeerConnectivity 负责局域网发现、连接和加密会话：

- Mac 发布固定 service type，并始终作为 hub。
- iPhone/iPad 只浏览和连接 hub，不互相同步。
- `MCSession` 使用 `.required` 加密。
- 首次连接增加应用层六位配对码，配对身份与令牌存入 Keychain。
- 消息使用带 `protocolVersion` 的 Codable JSON envelope。
- Mac 保存权威 SwiftData 库、全局递增 `hubSequence` 和变化日志。
- 客户端保存本地镜像、`lastHubSequence` 和待发送 outbox。
- 首次配对或序列断档时传输完整快照；正常情况只传增量。
- 每个操作使用 UUID 幂等；重试不得造成重复打印任务或重复扣减。
- 客户端离线操作按到达 Mac 的顺序应用。个人单用户场景采用最后一次已接受编辑覆盖旧编辑；打印扣减和校准必须作为独立操作，不直接静默覆盖数据库字段。
- 同步只在 App 活跃时保证运行；不承诺 iOS 后台持续同步。

### 7.4 数据所有权

- Mac 是权威库和唯一 K2 监听者，避免多设备重复导入任务。
- 移动端可离线创建或编辑数据，但其操作在 Mac 确认前显示“待同步”。
- Mac 不在线时，移动端展示最后一次同步数据。
- Mac 恢复后，客户端先推送 outbox，再拉取 Mac 的后续变化。

## 8. 错误处理

- **本地网络权限被拒绝**：解释用途并提供跳转系统设置入口；本地库存仍可用。
- **Mac 不可达**：显示离线状态和上次同步时间，操作进入 outbox。
- **配对失败**：码过期、设备被撤销和协议版本不兼容分别提示。
- **K2 不可达**：指数退避重连；用户可立即手动重试。
- **K2 API 字段缺失**：忽略未知字段；关键字段不足时创建待确认任务。
- **重复任务事件**：由 `externalJobKey` 和幂等 operation ID 拦截。
- **耗材不足**：禁止自动扣成负数并转入待确认。
- **槽位未绑定**：保留任务和用量，不修改库存。
- **同步协议不兼容**：停止应用远端操作，要求升级所有设备，不删除本地数据。
- **数据库迁移失败**：保留原数据库，显示恢复提示；不自动清空用户数据。

## 9. 测试方案

### 9.1 单元测试

- 毫米长度到克数的换算。
- 校准、扣减、负库存保护。
- CFS 槽位唯一绑定规则。
- 打印任务状态转换和去重。
- operation 幂等、序列推进和 outbox 重试。
- 软删除与增量同步。
- K2 JSON 解码对缺失/新增字段的兼容。

### 9.2 集成测试

- 用 mock Moonraker HTTP/WebSocket 服务模拟 printing、complete、cancelled、error。
- 用脱敏 fixture 验证 K2/CFS 适配器。
- Mac hub 与两个模拟客户端完成首次快照和增量同步。
- 在断网、重复发送、乱序重连情况下不重复扣减。
- Mac 离线时在 iPhone 编辑，恢复后正确合并。

### 9.3 UI 测试

- 新建模板并由模板创建耗材卷。
- 手动创建耗材卷。
- 绑定/解绑四个 CFS 槽位。
- 处理待确认打印记录。
- 称重校准。
- Mac 配对和重新连接。

### 9.4 真机验收

- iPhone 14、iOS 26 通过 Xcode Personal Team 安装并启动。
- 首次请求本地网络权限后能发现 Mac。
- 配对后在任一设备新增耗材，其他设备连接后出现相同数据。
- Mac 监听 K2 打印任务且不会向打印机发送控制命令。
- 同一个任务在断线重连后只导入一次。
- 有可信分槽用量时扣减正确；信息不足时不猜测并要求确认。
- 手动称重校准后所有设备最终一致。

## 10. 完成标准

满足以下条件才可认为首版完成：

1. Xcode 工程可在 iPhone、iPad 模拟器和 Mac 构建。
2. 核心单元测试与集成测试通过。
3. Mac hub、移动客户端、本地库存和离线 outbox 工作正常。
4. K2 标准任务状态读取经过实机验证；未验证的 CFS 字段明确降级为手动。
5. 不存在任何打印机控制 API 调用。
6. 不使用 CloudKit、Supabase、第三方统计或互联网服务。
7. README 说明免费签名 7 天限制、安装步骤、局域网权限、Mac 常驻要求和 K2 配置方法。
