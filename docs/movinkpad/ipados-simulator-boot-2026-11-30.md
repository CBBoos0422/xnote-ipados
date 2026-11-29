# iPad 模拟器单一启动入口（2026-11-30）

用户要求：利用 GitHub runner 边开发边验收 iPadOS；环境失败保留诊断，不能把未运行的 UI 用例计为通过。
状态：已实现启动入口修复，待 runner 验证；BackBoard/HID 的间歇超时仍未确认根因。
本轮边界：独立 CI PR、编译与模拟器检查；不升级工具链、不签名、不安装、不发布。

## 观察与变更

- 手写阶段 `413e6b43` 的 [46291731526](https://github.com/CBBoos0422/xnote-ipados/actions/runs/46291731526) 首个环境通过 35 项 Swift 和双目标编译，但 `bootstatus -b` 在等待 BackBoard 时超过 300 秒；失败产物保留，其他矩阵任务继续。
- PDF 容器 `02ce0f4b` 的 [46292526948](https://github.com/CBBoos0422/xnote-ipados/actions/runs/46292526948) 通过 39 项 Swift 和双目标编译，但启动立即返回 CoreSimulator code 405：`Unable to boot device in current state: Booted`。其 UI 和后续探针未执行。
- 该脚本先用 `Simulator -CurrentDeviceUDID` 选择设备，再由 `bootstatus -b` 启动同一设备。前端也会启动设备，错误与两个入口之间的竞态一致；此前的前端诊断改动已经有 BackBoard 超时反例，未证明能解决 HID 问题。
- 删除前端启动，仅由一个 `bootstatus -b` 命令负责启动和等待。300 秒预算、实际就绪要求、固定 Xcode/runtime 选择及独立设备不变。
- 非零退出现在也收集状态、系统/guest 日志及进程采样，不再只有超时才保留详细诊断。失败始终返回失败，不把 `Booted` 字样当作成功，也不自动重复执行同一命令掩盖失败。

本修复不声称所有模拟器故障已解决。新的完整运行与后续手写扩展验收仍必须通过，才能合并相应功能。
