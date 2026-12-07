# Pencil 二代输入与手指手势隔离（2026-12-02）

用户要求：先完善日常手写，增加正式 Pencil 输入测试；使用 Intel GitHub runner，保持现有主页、侧栏和圆角浮动工具栏。
状态：源码已实现；Intel runner 英文浅色回归通过（66 项 Swift/Metal、13 项 UI、KMP、两种应用构建及格式往返）；中文/夜间/iOS 18.5 和真机待验证。
本轮边界：提交、推送、草稿 PR、runner 验证；不修改 Android 生产源码，不 Archive、签名、安装或发布。

## 实现

- `PencilInput` 是应用正式依赖的纯 Swift 模块，负责系统动作状态、接触身份、时间去重和压力归一化。原 `InputProbe` 保留作历史探针，不能替代正式模块证据。
- UIKit 注册 `UIPencilInteraction`，按系统双击偏好执行橡皮/上一工具切换或打开现有笔刷设置；关闭/未知动作不触发。iPadOS 15.6 保留旧 delegate，17.5 起使用新的 tap delegate，最低版本不变。
- 画笔接触期间的双击延后到正常抬笔；取消/失焦/替换清空待执行动作。手动改变工具优先于待执行动作；笔画仍使用落笔时冻结的样式。
- 接触期间禁用手指 pan/pinch，并取消已经开始的识别，防止累计位移在抬笔后跳变；抬笔后重新识别新的手指手势。Pencil 不加入手指识别器，识别器不取消画布触摸。
- 同批次去重递增时间游标，丢弃重复、倒序和非有限时间。预测独立归约，不推进正式游标。压力截到 0…1；无效压力/最大压力回退 0.5。未改变 `.xnote` 样本格式或普通笔几何。

