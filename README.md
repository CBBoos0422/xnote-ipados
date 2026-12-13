# XNotes — iPadOS 移植与 Android 参考

本 Fork 当前开发 **iPadOS 15.6 及以上**的原生手写笔记应用，笔记保存在设备上，无需账号或云同步。Android 生产源码冻结，保留作为 MovinkPad 功能及格式兼容参考。iPad 主分支的现状见下方「iPadOS 功能与验证」，不能把 Android 已有功能直接视为 iPad 已完成。

## Android 参考版本的下载与安装

从 [GitHub Releases](https://github.com/Hshevin/xnotes-android/releases) 下载本 fork 的 **ARM64 APK**，在平板上打开安装。已安装本 fork 正式版的用户可用同签名的新版本直接覆盖升级。分支测试包使用独立包名，可与正式版并存，各自保存数据；旧 AI 和双窗格专用测试包不再纳入本地打包。当前分支测试包见[本地交付与验证记录](docs/movinkpad/branch-tests-2026-11-05.md)。

最新本地覆盖更新：[Release 91 ARM64 APK](build/xnotes/XNotes-0.9.7-movinkpad-release91-arm64.apk)，沿用正式包名与签名，包含图层、按键录入、共享 PDF 存储和侧栏更新。验证与设备验收边界见 [Release 91 记录](docs/movinkpad/release-2026-11-02.md#release-91主分支功能合并2026-11-05)，尚未发布到 GitHub。

分支测试更新：图层与按键录入已更新至 test2，可覆盖各自 test1；新增图层侧栏/缩略图及按键交接、取消、工具栏高亮修复，见[打包记录](docs/movinkpad/branch-tests-2026-11-05.md#test2远端分支更新)。

## Android 参考版本的主要功能

- **手写笔记**：使用分页笔记或无限画布，混排手写、文字和图片。
- **PDF 批注**：导入 PDF，在页面上手写或标注文字，保留原始 PDF。
- **双窗格**：并排打开笔记、PDF 或无限画布，也可同时查看同一份分页文档的两个位置。
- **手写笔快捷键（Release 91）**：在「设置 → 输入 → 手写笔按键映射」先录入实体按键，再命名并分配工具、撤销或重做。工具支持按住临时使用或按一下切换；临时使用保持工具栏原有选中状态。旧 Pro Pen 3 配置不迁移，需重新录入。Release 90 及以前仍使用原三键设置。
- **黑白界面**：支持浅色和夜间模式，以灰阶区分界面层级。
- **可选 AI**：在设置中添加一个或多个模型供应商（各自的地址、API 密钥和模型），在输入栏按供应商切换模型，从主菜单打开聊天，或在文档截图后选择「AI」。主动发送时才会将当前对话及所选截图或 PDF 内容发送给配置的供应商；联网搜索默认关闭。

## iPadOS 功能与验证

课堂书写版正在 [PR #25](https://github.com/CBBoos0422/xnote-ipados/pull/25) 中开发，尚未合并或安装。进入笔记后点击浮动栏的「＋」选择纸张模板、几何作图或数学公式。几何模式下用 Pencil 拖出图形，点笔图标回到自由书写。坐标轴从原点向外拖出，刻度间距在作图菜单中设置。公式支持分数、根式、上下标、矩阵和常用符号，双指操作缩放页面，单指双击当前未锁定图层的公式重新编辑。公式使用离线排版子集，不包含手写识别与求值。

笔刷设置中可选中性笔、毛笔或自定义色值，点星标收藏，长按收藏笔取消。橡皮可选局部擦除、仅荧光笔、按色过滤和擦完返回。套索可选矩形，在选区菜单复制或剪切后，从「＋」粘贴到当前视口中心。剪贴内容仅存于应用内存。整库切换后会清空。

纸张设置支持单页或全本，PDF 原件不参与换纸。「＋ → 按尺寸添加页面」支持 A3、A4、A5、B5、Letter、自定义毫米尺寸及横竖方向。新页面继承当前页的内置格线与布局。基础格线沿用原格式，扩展布局和公式编辑能力限 iPad 端，其他客户端可能只显示基础格线和公式源码。请保留原笔记备份。真机延迟、抬笔显示、窗口缩放、文件提供者及 Wi-Fi 导入待复测。

2026-12-07 已通过 [PR #23](https://github.com/CBBoos0422/xnote-ipados/pull/23) 将现有 iPad 功能整合到 `master`，包含手写工作区、PDF、无限画布与图层、笔记网络、整库备份和 Wi-Fi 接收。修复了中断上传的清理时序，并为名称弹层加入清空按钮、空名称保存保护与取消检查。合并前同一提交的普通回归、四组中英文/明暗/iOS 18.5 与 26.0 场景及 ARM 对照全部通过：81 项 Swift/Metal、36 项 CI 脚本，每场景 16 项 UI，并保留截图和录像。证据、环境重试与合并范围见 [runner 验收与合并记录](docs/movinkpad/ipados-runner-merge-2026-12-06.md)。以下开发记录保留实现过程，最终验证状态以该报告为准。真机 Pencil、跨设备 Wi-Fi、真实文件提供者和 iPadOS 15.6 实机运行尚未验收；本次不签名、安装或发布。

2026-12-06 审查升级：Wi-Fi 页面支持最多 10 个文件逐个上传、逐文件结果与停止上传；失败和中断不再消耗接收额度。iPad 收件列表显示数量与文件大小，移除前确认，重复笔记导入保留原件并给出明确提示。切回旧库前验证目录和索引，损坏时保留当前库指针。UI 测试拆分过长的核心组，超时清理仅作用于本次测试进程组。当前测试与边界见 [审查升级验收记录](docs/movinkpad/ipados-review-upgrade-2026-12-06.md)；本轮按用户要求不做真机验证。

整库备份开发分支新增首页「备份与传输」：导出 `.xnotebook`，携带笔记、去重 PDF 原件、关联、文件夹、收藏、图谱位置和回收站。恢复先校验到独立目录，再切换整个库；原库保留，可切回，不自动合并或覆盖同 ID 笔记。Wi-Fi 上传由 iPad 手动开启接收，同网电脑打开完整接收链接，上传后在 iPad 确认导入。使用本地 HTTP，单文件最多 1 GB、接收列表最多 10 个文件/2 GB；大备份请通过“文件”导入。源码已接入，runner 与真机状态见 [备份与传输记录](docs/movinkpad/ipados-library-backup-wifi-2026-12-03.md)。

笔记网络开发分支增加卡片/列表选择页、收藏、手动关联与反向链接，以及可拖动缩放的关系图。首页进入「笔记网络」，或从笔记长按菜单/编辑器链接按钮进入「关联笔记」。关系保存在本机目录中，单篇 `.xnote` 导出暂不携带整个网络；编译与验收状态见 [笔记网络记录](docs/movinkpad/ipados-note-network-2026-12-03.md)。

书写开发分支新增等宽笔、书法笔、逐级粗细调节与荧光笔浓度。入口沿用「笔/荧光笔 → 设置」，不增加常驻工具栏长度；本轮验证进度与边界见 [书写笔刷扩展](docs/movinkpad/ipados-writing-brushes-2026-12-02.md)。

iPadOS 第一版已进入分阶段开发，目标是在保留现有功能、黑白 UI 语义和 `.xnote` Android 双向兼容的基础上，使用 SwiftUI / UIKit / Metal 实现原生 iPad 版本。首个可体验里程碑为分页手写笔记；开发分支已接入文档库、可靠保存、分页 Metal 画布、缩放平移以及笔、荧光笔和整笔橡皮，正在验证完整输入与保存闭环，尚不能作为已验收的日常笔记应用。输入/PDF 开发探针保留在 Debug 构建中。进度与验证边界见[当前实施记录](docs/movinkpad/ipados-development-2026-11-29.md)，逐项范围见[功能台账](docs/movinkpad/ipados-feature-ledger.md)。首版不移植自定义按键录入，改用 Apple Pencil 系统事件。

本 Fork 后续只推进 iPadOS，Android 功能源码保持冻结，用作功能参考与独立格式兼容对照。正式 KMP 核心位于 `shared/`，不接入 Android 生产运行路径。

Pencil 输入开发分支接入二代 Pencil 系统双击偏好、笔画内延后切换和接触期间的手指平移/缩放隔离；新增正式路径采样去重与压力归一化测试。沿用当前浮动工具栏和笔刷设置界面。当前设备验收目标为 iPad Pro 2018 / iPadOS 26 / Pencil 二代，runner 回放不能替代实际双击、掌触和延迟测试；本轮状态与真机步骤见 [Pencil 输入记录](docs/movinkpad/ipados-pencil-input-2026-12-02.md)。

工作区优化分支增加宽屏文件导航、笔记列表层级、折叠工具栏和「专注书写」；专注时保留绘图工具、隐藏文档顶栏和翻页栏，退出恢复，尺寸变化保留阅读位置与缩放。Intel runner / iOS 26.0.1 英文浅色回归已通过（66 项 Swift/Metal、13 项 UI）；其他矩阵及真机仍待验证，见 [界面优化记录](docs/movinkpad/ipados-workspace-polish-2026-12-02.md)。

当前 UI 开发分支增加笔记主页搜索、可收起的左侧笔记栏、圆角可拖动的绘图和翻页工具栏，位置在重启后保留。编辑时只保留紧凑文档栏，扩大纸面区域；开发探针导航改为显式诊断启动时显示。真实交互验收与已发现的问题见[工作区 UI 记录](docs/movinkpad/ipados-workspace-ui-2026-11-30.md)，未通过检查的提交不视为可用版本。

后续开发分支已接入 PDF 导入、原页与笔迹合成、可编辑便携包分享、无限画布、可撤销图层侧栏、笔刷粗细/颜色及套索平移/删除/跨层移动，已通过下述 Intel runner 基线验证。保持同一主页/侧栏和圆角浮动工具栏；实现、runner 结果及未完成项见[编辑器扩展记录](docs/movinkpad/ipados-editor-expansion-2026-11-30.md)。PDF 文字标注、部分擦除和其余复杂工具仍待开发；未运行的编译和真实文件提供者/Pencil 测试不记为通过。

新增开发分支继续提供页面缩略图/页码跳转，以及文档库中 PDF 原件缺失或损坏后的哈希校验重新关联；本批与前述功能一起完成了下述基线验证，见[页面导航与原件恢复](docs/movinkpad/ipados-pdf-navigation-recovery-2026-11-30.md)。

阶段 3–7 首批继续接入页面删除/排序、套索等比缩放/直角旋转、无限画布阅读位置恢复，以及主页和左侧栏的重命名、嵌套文件夹、移动、最近打开、回收站与恢复。沿用圆角浮动工具栏和黑白布局；文件库操作位于笔记长按菜单，页面管理位于页面侧栏。回收站暂不永久删除或自动清理；双窗格、复杂混排和完整导出尚未完成。Apple 两种目标编译和现有 12 项 UI 流程已通过英文浅色基线，扩展矩阵与真机仍待验收，见[阶段进展](docs/movinkpad/ipados-stages-3-7-2026-11-30.md)。

已开始 P0 输入状态探针，Swift 单元测试 3 项通过，见 [起步记录](docs/movinkpad/ipados-input-probe-2026-11-05.md)。已建立最低支持 iPadOS 15.6 的 Xcode 输入探针工程，无签名模拟器构建及启动通过，Swift/Kotlin 采样模型修改与编解码已在 iOS 模拟器执行验证；尚无可日常使用的 iPad 笔记应用，见 [P0 环境与工程记录](docs/movinkpad/ipados-p0-environment-2026-11-05.md)。范围、架构、实施阶段和验收门槛见 [iPadOS 第一版移植计划](docs/movinkpad/ipados-port-plan-2026-11-05.md)。

## iPad 真机测试包

iPad 真机测试包采用独立的 `ipados-device.yml` 流水线，生成供 Windows 本地自签的 ARM64 IPA；不在 runner 保存 Apple 账号或签名密钥。安装、续签及验证边界见 [真机测试包说明](docs/movinkpad/ipados-device-test-package-2026-12-03.md)。

## PDF 保存与备份

当前源码将 PDF 原件统一保存在应用私有目录，日常笔记只保存引用和批注，相同原件共享一份；旧笔记首次打开时迁移。通过应用分享或导出 `.xnote` 时会重新嵌入 PDF，得到可独立打开的完整笔记包。

**备份或换设备请使用应用的分享／导出功能，不要仅复制日常 `.xnote` 文件。** 清除应用数据或卸载会删除私有 PDF 原件，即使外部文件夹仍有引用式笔记，也不能据此恢复原件。迁移失败时保留原件或恢复资料，并提示处理。

此存储调整随 Release 91 本地交付，真实 SAF 提供商和目标设备迁移验收仍待完成。详见 [单份 PDF 存储与迁移记录](docs/movinkpad/pdf-single-copy-2026-11-05.md)。

## 图层功能（Release 91）

`drawing-layers` 已合入本地 `master`，新增分页笔记、PDF 批注和无限画布的常驻图层侧栏：缩略图支持不显示、已有笔记区域、整页笔记（无限画布仅前两种）、直接拖动缩略图或名称排序（无需长按）、双击名称重命名、新增、命名、显隐、锁定、删除及移动选中内容，支持撤销恢复。旧笔记归入默认层；PDF 原文保持独立。此功能随 Release 91 本地交付，真机显示与性能验收待完成，见[图层开发与验证记录](docs/movinkpad/layers-2026-11-05.md)。

## 更多资料

- macOS ARM64 容量不足时，当前开发分支默认使用 Intel `macos-15-intel`，保留手动 ARM64 验证入口；Xcode 26.0.1 与最低 iPadOS 15.6 不变。模拟器改用 x86_64，真机目标仍为 ARM64，见 [Intel runner 记录](docs/movinkpad/ipados-intel-runner-2026-12-01.md)。最新基线通过 58 项 Swift 测试、12 项 UI 流程及格式往返；启动失败分析和验证范围见 [2026-12-02 复验报告](docs/movinkpad/ipados-intel-retest-2026-12-02.md)。

- 本 Fork 的自动验证：[GitHub Actions](https://github.com/CBBoos0422/xnote-ipados/actions/workflows/ipados.yml)。按变更运行 Swift 测试、iPad 模拟器与无签名设备目标编译、KMP/Swift 互操作及 iOS 探针；格式变化及阶段验收额外运行冻结 Android 编解码器对照，普通 iPad UI PR 不再运行完整 Android 产品构建/回归。日志和测试报告保留 7 天，阶段产物 30 天；模拟器结果不代表真机或完整编辑器验收。历史完整云端验证见[验收记录](docs/movinkpad/github-runner-2026-11-29.md)。

- [版本更新与验证记录](docs/movinkpad/release-2026-11-02.md) · [早期开发记录](docs/movinkpad/development-history.md)
- [源码构建与测试](docs/movinkpad/server-build.md)（JDK 21） · [MovinkPad 适配与验证范围](MOVINKPAD.md)

本项目源自 [XNotes Android](https://github.com/shardulvs/xnotes-android)，沿用 [MIT 许可证](LICENSE)。

通用按键录入的实现、源码参考与验证边界见 [开发记录](docs/movinkpad/recordable-pen-shortcuts-2026-11-05.md)。
