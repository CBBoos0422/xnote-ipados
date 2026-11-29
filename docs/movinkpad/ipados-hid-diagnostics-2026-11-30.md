# 模拟器 HID 诊断补全（2026-11-30）

用户要求：解决 iPad 模拟器验证问题，环境失败保留证据，不以重跑或跳过检查掩盖失败。
状态：首版完整 CI 通过并取得主机驱动采样；补正来宾路径空格解析后待新提交验证。间歇启动超时根因未确定。
本轮边界：独立 CI 诊断 PR，只读采样，不改变启动预算、工具链或应用代码，不签名、不安装、不发布。

串行启动在 [46296041833](https://github.com/CBBoos0422/xnote-ipados/actions/runs/46296041833) 完整通过，但接入手写后 [46298011421](https://github.com/CBBoos0422/xnote-ipados/actions/runs/46298011421) 的首个 iOS 26 环境仍在等待就绪时超时，不能将 PR #6 视作所有 HID 故障的修复。

检查已保存的进程清单，主机驱动实际命令为 `/System/Library/DriverExtensions/com.apple.AppleUserHIDDrivers.dext/com.apple.AppleUserHIDDrivers` 后跟多个参数。原脚本对整条命令调用 `File.basename`，又使用不含 `com.apple.` 的名字匹配，因此没有采到这个驱动；不能把缺少采样文件解释为驱动没有运行。

现在只提取可执行文件名，精确匹配已观察到的 hidd、AppleUserHIDDrivers 和 CoreSimulatorService。模拟器内部仅采样本次设备 launchd_sim 的 SpringBoard、backboardd 和 CoreSimulatorBridge 子进程。每项采样仍有独立超时，不重启或杀死系统服务。

启动成功也保存 `ready-` 前缀的同类采样，用于比较健康与阻塞状态。诊断不改变 bootstatus 和真实 UI 的通过条件，也不证明特定服务就是根因。

首版 `35c0d49` 的 [46300160522](https://github.com/CBBoos0422/xnote-ipados/actions/runs/46300160522) 完整通过：28 项 Swift 测试、双目标编译、KMP/格式对照、实际 iOS 探针与 3 项 UI 测试（89.996 秒）。下载的 Apple 产物 SHA-256 为 `4675a89480395ab2676e387fb56acba74374bda27613ff1cb46d25fbc4cf12bd`，包含 AppleUserHIDDrivers 与 CoreSimulatorService 栈。

产物审查又发现来宾路径含有 `iOS 26.0.simruntime` 空格，按首个空白截断导致 SpringBoard/backboardd 漏采。来宾服务在实际进程清单中不带参数，现直接取完整路径 basename；主机带参数的命令继续使用首字段。hidd 和 CoreSimulatorBridge 的本次采样触及独立 10 秒上限，日志保留为诊断失败，不冒充已有栈，也不放宽启动预算。路径修正后的 runner 结果待记录。
