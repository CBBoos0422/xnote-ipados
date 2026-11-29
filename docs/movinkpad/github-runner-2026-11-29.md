# GitHub runner 编译与测试（2026-11-29）

用户要求：同步最新 master 到个人仓库，配置 GitHub runner，把现有编译与测试跑通。
状态：工作流已提交，正在验证云端运行；最终结果以下方验收记录为准。
本轮边界：同步和推送 CBBoos0422/xnote-ipados、默认分支设置、云端编译与测试；无 Archive、签名、真机安装或发布。

## 分支与环境

- 上游基线：Hshevin/xnote-ipados `ec05b26aca8be69fa0864651a844507685d69361`，从个人 Fork 的 `cf953101` 普通快进同步。
- 个人仓库默认分支改为 `master`，保留 `main`，不修改上游。
- GitHub 托管 ARM64 `macos-15`，明确选择 Xcode 26.0.1；JDK 21，使用仓库 Gradle Wrapper 8.13 和现有 Kotlin 2.2.21。
- Android 使用 `ubuntu-24.04`、SDK 36、Build Tools 36.0.0、NDK 27.0.12077973、CMake 3.22.1。
- runner 镜像会更新，实际镜像版本、SDK、编译器和提交号保存在运行产物中。

## 自动检查

1. Android：`testDebugUnitTest`、`compileDebugAndroidTestKotlin`、`externalNativeBuildDebug`。Android 事件测试仅编译，本轮不运行 Android 模拟器或打包交付 APK。
2. Swift 和应用：已有 Swift 测试、无签名 iPad 模拟器构建与设备目标构建；在匹配 SDK 的已安装 iPad 模拟器运行存储和 PDFKit 探针；安装开发应用、启动并截图。
3. KMP：JVM/Native 测试、macOS/iOS 模拟器/设备框架编译、macOS Swift 调用、模拟器 Swift 类型检查及 iOS 内实际互操作。

push 到 `master` 的相关源码、PR 和手动运行均触发。第三方 Actions 固定到完整提交 SHA，工作流仅申请 `contents: read`，不使用 Apple 账号或签名密钥。相同分支的新运行取消旧运行。

三个报告产物保留 7 天：`android-reports`、`swift-ipad-reports`、`kmp-reports`。进入 Actions → 对应运行查看每一步和下载产物；失败仍上传已产生的日志与报告。

## 验收记录

- 首轮 `40791cd3`：Android 环境步骤发现 `sdkmanager` 不在 PATH；调整为从 `ANDROID_HOME/cmdline-tools` 定位工具。
- 最终运行链接、测试数量和结果将在本轮完成后补充。

## 验证边界

模拟器启动截图不是 UI 自动操作验收；本轮没有增加 XCUITest，不宣称系统文件选择、PDF 翻页等交互已经验收。无签名设备编译不产生可直接安装的 IPA。当前工具链运行时不证明最低 iPadOS 15.6 的运行兼容；Apple Pencil、Metal 性能、实际文件提供者和大型 PDF 仍须真机验证。
