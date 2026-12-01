# Intel macOS runner 编译调试（2026-12-01）

用户要求：macOS ARM64 多次未分配到机器，继续使用 GitHub 的 Intel macOS runner 编译调试现有 iPadOS 功能。
状态：已实现双宿主架构配置；实际 Xcode 编译、探针与 UI 结果以本分支 runner 为准，尚待验证。
本轮边界：基于工作区功能 PR #17，独立基础设施 PR；允许推送及 runner 验证，不改 Android 产品，不签名、不 Archive、不安装或发布。

- 自动构建默认 `macos-15-intel`；手动运行可选 `macos-15` 保留 ARM64 验证。两端保持 Xcode 26.0.1、JDK 21、现有 Kotlin/Gradle、最低 iPadOS 15.6。
- 宿主为 Intel 时，KMP Native 测试使用 `macosX64`，模拟器使用 `iosX64`；Apple Silicon 仍使用 `macosArm64` / `iosSimulatorArm64`。真实设备始终构建 `iosArm64`，无签名编译不等同于真机验收。
- Swift 命令行探针、应用、XCUITest 与 KMP framework 同步选择架构；跨 job 产物同时校验源码 SHA 与模拟器架构，防止加载错误切片。单模拟器顺序执行、超时、截图、录像、xcresult 和 `ci-gate` 均保留。
- 镜像所列工具链依据：[GitHub macOS 15 Intel 镜像清单](https://github.com/actions/runner-images/blob/main/images/macos/macos-15-Readme.md)。实际工具链和镜像版本记录在运行产物 `environment.log`。
- 本地可执行架构选择、未知架构拒绝、CI gate/范围选择、脚本语法和项目生成一致性检查；Swift/Xcode/Kotlin Native 必须以 runner 实际执行为准。

Intel 模拟器结果不能替代 ARM64 模拟器、真实 Pencil 或 iPad GPU/性能验收；此改动也不保证 Intel 池始终有空闲机器。
