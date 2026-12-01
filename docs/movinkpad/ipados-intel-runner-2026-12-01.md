# Intel macOS runner 编译调试（2026-12-01）

用户要求：macOS ARM64 多次未分配到机器，继续使用 GitHub 的 Intel macOS runner 编译调试现有 iPadOS 功能。
状态：已实现双宿主架构配置，Intel 模拟器与 ARM64 设备编译通过；Metal/PDF 与完整 UI 验收尚未通过。
本轮边界：基于工作区功能 PR #17，独立基础设施 PR；允许推送及 runner 验证，不改 Android 产品，不签名、不 Archive、不安装或发布。

- 自动构建默认 `macos-15-intel`；手动运行可选 `macos-15` 保留 ARM64 验证。两端保持 Xcode 26.0.1、JDK 21、现有 Kotlin/Gradle、最低 iPadOS 15.6。
- 宿主为 Intel 时，KMP Native 测试使用 `macosX64`，模拟器使用 `iosX64`；Apple Silicon 仍使用 `macosArm64` / `iosSimulatorArm64`。真实设备始终构建 `iosArm64`，无签名编译不等同于真机验收。
- Swift 命令行探针、应用、XCUITest 与 KMP framework 同步选择架构；跨 job 产物同时校验源码 SHA 与模拟器架构，防止加载错误切片。单模拟器顺序执行、超时、截图、录像、xcresult 和 `ci-gate` 均保留。
- 镜像所列工具链依据：[GitHub macOS 15 Intel 镜像清单](https://github.com/actions/runner-images/blob/main/images/macos/macos-15-Readme.md)。实际工具链和镜像版本记录在运行产物 `environment.log`。
- 本地可执行架构选择、未知架构拒绝、CI gate/范围选择、脚本语法和项目生成一致性检查；Swift/Xcode/Kotlin Native 必须以 runner 实际执行为准。

Intel 模拟器结果不能替代 ARM64 模拟器、真实 Pencil 或 iPad GPU/性能验收；此改动也不保证 Intel 池始终有空闲机器。

## 首轮实际执行

[运行 46605848082](https://github.com/CBBoos0422/xnote-ipados/actions/runs/46605848082)（`95f435b8`）已取得 Intel 机器：日志确认 `x86_64`、Xcode 26.0.1、Kotlin 2.2.21。Linux 格式对照、KMP JVM/Native 测试、Swift 互操作、模拟器与设备共享框架均通过；无签名 iPad 设备目标也已 `BUILD SUCCEEDED`。

Swift 包执行 56 项测试，3 个 Metal 渲染用例失败，共 11 条失败断言；日志包含全零像素及 GPU Hang。测试把纹理强制设为 `.shared`，不适用于 Intel GPU。修正为系统默认纹理存储方式，在 macOS 的 managed 纹理读回前显式同步，并直接抛出 GPU 命令错误，避免以无效像素继续断言。依据：[Apple 资源存储模式](https://developer.apple.com/documentation/metal/setting-resource-storage-modes)、[managed 资源同步](https://developer.apple.com/documentation/metal/synchronizing-a-managed-resource-in-macos)。不跳过测试，不放宽像素容差；修复效果待新提交验证。

单元测试与模拟器应用编译仍共同决定检查结果，但单测失败后也继续收集应用编译证据，最终保留非零退出状态。

首轮 iOS 存储、PDF、Swift/Kotlin 与崩溃恢复探针通过。UI 测试工程编译成功，8 个用例通过；两个 PDF 显示用例失败，删除确认遇到同一按钮被嵌套暴露为两个 AX 节点，旋转测试期间 SimMetalHost 连接中断并最终触发 12 分钟超时。格式往返步骤因前置单测失败导致对照产物恢复被跳过，未取得格式验收证据。

后续修正保留失败门禁但允许独立步骤恢复对照产物；删除确认定位限定为 sheet 内第一个匹配节点。画布裁剪按实际 drawable 的两轴分别换算并限制在纹理内，覆盖旋转过程中尺寸不同步的边界；这不构成已确认 SimMetalHost 崩溃根因。测试构建补充 PDF 准备/GPU 错误日志，并在 UI 步骤异常后另行保存终态截图和诊断。所有修正效果待下一轮验证。

## 后续实际执行

`0cb1a1ae` 的新增裁剪函数因缺少显式 `CoreGraphics` 导入编译失败，已在 `ef122938` 修正。[运行 46614390322](https://github.com/CBBoos0422/xnote-ipados/actions/runs/46614390322) 确认模拟器应用和无签名设备应用均编译通过；57 项 Swift 测试中 56 项通过，包括新增裁剪测试及两个混色渲染测试，仅 PDF 纹理叠加测试仍报 GPU Hang。该轮模拟器启动在原有 300 秒预算内未就绪，后续 iOS/UI 流程未运行，不算通过；首轮 UI 问题仍待复验。

为及时定位剩余渲染问题，Swift 包单测独立为 `swift-unit` 必需任务，启用 Apple Metal API 校验和命令编码器错误报告；应用任务独立执行编译和模拟器验证，`ci-gate` 同时要求两者成功。并非跳过或放宽 GPU 测试。依据：[Apple Metal API 校验](https://developer.apple.com/documentation/xcode/validating-your-apps-metal-api-usage)。

[运行 46641431522](https://github.com/CBBoos0422/xnote-ipados/actions/runs/46641431522) 的独立单测确认 GPU 为 `Apple Paravirtual device`；两个混色用例通过，PDF 绘制在 `setDepthStencilState(nil)` 处被 Metal API 校验中止：`depthStencilState must not be nil`。正式渲染器改为显式、关闭深度写入及模板测试的状态对象，保持底稿合成语义；此修复需要后续运行验证。

[运行 46642205052](https://github.com/CBBoos0422/xnote-ipados/actions/runs/46642205052)（`1e229b5f`）57 项 Swift 测试全部通过，Metal API 校验开启；两种应用目标、共享核心、iOS 存储/PDF/恢复探针及全部 8 份黄金文档的两轮往返均通过。模拟器成功启动。UI 前 7 项全部通过，包含原先失败的 PDF 重关联和便携包保存重开；随后旧的整批 12 分钟预算耗尽，页面管理刚开始、其余流程未执行完，该运行的门禁仍为失败。

这 7 项 UI 的实际执行时间已达约 10 分钟，另有测试构建和启动开销。因此将一次测试构建独立为 8 分钟步骤，全部 12 个用例分为 core/content 两组，每组仍限 12 分钟，在同一模拟器顺序执行。静态检查保证所有 UI 测试类恰好属于一组；截图清单按组验证，分别保留录像与 xcresult。单个断言等待时间、像素容差和启动预算均未修改。应用 job 总预算随两个独立测试组调整为 50 分钟，待新运行确认完整覆盖。

[运行 46648712296](https://github.com/CBBoos0422/xnote-ipados/actions/runs/46648712296) 已完整执行 12 个 UI 用例，9 项通过：核心组仅旋转后的把手边界断言失败，删除页面用例已通过；内容组图层撤销后的对象计数和 PDF 页面加载失败。截图显示拖动后的工具栏确有右侧越界，修正为内容直接测量尺寸及左上角定位，并加强拖动/旋转后整个工具栏的边界断言。所有用例启动时明确设置矩阵方向，避免上一失败流程遗留方向。

本轮 PDF 失败期间系统 `SimMetalHost` 留有 METAL 101 崩溃报告，报告提到此前 GPU 错误导致后续提交被忽略；尚不能据此断定是应用、模拟器或宿主问题。新增应用抗锯齿路径的 GPU 像素测试，UI 应用开启 Metal API 校验，并导出完整 xcresult diagnostics，继续定位，不把宿主崩溃或前次成功当作本次通过。

[运行 46656783266](https://github.com/CBBoos0422/xnote-ipados/actions/runs/46656783266)（`677df57a`）58 项 Swift 测试全部通过，含启用 Metal API 校验的 4x MSAA/PDF 合成；模拟器与设备编译、共享核心、探针和两轮格式往返均通过。12 个 UI 用例中 8 项通过，两项文档库用例停在 loading，图层操作后的计数及旋转边界失败。两项 PDF UI 均通过，完整应用日志未见 Metal API 校验失败。门禁仍失败，PR 保持草稿。

下一轮修正：画布离屏取消准备任务时递增代次，重挂重新请求快照并请求绘制，drawable 尺寸变化同样触发绘制；补充测试构建的准备/绘制阻塞原因日志。图层用例先关闭会遮挡浮动工具栏的侧栏，再点击撤销。旋转验证仍要求整个工具栏在窗口内，但在原有 10 秒旋转预算内等待子控件坐标更新；无论结果如何先保存旋转截图。以上效果待 runner 验证。

[运行 46668426674](https://github.com/CBBoos0422/xnote-ipados/actions/runs/46668426674)（`c86091db`）Swift/KMP、两种应用编译、全部探针及格式往返通过，但 UI 构建中新加入的诊断日志使用了 Swift 已替换的 `NSStringFromCGSize`。改为 `String(describing:)`；这是仅在测试构建启用的编译错误，本轮未取得 UI 行为验证结果。
