# 耗材管家总体设计（当前版）

## 产品范围

耗材管家是一款个人使用的原生 SwiftUI App，支持 iPhone 14（iOS 26+）、iPadOS 26 和 macOS 26。它管理耗材库存、经典与自定义颜色、常用模板、称重校准和一台四槽 CFS。

Mac 是家庭局域网内的权威数据中心，iPhone/iPad 保存可离线使用的 SwiftData 副本。同一局域网且 App 活跃时，通过加密 MultipeerConnectivity 会话同步；不使用 CloudKit、Supabase、账号系统或互联网服务器。

## 打印任务来源

Creality 官方校准资料只说明特定校准场景可访问本地 Fluidd，并不代表 K2/CFS 对外开放任务历史、固件或耗材 API。因此首版不从 K2 API 自动导入任务，也不根据未验证接口自动扣料。

可靠主流程见 [截图导入打印任务设计](2026-08-12-screenshot-task-import-design.md)：

1. 用户在 iPhone 或 Mac 选择创想云/打印机 App 的任务截图。
2. Apple Vision 在设备本地 OCR，图片不上传。
3. 用户核对任务名称、结果、时间和耗材克数。
4. 导入只生成待确认任务。
5. 用户选择真正使用的耗材卷并确认克数后，才以原子、幂等事务扣减该卷。

Mac 可以保留实验性只读兼容诊断，但必须由用户显式触发，只查询打印机基本信息和对象列表；不订阅任务、不导入记录、不修改库存，也不发送控制指令。

## 核心安全规则

- 相同截图使用图片摘要、图片内序号和确定性 UUID 去重，跨设备离线导入仍指向同一任务。
- 截图 OCR 结果始终可编辑；无法确认的信息不猜测。
- 确认扣料在一个 SwiftData 事务中同时更新耗材、用量、任务和操作日志；重复确认不能重复扣减。
- 一次确认只影响用户选择的一卷耗材，不会影响所有打印机、所有 CFS 槽位或所有耗材。
- 剩余量不能变成负数；取消、失败、未知或用量不明的任务仍需用户确认。
- 所有打印机路径默认拒绝；实验性诊断只允许只读基本信息和对象列表。

## 详细需求

完整字段、页面、同步协议、测试与验收要求见：

- `outputs/filament-manager-requirements-and-prompt.md`
- `outputs/filament-manager-installation.md`
- `docs/superpowers/specs/2026-08-12-screenshot-task-import-design.md`
