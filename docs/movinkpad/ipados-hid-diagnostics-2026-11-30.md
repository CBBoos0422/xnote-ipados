# 模拟器 HID 诊断补全（2026-11-30）

用户要求：解决 iPad 模拟器验证问题，环境失败保留证据，不以重跑或跳过检查掩盖失败。
状态：修正已确认的采样遗漏，待 runner 验证；间歇启动超时根因未确定。
本轮边界：独立 CI 诊断 PR，只读采样，不改变启动预算、工具链或应用代码，不签名、不安装、不发布。

串行启动在 [46296041833](https://github.com/CBBoos0422/xnote-ipados/actions/runs/46296041833) 完整通过，但接入手写后 [46298011421](https://github.com/CBBoos0422/xnote-ipados/actions/runs/46298011421) 的首个 iOS 26 环境仍在等待就绪时超时，不能将 PR #6 视作所有 HID 故障的修复。

检查已保存的进程清单，主机驱动实际命令为 `/System/Library/DriverExtensions/com.apple.AppleUserHIDDrivers.dext/com.apple.AppleUserHIDDrivers` 后跟多个参数。原脚本对整条命令调用 `File.basename`，又使用不含 `com.apple.` 的名字匹配，因此没有采到这个驱动；不能把缺少采样文件解释为驱动没有运行。

现在只提取可执行文件名，精确匹配已观察到的 hidd、AppleUserHIDDrivers 和 CoreSimulatorService。模拟器内部仅采样本次设备 launchd_sim 的 SpringBoard、backboardd 和 CoreSimulatorBridge 子进程。每项采样仍有独立超时，不重启或杀死系统服务。

启动成功也保存 `ready-` 前缀的同类采样，用于比较健康与阻塞状态。诊断不改变 bootstatus 和真实 UI 的通过条件，也不证明特定服务就是根因。本地 diff 检查通过；Ruby 执行和完整 CI 结果仍待记录。