系统 API 依据：[Apple 双击处理](https://developer.apple.com/documentation/applepencil/handling-double-taps-from-apple-pencil)、[系统偏好枚举](https://developer.apple.com/documentation/uikit/uipencilpreferredaction)。没有新增自定义 Pencil 映射或 Pro 硬件设置。

## 自动验证

- Windows：16 项 CI 脚本测试通过，8 个黄金包 SHA-256 一致；工程重新生成、UI 套件覆盖检查、基线索引及 `git diff --check` 通过。
- 新增 8 项纯 Swift 测试：工具历史、双次动作顺序、笔画结束/取消/身份隔离、手动选择覆盖、面板动作、时间异常与压力边界。已在 Intel macOS / Xcode 26.0.1 上通过，Swift/Metal 共 66 项通过。
- 新增 1 项 XCUITest：测试构建注入保持接触，模拟器实际手指拖动/缩放期间纸面不变；双击动作延后，取消不切换，抬笔后恢复缩放，撤销重做与样本数断言。截图 `17-pencil-contact`；与现有回放保存重开/预测/迟到修正用例一起运行。
- 测试按钮只存在于 `XNOTES_UI_TESTING` 且指定启动参数的构建；注入的是捕获后的事件和系统动作，未模拟实体笔的蓝牙双击或合并触摸生成过程。
- 英文浅色主回归与中文/夜间/iOS 18.5 扩展矩阵均以本次源码 SHA 的 runner 结果为准。未通过门禁前不合并。

### 首次运行证据

PR [#19](https://github.com/CBBoos0422/xnote-ipados/pull/19)；源码 `cbc30a06dc679c8f36d1e007608def78128944a7`；[运行 46868207916 / attempt 1](https://github.com/CBBoos0422/xnote-ipados/actions/runs/46868207916/attempts/1)。之前 `aa9680c6` 的运行因源码修正被替代，不能算完整通过或测试失败后的重跑。

- Swift/Metal 66/66、KMP/JVM/Native/Swift interop、冻结 Android 格式参考通过。模拟器应用、无签名 ARM64 设备目标、UI 测试工程均编译通过；存储/PDF 探针、iOS 互操作与两轮格式往返通过。
- 模拟器启动在原有预算内完成，bootstatus 命令退出 0、约 223 秒；未调整启动/断言时限。
- Core UI 中两个 DocumentLibrary 流程及原有分页笔迹擦除/撤销/保存重开流程通过。PageManagement 在初次插入样本后的 `value == 1` 等待 15 秒超时，尚不能归因于随后出现的系统错误。
- 新 Pencil 用例在 `app.launch()` 阶段遇到 FBSOpenApplicationServiceErrorDomain Code 5，系统报告 SpringBoard 可能崩溃；尚未执行接触回放。之后 Rapid/Probe/Workspace 连续发生 AX 服务不可用/无法完成请求。Core 步骤最终达到原有 12 分钟上限。
- 保留本次失败及诊断；门禁不能记为通过。先检查应用/系统日志，再对环境异常作有记录的同源码失败任务重试，页面就绪失败仍独立跟踪。

诊断产物 `15600088474`（GitHub 记录摘要 `sha256:2219c436f15a079bcde72eb15a692c1e322aafaf75564a79a6fb2da449213f40`）已保留，按范围读取诊断文件，未对整个 ZIP 重算摘要。最早的 `SimMetalHost-2026-12-02-114133.ips` 显示 METAL code 101，来自 `com.apple.backboardd` 的工作负载遭遇 GPU execution error 4（prior/excessive GPU errors / submissions ignored）；随后 SpringBoard 的 METAL code 102 表示与 SimMetalHost 的 XPC 连接中断。这确认了系统图形服务异常，但未证明最初 GPU 错误由谁触发。

PageManagement 的 AX 附件显示 `document.page` 为 `loading`。进程 42008 的共享管线已在 0.016 秒内准备完成；首次 draw 时仍为 `frame=0 renderer=0`，之后未见该进程的 Canvas/GPU 错误记录。页面失败不能简单解释为共享管线编译慢，也不能直接与两分钟后的服务崩溃合并归因。Content 组继续遭遇系统启动/AX/方向设置错误，最终超时；其 xcresult 不完整，core 诊断成功导出。

对相同源码请求 attempt 2，仅重跑失败的 iPad 任务和汇总门禁，复用已成功的框架/格式产物。启动和断言上限保持不变，attempt 1 不删除。

### 同源码复验

[Attempt 2](https://github.com/CBBoos0422/xnote-ipados/actions/runs/46868207916/attempts/2) 已完成：Core 6/8，Content 5/5，共 11/13 项 UI 通过。新增 Pencil 接触流程在 43.119 秒完成，页面管理、分页书写保存重开、连续笔画、工作区、PDF/图层/工具/文件管理均通过。图形服务崩溃没有在这次 UI 步骤日志中复现；不能据此声称已修复其根因。

两项 DocumentLibrary 失败仍保留：后台保存用例在初次创建后的 `document.title` 存在性断言失败（尚未写入样本或重启）；另一项初次纸面 `value == 0` 超时。前者事件记录的点击 `(895.5, 130.5)` 位于按钮矩形 `(839, 106.5, 113, 48)` 中心，失败时界面仍为空首页，没有 busy 或错误对话框。后者 AX 值为 `loading`，共享管线已在 0.018 秒内准备完成，后续 draw 日志为 `frame=0 renderer=1`。现有日志无法确定创建 action 是否执行、几何任务是否发布，故新增仅测试构建的创建入口、画布任务/发布、窗口挂接和 GPU 完成日志，继续诊断，不延长等待断言。

复验产物 `15605530404`，GitHub 摘要 `sha256:740f996d5bf734ee8a3a15b8fc8cb3f43e8bcaf68cf4b441a652176d60059210`；按范围读取日志、AX/点击记录及 `17-pencil-contact` 截图，没有对整个 ZIP 重算摘要。门禁仍失败，不合并。

### 诊断版本运行

源码 `9445d48306428fe58ed96ab492dcd483a67f3a30` 只增加测试构建日志，没有修改功能或等待时限。[运行 46885639801 / attempt 1](https://github.com/CBBoos0422/xnote-ipados/actions/runs/46885639801/attempts/1) 的 Swift/Metal 66 项、KMP、冻结格式参考、模拟器应用及无签名设备目标构建通过；模拟器停在 `Waiting on System App`，耗尽 300 秒总启动预算，UI、探针和 iOS 格式往返步骤未执行。

诊断产物 `15607903710` 已完整下载，SHA-256 重算与 GitHub 一致：`27f600691aa7c1873cb3db71ad71281ae9f79e40b5634dd0b442205995ae5c50`。数据卷仍有 106 GiB 空间；日志出现 backboardd 到 Accessibility UI Server 的 XPC 发送失败，截图、模拟器内部日志和服务采样也发生诊断超时。宿主 hidd 采样处于事件等待，现有证据不能断言 HID 死锁或磁盘不足。此时尚未启动应用，因此没有取得文档库入口/画布发布的新日志。

保留失败后，对同一提交请求一次失败任务重试，复用成功的 KMP/格式产物；未修改启动门槛。最终结果另行登记，不能用这次环境失败覆盖上一提交仍存在的两项 UI 断言失败。

[Attempt 2](https://github.com/CBBoos0422/xnote-ipados/actions/runs/46885639801/attempts/2) 的模拟器启动、存储/PDF 探针、iOS Swift/Kotlin 互操作、两轮格式往返通过。Core UI 8/8 通过（412.492 秒），新增 Pencil 流程 37.644 秒；两个文档库流程分别 52.060 和 71.832 秒通过。Content UI 5/5 通过（333.610 秒），总计 13/13；`ci-gate` 成功。此前断言失败本轮没有复现，但诊断日志不构成功能修复，不声称间歇问题已消除。

本轮截图、录像和 `.xcresult` 上传到产物 `15610543697`，GitHub 摘要 `sha256:dc2a642ffbb2ba96da61d80f88dd6b3d21fa06f672395851e59f99c5ffabab8d`；保留 7 天，未下载整包重算摘要。中文/夜间/iOS 18.5 扩展矩阵未运行，不据英文浅色通过合并 PR。PR #19 仍为草稿。

## 用户设备验收表（全部待执行）

设备：iPad Pro 2018，屏幕尺寸待补；iPadOS 26，补丁/构建号待补；Apple Pencil 二代。Windows 无本地 Xcode。后续签名与安装需另行明确要求。

| 场景 | 操作和观察 | 当前证据 |
| --- | --- | --- |
| 正常书写 | 轻重压、快慢线、斜握，记录连续性和粗细；原始倾角已采集，普通圆笔暂不按倾角变形 | 待真机 |
| 双击 | 在系统设置分别选择关闭、橡皮、上一工具、颜色/属性；正常抬笔与接触中分别触发 | 待真机 |
| 手掌/手指 | 手掌先落、笔先落、双指缩放中落笔、抬笔后重做缩放；纸面不能突然跳动或误提交 | 待真机 |
| 中断 | 锁屏、后台、旋转、翻页/切文档；取消笔画和待切工具不残留 | 待真机 |
| 保存 | 连续书写、撤销重做、立即保存/关闭/重开，核对内容和图层 | runner 回放 + 待真机 |
| 性能 | 记录实际刷新率、输入至显示延迟、长写内存和发热，先测基线再冻结门槛 | 待真机，不用模拟器数字替代 |

本设备不作为悬停、挤压和笔杆旋转硬件验收目标。部分擦除、复杂笔刷、完整图层和 PDF 文字标注不在这一批完成范围内。
