# 整库备份、恢复与 Wi-Fi 上传（2026-12-03）

用户要求：将笔记、关联、文件夹、收藏完整打包，换设备恢复笔记网络，并增加 Wi-Fi 文件上传。
状态：源码已实现；17 项本地 CI 脚本、黄金包哈希、工程生成及套件覆盖检查通过；最新 8cb4b2f2 的 77 项 Swift/Metal 与格式对照通过，应用/UI 仍在 runner 验证，设备网络未验收。
本轮边界：继续 iPadOS 分支、PR 与 Intel runner 验证；不改 Android 生产源码，不签名、安装或发布。

## 用户流程

首页右上「备份与传输」。关闭所有窗口中的笔记后，导出 `XNotes.xnotebook`，通过系统分享面板保存到“文件”或传往另一设备。备份包含全部已保存笔记（包括回收站）、原 PDF、文件夹树、重命名、收藏、关联边、图谱位置及已有阅读位置；不包含 API 密钥、AI 历史、输入偏好或旧库的历史版本。

选择备份后先展示笔记、文件夹、关联、收藏和回收站数量；确认后验证全部载荷。目标是独立新库，成功后一次性切换，原库保留，可点「切回上一个笔记库」。不进行同名或同 UUID 自动覆盖/合并。未发布的候选不对首页可见；应用被终止时仍指向完整旧库或已完整发布的新库。旧库与中断候选暂不自动清理，需保留足够存储空间。

整库 ZIP 格式版本 1：`library.json` 记录文档身份、标题、修改时间和 SHA-256，`catalog.json` 保留目录及网络；`notes/<uuid>.xnote` 保留原笔记载荷（内部画布仍由 manifest 的 format 标识）；`pdf/<sha256>.pdf` 只存一份共享底稿。恢复到新对象库并建立文档持久引用。不允许缺失、多余、重复、路径穿越、身份不一致或哈希不符的条目。上限沿用 ZIP 流式实现的 16 GiB 总载荷，另限制 20,000 篇笔记和 16 MiB 目录/清单；超限明确失败，不截断。

## Wi-Fi 接收

手动开启后，在同一 Wi-Fi 的电脑浏览器打开完整链接。链接含本次随机访问令牌；网页将令牌从地址栏移除，并只在上传请求头使用。只接收 PDF、xnote、xcanvas、xnotebook，无笔记库浏览/下载接口，文件进入独立接收列表，必须在 iPad 确认导入或恢复。上传备份不能自动切换笔记库。关闭面板或应用离开前台停止监听；完整接收文件留存，未完成传输清理。

Network.framework 绑定 Wi-Fi 接口与本地 IPv4，使用临时端口。请求校验 Host、Origin、随机令牌、文件名和 Content-Length，拒绝重复头、分块传输及任意路径。流式写盘，每文件 1 GiB，上限 10 文件/2 GiB；3 个并发连接，30 秒无数据及 300 秒总时长限制。HTTP 在局域网内不加密，界面提示只在可信网络使用；不使用云端中转、Bonjour 或新增生产依赖。IPv6-only、跨子网、后台接收、断点续传暂未支持。

