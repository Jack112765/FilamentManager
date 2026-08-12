# 耗材管家

一款面向个人使用的原生 SwiftUI 多平台 App，用于管理 3D 打印耗材、Creality K2 Combo 打印任务与单台四槽 CFS。Mac 保存权威数据库并担任家庭局域网同步中心；iPhone/iPad 保留离线副本，回到同一 Wi‑Fi 后同步。

## 已实现

- 耗材新增、编辑、搜索、材质筛选、详情、归档和称重校准。
- 13 个经典颜色色卡一键选择，并保留自定义颜色名称与 Hex。
- 常用耗材模板新增、编辑、删除和快速录入。
- A1–A4 CFS 手动绑定、换槽确认、解绑，并保证一卷耗材只绑定一个槽位。
- Mac 端通过 Moonraker 标准只读接口连接 K2，读取当前/完成任务。
- 只有可信分槽用量且库存足够时才自动扣减；标准总长度数据进入待确认，不会猜测分摊。
- SwiftData 本地数据库、毫克整数存储、幂等操作日志和软删除。
- Mac 中心与 iPhone/iPad 之间的 MultipeerConnectivity 加密局域网发现、六位配对码、离线 outbox、快照与增量同步。
- iPhone 四 Tab、iPad/Mac 分栏、简体中文、深色模式、动态字体和基础 VoiceOver 标签。
- iOS/iPadOS/macOS 26 部署目标，Swift 6 严格并发检查，无第三方运行时依赖。

## 安装到 iPhone 14

前提：Mac 已安装 Xcode 26，iPhone 14 运行 iOS 26 或更高版本。免费 Apple ID 可以使用 Personal Team 安装，但签名通常约 7 天后需要重新运行安装。

1. 首次启动 Xcode 时完成组件安装并接受许可。若命令行提示许可未接受，可在终端运行 `sudo xcodebuild -license accept`。
2. 在 Xcode 的 **Settings → Accounts** 登录你的 Apple ID。
3. 双击 `FilamentManager.xcodeproj` 打开工程。
4. 选中蓝色工程图标，再选 **FilamentManager target → Signing & Capabilities**。
5. 保持 **Automatically manage signing** 开启，在 **Team** 选择你的 Personal Team。
6. 如果 Bundle Identifier 冲突，改成只属于你的值，例如 `com.你的名字.FilamentManager`。
7. 用数据线连接 iPhone，双方点“信任”；按系统提示在 iPhone 的 **设置 → 隐私与安全性 → 开发者模式** 开启开发者模式并重启。
8. 在 Xcode 顶部运行目标选择你的 iPhone，按 **⌘R**。首次打开 App 时允许“本地网络”权限。

Mac 端可在运行目标中选择 **My Mac** 后按 **⌘R**。接受 Xcode 许可后，也可运行 `script/build_and_run.sh` 构建并启动 Mac 版。

## 首次使用

### 局域网同步

1. 在 Mac 版打开 **设置 → 局域网同步**，记下六位一次性配对码。
2. 确保 iPhone 与 Mac 在同一 Wi‑Fi，且没有开启阻断本地设备访问的访客网络或 VPN 设置。
3. 在 iPhone 版打开 **设置 → 局域网同步**，选择发现的 Mac，输入配对码。
4. 首次同步下载完整快照；之后 App 活跃且位于同一局域网时自动重连并同步增量。

本项目按最终确认的范围只做局域网同步，不使用 CloudKit、Supabase、账号服务或公网服务器；离开家庭网络时仍可离线管理，回家后再同步。

### 连接 K2 Combo

1. 只在 Mac 版打开 **设置 → K2 打印机**。
2. 输入 K2 的局域网 IP/主机名，端口默认 `4408`；固件要求时填写 Moonraker API Key。
3. 点击“测试并连接”。API Key 仅保存在 Mac Keychain，不同步到手机。
4. App 只允许 `/printer/info`、对象列表/查询和只读 WebSocket 订阅；启动、暂停、取消、上传与 G-code 请求在代码层被拒绝。

不同 K2 固件暴露的接口可能不同。标准 `print_stats` 可自动获取打印任务；Creality CFS/RFID 的私有字段尚未经过你的真机响应验证，因此本版明确退回手动槽位绑定，不会编造字段或错误扣料。

## 数据与限制

- Mac 是权威同步中心，建议同步前先启动 Mac 版。
- iPhone/iPad 仅在 App 活跃且同一局域网时同步，不支持互联网远程同步。
- 取消、失败、缺少分槽数据、槽位未绑定或库存不足的任务一律待手动确认。
- 自动扣减使用打印开始时冻结的 CFS 槽位绑定；打印中途才连接 App 或缺少开始绑定时只进入待确认，避免换槽后扣错新卷。
- K2 与 CFS 真机兼容性仍需在你的实际固件上验证；库存、称重和手动 CFS 管理不依赖打印机连接。
- 首版只支持一台 K2 Combo 与一台 CFS。库存会在你的 Mac/iPhone/iPad 间同步，但 CFS 槽位不能跨多台打印机共用；多打印机需要为槽位绑定增加打印机 ID 后再启用。
- 数据保存在各设备的 SwiftData 容器中。删除 App 会删除该设备本地副本，操作前请先确保已同步到 Mac。

## 开发与验证

工程包含 `FilamentManagerTests`、`FilamentManagerUITests` 和纯核心 `Package.swift`。常用命令：

```bash
xcodebuild -project FilamentManager.xcodeproj \
  -scheme FilamentManager \
  -destination 'platform=macOS' test

swift test
```

如果命令提示 Xcode 许可或首次启动插件未初始化，请先完成本 README 的安装步骤 1，然后重新运行。
