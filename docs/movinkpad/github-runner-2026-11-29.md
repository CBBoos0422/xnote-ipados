# GitHub runner 编译与测试（2026-11-29）

用户要求：同步最新 master 到个人仓库，配置 GitHub runner，把现有编译与测试跑通。
状态：已验证。最终完整云端运行三组全部通过；iPad 模拟器启动、三个运行探针与应用安装启动截图成功。真机验收仍待完成。
本轮边界：同步和推送 CBBoos0422/xnote-ipados、默认分支设置、云端编译与测试；无 Archive、签名、真机安装或发布。

## 分支与环境

- 上游基线：Hshevin/xnote-ipados `ec05b26aca8be69fa0864651a844507685d69361`，从个人 Fork 的 `cf953101` 普通快进同步。
- 个人仓库默认分支改为 `master`，保留 `main`，不修改上游。
- GitHub 托管 ARM64 `macos-15`，明确选择 Xcode 26.0.1；JDK 21，使用仓库 Gradle Wrapper 8.13 和现有 Kotlin 2.2.21。
- Android 使用 `ubuntu-24.04`、SDK 36、Build Tools 36.0.0、NDK 27.0.12077973、CMake 3.22.1。
- runner 镜像会更新，实际镜像版本、SDK、编译器和提交号保存在运行产物中。

## 自动检查

1. Android：`testDebugUnitTest`、`compileDebugAndroidTestKotlin`、`externalNativeBuildDebug`。Android 事件测试仅编译，本轮不运行 Android 模拟器或打包交付 APK。
2. KMP：JVM/Native 测试、macOS/iOS 模拟器/设备框架编译、macOS Swift 调用及模拟器 Swift 类型检查；将模拟器框架打包为 `kmp-simulator-framework` 产物交给应用任务。
3. Swift 和应用：依赖 KMP 任务，运行已有 Swift 测试、无签名 iPad 模拟器构建与设备目标构建；在同一台 iPad 模拟器运行存储、PDFKit 和 Swift/Kotlin 互操作探针；安装开发应用、启动并截图。所有运行使用同一提交的代码与框架。

push 到 `master` 的相关源码、PR 和手动运行均触发。第三方 Actions 固定到完整提交 SHA，工作流仅申请 `contents: read`，不使用 Apple 账号或签名密钥。相同分支的新运行取消旧运行。

三个报告产物保留 7 天：`android-reports`、`swift-ipad-reports`、`kmp-reports`。进入 Actions → 对应运行查看每一步和下载产物；失败仍上传已产生的日志与报告。

## 验收记录

- 首轮 `40791cd3`：Android 环境步骤发现 `sdkmanager` 不在 PATH；调整为从 `ANDROID_HOME/cmdline-tools` 定位工具。Swift/iPad 组通过；KMP 的 10 项 JVM、7 项 Native 测试和框架编译通过，等待模拟器时被下一次提交取消。
- 第二轮源码 `403f1a9e0529e50cf1749f403ded4f646fbbc717`：[运行记录](https://github.com/CBBoos0422/xnote-ipados/actions/runs/46252903778)。Android 编译通过，XML 报告为 238 个测试套件、2706 项测试，失败/错误/跳过均为 0。Swift 14 项测试通过，模拟器及无签名设备目标均构建成功，存储/PDFKit 探针、应用安装启动与截图通过。
- 第二轮 KMP 任务在模拟器准备阶段达到 8 分钟超时，尚未开始该轮 KMP 测试；单任务重跑后仍长时间停留在准备阶段。将 KMP 框架生成和模拟器运行分离，三个 iOS 探针共用应用任务的模拟器，避免重复启动。没有删除或跳过互操作测试。
- 第三轮 `f1d05d739949f9ff00d0eca881625038b165f5da`：[运行记录](https://github.com/CBBoos0422/xnote-ipados/actions/runs/46254178970)。Android 与 KMP 两组通过，下载 XML 核对 Android 为 2706 项、KMP 为 JVM 10 项和 Native 7 项，失败/错误/跳过均为 0；macOS Swift 互操作通过，iOS 设备框架构建成功。Swift 14 项测试及模拟器与设备编译通过；日志定位到 `simctl boot`，运行时和设备枚举正常，尚未进入 `bootstatus` 就达到 8 分钟上限。
- 针对启动卡点，改为直接等待 `simctl boot` 的进程结束，避免 `Open3.capture2` 因后台进程持有管道而等待 EOF 的可能性；启动/就绪检查分别限时 120/180 秒，超时记录进程列表并只终止本脚本创建的命令进程组。下述完整运行已通过，但单次成功不证明管道继承是此前超时的唯一根因。
- 最终源码 `1e052710ec99ee4333d48a06806eb7bc723e3be0`：[成功运行 #4](https://github.com/CBBoos0422/xnote-ipados/actions/runs/46255600765)，2026-11-29 19:15（北京时间）完成，三个 job 均为 `success`。`simctl boot` 1.8 秒返回，`bootstatus` 61.9 秒就绪，包含枚举的整个启动步骤约 85 秒。未跳过测试或弱化通过条件。
- 实测 Apple 环境：macOS 15.8.2 ARM64，镜像 `20261123.0558.1`，Xcode 26.0.1 / Swift 6.2，iOS 26.0.1 的 iPad Pro 13-inch (M5) 模拟器。

### 最终验收结果

| 项目 | 结果 |
| --- | --- |
| Android 单元测试 | 238 个套件、2706 项，失败/错误/跳过均为 0 |
| Android 编译 | 应用测试所需代码、仪器测试源码、ARM64 原生 C/C++ 均通过 |
| KMP 测试 | JVM 10 项、macOS Native 7 项，失败/错误/跳过均为 0 |
| KMP 框架 | macOS、iOS Simulator ARM64、iOS 设备 ARM64 均构建成功 |
| Swift 测试 | 14 项、0 失败 |
| iPad 应用 | 模拟器及无签名设备目标均构建成功 |
| iOS 存储探针 | PDF 对象去重、原字节保留、租约与回收通过 |
| iOS PDFKit 探针 | 旋转、裁剪坐标、文本命中、预览、字节和租约通过 |
| Swift/Kotlin 运行探针 | macOS 与 iOS 模拟器内的几何、样本编解码与错误边界均通过 |
| 应用启动 | `com.xnotes.ipados.probe` 安装、启动、截图通过，截图核对为现有输入探针界面 |

成功运行的 `swift-ipad-reports` 包含 `selected-simulator.json`、`storage.log`、`pdf.log`、`ios-interop.log`、`launch.log` 和 `ipad.png`。Android/KMP 的 XML 测试报告分别在对应报告产物中。后续只更新本文档的提交不重复运行源码检查；上面的源码 SHA 是实际通过验证的版本。

模拟器初始化偶发卡顿有 runner 项目的相关记录（[issue 15247](https://github.com/actions/runner-images/issues/15247)），仅作为排查线索，不据此认定本次超时根因。遇到纯环境启动超时可在运行页面只重跑失败任务；编译错误或测试断言失败仍须修复代码，不能跳过测试。

## 验证边界

模拟器启动截图不是 UI 自动操作验收；本轮没有增加 XCUITest，不宣称系统文件选择、PDF 翻页等交互已经验收。无签名设备编译不产生可直接安装的 IPA。当前工具链运行时不证明最低 iPadOS 15.6 的运行兼容；Apple Pencil、Metal 性能、实际文件提供者和大型 PDF 仍须真机验证。