依据 Apple 的 [NWListener](https://developer.apple.com/documentation/network/nwlistener)、[Wi-Fi 接口限制](https://developer.apple.com/documentation/network/nwparameters/requiredinterfacetype) 和 [本地网络用途说明](https://developer.apple.com/documentation/bundleresources/information-property-list/nslocalnetworkusagedescription) 接入，保持最低 iPadOS 15.6。

## 验证设计与证据

- 新 Swift 测试覆盖空设备恢复、两轮往返、PDF 去重和持久引用、未知资源字节、嵌套目录/收藏/回收站/图谱位置、损坏清单/缺失条目/路径穿越/哈希不符、发布失败、取消及重新打开库指针。
- Wi-Fi 测试覆盖真实回环 HTTP 上传、错误令牌拒绝、尚未导入的文件隔离、传输中停止后的半文件清理，以及 Host/Origin/文件名/大小/重复头/分块拒绝。回环测试不代表跨设备 Wi-Fi 或系统权限已验收。
- 新 XCUITest 用正式导出/预览/恢复路径，检查恢复后笔迹、改名后切回原库及重启；测试构建仅替代系统文件选择/分享，不冒充真实文件提供者验收。输出 `23-library-transfer`、`24-library-restore`、MP4 和 xcresult。
- 新 UI 组独立预算 6 分钟，总 job 随新增组从 68 调整为 74 分钟；已有组、断言和启动预算不变。
- Windows 初次脚本执行缺少 Bash，指定 Git Bash 后被沙盒拒绝创建 MSYS 命名对象；在授权的沙盒外执行已有测试，17/17 通过。工程生成、套件覆盖、8 个黄金包哈希及 diff 检查通过。Swift/Xcode 不能在此 Windows 环境运行，实际结果待补。

待设备验证：iPad Pro 2018 / iPadOS 26 的本地网络授权、真实电脑浏览器上传、大文件/空间不足、锁屏中断、系统文件提供者导入分享及换设备恢复。

## 首轮 runner

PR [#23](https://github.com/CBBoos0422/xnote-ipados/pull/23)，首轮源码 `ceed22c5`，运行 [47036113724](https://github.com/CBBoos0422/xnote-ipados/actions/runs/47036113724)。Swift package 编译成功；76 项测试执行，3 项 Wi-Fi 测试及原有 70 项回归通过。3 项备份测试中的 7 个 URL 相等断言失败，实际差异均为临时目录 URL 末尾 `/`：辅助函数未声明目录 URL，存储层标准化后有尾部斜杠。改为创建明确的目录 URL，保持原断言和恢复行为；内容、哈希、身份、目录与网络比对没有报告失败。首轮仍记作失败，后续修订需完整复验。同修订还阻止其他窗口在整库操作期间刷新旧库数据，不修改已提交的笔记格式。

修订 `a15ab962` 的运行 [47036513924](https://github.com/CBBoos0422/xnote-ipados/actions/runs/47036513924)，Swift/Metal **76/76** 通过（含 3 项备份、3 项 Wi-Fi），冻结格式对照通过。随后只修正上传操作文案及辅助功能状态的本地化，形成 `cbe9e1a5`。最新运行 [47037019698](https://github.com/CBBoos0422/xnote-ipados/actions/runs/47037019698) 的 Swift/Metal 76/76 和格式对照再次通过；应用编译/UI 继续验证，不以历史提交替代最新检查。新提交使较早未完成任务取消，取消不计为通过。

`cbe9e1a5` 的 KMP/Swift 互操作与 iPad 模拟器应用编译通过。源码审阅补充进程退出后的 Wi-Fi 半文件清理：只在接收服务首次初始化、尚无监听器时移除 UUID 目录内单独的 `.upload.part` 或空目录，保留完整文件、未知文件及符号链接。新增第 4 项 Wi-Fi 测试后总数为 77，须在后续提交重新运行；不把先前 76 项通过写成新测试也通过。

最终功能修订 `8cb4b2f2`：[运行 47041559936](https://github.com/CBBoos0422/xnote-ipados/actions/runs/47041559936)。77 项 Swift/Metal（备份 3、Wi-Fi 4、原回归 70）零失败，冻结格式对照通过。新增半文件重启清理保留完整/未知文件；恢复在 ready 标记之前主动完成 PDF 发布事务恢复。界面测试改用真实 PDF 夹具，验证恢复后的 PDF 渲染、笔迹与便携原件校验，仍保留取消预览、切回原库和重启断言。UI 构建和实际流程结果后续补充。

该运行随后通过 KMP 互操作、模拟器和未签名真机目标编译、模拟器启动、存储/PDF 探针、iOS 内核心调用、两轮格式对照及 UI 工程构建。新增界面流程在完成导出、取消预览、恢复、PDF/笔迹校验和改名后，于“切回原库”确认按钮定位失败：iPad 系统确认弹层将同一个 SwiftUI 按钮暴露为父子两个同标识节点。沿用已有页面删除测试的方式，将查询限定到系统 sheet 并选择首个匹配节点，保留切换结果及重启断言。首轮 UI 仍记为失败，不以此前存储单元测试代替界面通过；修订后重新运行。

`983958cd` 的[普通回归 47046302545](https://github.com/CBBoos0422/xnote-ipados/actions/runs/47046302545)通过新增备份 UI 完整流程（131.279 秒，零失败）及笔记网络 UI；同提交的[阶段验收 47046360839](https://github.com/CBBoos0422/xnote-ipados/actions/runs/47046360839)确认 77 项 Swift 测试通过。中文夜间流程完成恢复和 PDF 校验，但恢复后改名的最终名称断言失败；笔记网络 UI 通过。新测试原先通过点击后重复退格清空名称，隐含光标位于文本末尾的假设；改为使用实际键盘 Command-A 全选再替换，并在保存前增加完整输入值断言，保留所有原有保存、切回与重启断言。使用 Apple 官方支持的 [XCUITest 组合键](https://developer.apple.com/documentation/xcuiautomation/xcuielement)，不注入改名结果、不放宽等待或结果条件。失败时实际名称须结合附件核对，修订需重新验证。

`2290b2ee` 的[阶段验收 47053034461](https://github.com/CBBoos0422/xnote-ipados/actions/runs/47053034461)中，中文夜间横屏完整备份恢复流程通过（133.729 秒），包括改名值断言、原库切回和重启；[普通回归 47053030049](https://github.com/CBBoos0422/xnote-ipados/actions/runs/47053030049)的英文场景则在恢复后的笔迹/PDF 状态断言失败。新流程此前仅等待标题显示便点击回放并关闭，未独立确认备份输入；补齐与现有 PDF 测试相同的画布就绪、回放后 1 笔及“已保存”前置断言，再执行原有备份恢复断言。这是加强准备阶段验证，不更改格式或放宽恢复结果。失败保留为失败，后续由新修订验证。
