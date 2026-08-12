# 耗材管家实施计划（当前入口）

原始计划曾假设 K2/Moonraker 可以自动提供任务状态。由于没有 K2 固件开放这些接口的官方依据，该假设已撤回，相关 WebSocket 导入与自动扣料生产代码已删除。

当前实施与验证分为：

1. 本地库存、经典/自定义颜色、模板、CFS 手动绑定和称重校准。
2. Mac 中心与 iPhone/iPad 的加密局域网同步、离线 outbox 和幂等操作。
3. 端侧截图选择、Apple Vision OCR、可编辑核对、确定性任务 ID 和待确认用量。
4. 原子且幂等的单卷确认扣料。
5. 实验性打印机诊断仅查询基本信息与对象列表，并且只能由用户显式触发。
6. iOS 26 模拟器完整测试、Vision 真图测试、UI 测试、macOS 构建、Swift Package 测试和交付 ZIP 校验。

截图功能的可执行计划见 [2026-08-12-screenshot-task-import.md](2026-08-12-screenshot-task-import.md)。完整产品需求见 `outputs/filament-manager-requirements-and-prompt.md`。
