# iPad 模拟器单一启动入口（2026-11-30）

用户要求：利用 GitHub runner 边开发边验收 iPadOS；环境失败保留诊断，不能把未运行的 UI 用例计为通过。
状态：已实现启动入口修复，待 runner 验证；BackBoard/HID 的间歇超时仍未确认根因。
本轮边界：独立 CI PR、编译与模拟器检查；不升级工具链、不签名、不安装、不发布。

## 观察与变更

- 手写阶段 `413e6b43` 的 [46291731526](https://github.com/CBBoos0422/xnote-ipados/actions/runs/46291731526) 首个环境通过 35 项 Swift 和双目标编译，但 `bootstatus -b` 在等待 BackBoard 时超过 300 秒；失败产物保留，其他矩阵任务继续。
- PDF 容器 `02ce0f4b` 的 [46292526948](https://github.com/CBBoos0422/xnote-ipados/actions/runs/46292526948) 通过 39 项 Swift 和双目标编译，但启动立即返回 CoreSimulator code 405：`Unable to boot device in current state: Booted`。其 UI 和后续探针未执行。
- 该脚本先用 `Simulator -CurrentDeviceUDID` 选择设备，再由 `bootstatus -b` 启动同一设备。前端也会启动设备，错误与两个入口之间的竞态一致；此前的前端诊断改动已经有 BackBoard 超时反例，未证明能解决 HID 问题。
- 初次候选删除前端启动，仅由一个 `bootstatus -b` 命令负责启动和等待。该候选 `8b370044` 的 [46293533521](https://github.com/CBBoos0422/xnote-ipados/actions/runs/46293533521) 首次和一次环境重跑均在 BackBoard 等待处超时；28 项 Swift、KMP、格式参考和双目标构建通过，UI 未执行。重跑产物 SHA-256 为 `4b34c5c78fb34fa9d25db4af995e149267989efc49327b6a5bf8275a9b69f7a9`，采样仍停在 `IOHIDEventSystemClientCreateWithType` / `io_hideventsystem_open`。不再重复同一候选。
- 当前候选改为串行的 `simctl boot` → 连接当前设备的 Simulator 前端 → `bootstatus`（不带 `-b`）。先等待唯一启动命令返回，前端才连接，监听端不再发起第二次启动；保留此前有 UI 成功证据的前端环境。三步共享原有 300 秒总预算，工具链和真实就绪要求不变。是否改善环境稳定性仍需新运行证据。
- 非零退出现在也收集状态、系统/guest 日志及进程采样，不再只有超时才保留详细诊断。失败始终返回失败，不把 `Booted` 字样当作成功，也不自动重复执行同一命令掩盖失败。

本修复不声称所有模拟器故障已解决。新的完整运行与后续手写扩展验收仍必须通过，才能合并相应功能。
