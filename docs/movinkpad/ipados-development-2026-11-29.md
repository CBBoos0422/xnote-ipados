# iPadOS 分阶段实施（2026-11-29）

用户要求：实施完整 iPadOS 移植计划，首个可用里程碑为分页手写；使用 GitHub runner 分层验证，每个功能独立 PR，通过后自动合并推进，每阶段提供截图和录像。
状态：阶段 0–2 四组扩展验收通过，PR #1/#2/#3 已合并；阶段 3 PR #4 手写闭环及缩放平移通过，连续书写修复与扩展环境继续验证。完整移植未完成。
本轮边界：允许开发分支、推送、PR、测试通过后的合并和后续阶段推进；不签名、不 Archive、不真机安装、不发布。

后续范围调整：用户明确取消 Android 同步开发。阶段 1 起 Android 生产实现保持冻结，只运行必要格式对照；新 KMP 模块服务 iPadOS，不反向接入 Android。历史 Android 2706 项基线仍作为已获得证据保留，不再要求每个 iPad PR 重跑完整 Android 产品检查。

## 固定基线

- Android 产品源码：上游 `ec05b26aca8be69fa0864651a844507685d69361`；个人仓库起点 `483546298f2331270be37c2a305a59ab710d5525`。
- 已验证基线：Android 2706、KMP 17、Swift 14 项；三个 iOS 探针和模拟器启动通过。历史证据见 `github-runner-2026-11-29.md`。
- 保持最低 iPadOS 15.6、SwiftUI/UIKit/Metal、KMP 共享语义与 `.xnote`/`.xcanvas` 格式。
- 当前开发分支在探针外接入文档库和保存基础；完整编辑器、完整格式往返和真机验收不得标成已完成。

## 阶段顺序

| 阶段 | 产物与出口 | 状态 |
| --- | --- | --- |
| 0 | 功能台账、固定黄金包、XCUITest、录像、分层 CI、合并门槛 | runner 验收通过，PR #1 已合并 |
| 1 | 正式共享模块、分页/PDF/画布包保留、独立 Android 对照及两轮往返 | 黄金集与四组 runner 验收通过，PR #2 已合并；大文档另测 |
| 2 | DocumentSession/DocumentRepository、不可变 revision、原子保存与恢复 | 四组 runner 验收通过，PR #3 已合并 |
| 3 | 分页手写、Metal、基础工具、撤销重做、保存重开 | PR #4 已接入分页画布与 Pencil，完整闭环验证中 |
| 4 | PDF 阅读批注、便携包、去重与重新关联 | 独立分支补充资源流与完整包导入；PDF 编辑 UI 待实现 |
| 5 | 无限画布、完整图层与缩略图 | 待实现 |
| 6 | 特殊工具、混排、文本公式、基线所有导出 | 待实现 |
| 7 | 文件管理、双窗格、系统交互、Scene 恢复 | 待实现 |
| 8 | AI、Keychain、会话生命周期与模拟供应商测试 | 待实现 |
| 9 | 全功能候选验收；真机、供应商和发布另记 | 待实现 |

原计划中的真机 P0 门槛与无设备开发分开记录：不阻止源码推进，但未填设备性能门槛、未测 Pencil/GPU/真实 File Provider 时，不得宣称完整版本已验收。

## CI 与证据

- 开发分支和草稿 PR：按源码依赖运行；待合并代码 PR：完整 iPad/KMP 回归，格式改动增加冻结 Android 对照；手动 `suite=milestone`：四组运行时/语言/主题/方向组合。不继续 Android 产品开发。
- 阶段组合为 26.0/en/light/portrait、26.0/zh-Hans/dark/landscape、18.5/en/dark/landscape、18.5/zh-Hans/light/portrait；这是覆盖各变量的四组合，不是全部笛卡尔积。
- `ci-gate` 始终运行并核对必需任务结果；未执行不能记为成功，文档-only 无需启动模拟器。
- 截图、录像和 xcresult 来自 XCUITest 的真实导航操作。尚未操作系统文件选择器、输入 Pencil 或验证完整笔记编辑。
- 普通报告 7 天、阶段报告 30 天；长期结论和运行链接记录在此。无自动定时任务。
- 未知 ZIP 条目样本用于后续保留策略验收，不能把当前 Android 写回丢弃未知条目的行为当作已兼容。

## 进度记录

- 新建隔离工作树和 `codex/ipados-acceptance-baseline` 分支。原 master 检出保留。
- 加入稳定的导航可访问性标识、UI 测试 target、单模拟器录像和截图附件。
- 工程生成器改用无第三方依赖的 Node，保留 Ruby 兼容入口；CI 检查提交的工程与生成器一致。
- 新增黄金包生成/对照测试，直接调用 Android 编解码器，固定 UUID、时间戳与 ZIP 容器；首轮导出后将实际文件及 SHA-256 提交，之后每轮对照。
- 首轮运行 `46258253113`：Android/KMP、Swift 单元测试、双目标构建、三个探针和应用启动通过。新 UI target 的构建失败，日志显示应用同时编译 x86_64，而 Swift 包只生成 ARM64；UI 脚本明确 `ARCHS=arm64 ONLY_ACTIVE_ARCH=YES` 后重新提交验证，不将首轮计为验收通过。
- PR [#1](https://github.com/CBBoos0422/xnote-ipados/pull/1) 跟踪阶段 0。master 原无分支保护，现已要求 GitHub Actions 的 `ci-gate` 成功且分支与基线保持最新；未修改 Actions 允许范围。管理员绕过未开启强制限制，本任务仍必须核对最新提交的实际结果再合并。
- 黄金 PNG 的 IDAT CRC 在本地审查发现不一致，已修正源夹具；后续冻结包必须再次由 Android 测试逐字节对照，不能仅信任假图片解码器。
- 第二轮 [46259095680](https://github.com/CBBoos0422/xnote-ipados/actions/runs/46259095680) 在提交 `8c7cffad` 上通过 Android 2707、KMP 17、Swift 14 项及三个 iOS 探针。新增 XCUITest 导航/重启用例通过（42.759 秒），导出 3 张截图和约 82.83 秒 MP4（15,110,011 字节）；截图已人工审阅，录像已核对容器与非零时长，未将其算作 Pencil 测试。
- 黄金包固定提交 `1d0a1855` 的 PR 运行 [46259698451](https://github.com/CBBoos0422/xnote-ipados/actions/runs/46259698451) 中，Android 严格再生成已通过：8 个文件含修正 PNG 与固定包逐字节一致。KMP 已通过，Apple 任务随后继续；这不是最终阶段合并证据。
- 索引重建保留各项的实现/测试/设备证据；截图导出也作为必需产物校验。最终候选的全量和扩展矩阵仍需通过后才能结束阶段 0。
- 基线最终代码 `a657f5be` 的 [46261625855](https://github.com/CBBoos0422/xnote-ipados/actions/runs/46261625855) 全检查通过；模拟器就绪 93 秒，UI 用例 37.024 秒。PTTY 实时日志仅用于诊断，未放宽 180 秒门槛。扩展验收 [46263957670](https://github.com/CBBoos0422/xnote-ipados/actions/runs/46263957670) 已启动，结果待确认。
- 正式核心初稿 `df4daaaa` 在 [46262301044](https://github.com/CBBoos0422/xnote-ipados/actions/runs/46262301044) 通过 JVM/Native、三种 Apple 框架与 macOS Swift 调用。Linux 因 Maven Central HTTP 429 未完成依赖解析，不计为代码验证成功；后续代码调整需重新验证。
- 后续按用户要求恢复 Android 生产源码，几何副本采用独立包名，只有格式测试依赖新 KMP，避免 JVM 同名类覆盖破坏独立对照。Swift 平台新增 ZIP32/ZIP64、STORED/DEFLATE 流式容器及 CRC/长度校验，未知条目完整转交；当前仍待 runner 验证。
- 新容器默认上限为 10 万条目、16 GiB 解压总量、64 MiB 目录、256 MiB 单次 metadata 读取；超限明确拒绝，不截断。资源按 64 KiB 解压复制，manifest 模型仍使用内存字符串，尚未完成大文档性能验收。平台保存输出 STORED ZIP64，资源原字节保持不变，但压缩率和容器字节不保证相同。生产原子发布与恢复属于下一阶段。
- 正式核心分支 `351c39a7` 的 [46265413376](https://github.com/CBBoos0422/xnote-ipados/actions/runs/46265413376) 已通过 KMP/Swift 调用、4 项冻结 Android 格式对照及 Swift 19 项测试。首次及一次环境任务重跑均在模拟器启动超时，尚无该提交的完整 iOS 往返成功证据，不允许合并。
- 对照中的两个失败来自测试把新建工具默认配置与持久化配置直接比较。Android writer 对关闭的 taper 不写 taper_min_factor，reader 会补历史值 0.30；现由独立 Android 写入/读取生成对照配置，保留此旧行为，不修改 Android 生产实现。
- 后续 runner 冷启动预算调整为 300 秒，外层步骤上限 10 分钟。失败日志中 bootstatus 自身等待 32–50 秒才报告 Monitoring，初始化时间存在明显波动；新预算仍须由 bootstatus 成功、探针和 UI 操作确认，不把 Booted 状态或进程存在视为就绪，也不是应用或真机性能门槛。
- 修正新分支首次 push 和手动 full 的范围选择：没有可信 diff 时强制包含格式对照，避免基础设施路径分类导致漏测；加入实际事件入口测试。
- 阶段 0 的 [46263957670](https://github.com/CBBoos0422/xnote-ipados/actions/runs/46263957670) 四组合最终全部通过。iOS 26 英文浅色竖屏首次 bootstatus 超时，保留失败日志后仅重跑该任务一次并通过；其余三组合首次通过。四组各 3 张截图、MP4、xcresult 均已下载，截图已抽查。PR #1 按已验证 head `a657f5be` 合并为 `90af5390`，开发分支保留。
- 正式核心 `3eb0df9c` 的 [46268293855](https://github.com/CBBoos0422/xnote-ipados/actions/runs/46268293855) 已完成实际 iOS 八包重写，二轮 Android CLI 在首个包压力断言失败：`Stroke` 内部 FloatArray 转回 Double，不能直接等于 Double 常量 0.556。对照修正为 `0.556.toFloat().toDouble()` 的精确表示，新增 CLI 正例及坐标篡改反例；等待新提交验证，不重跑掩盖断言失败。
- 文档会话初稿 `622abf61` 的 [46266577631](https://github.com/CBBoos0422/xnote-ipados/actions/runs/46266577631) 中 Swift 25 项测试、KMP、双目标构建、八包 iOS 重写、实际进程 `_exit(23)` 后恢复均通过；该运行被新 PR 事件取消，不能计为完整合并检查。文档库 UI 后续接入，最新完整结果仍待确认。
- 保存界面使用应用级共享会话，后台编码不可变快照、串行仓库写入；关闭先等待保存，旧 revision 完成不清除新编辑的脏状态。仅 UI 测试构建开启确定性存储样本按钮，普通 Debug/Release 不编译该注入入口。测试页暂为占位页面，不能把对象计数恢复当作笔迹渲染通过。
- 创建进程在事务日志写入前退出时，未发布目录保留但不进入文档列表，防止一份未确认文档阻断整个库。已发布或有恢复意图的损坏记录仍明确报错，不静默丢弃。
- 保存分支 `0ecdba1c` 的 [46271146077](https://github.com/CBBoos0422/xnote-ipados/actions/runs/46271146077) 通过 Swift 26 项和模拟器/设备应用构建，但 bootstatus 仍超过 300 秒，未执行 UI 流程。下一次 job 创建同型号、同 runtime 的独立设备，排除镜像预置设备数据状态这一变量；保持启动预算、工具链和真实就绪断言不变，不宣称根因已确定或修复。`simctl create` 用法依据 [Apple Simulator 会话](https://devstreaming-cdn.apple.com/videos/wwdc/2019/418o9bbtoe880sauh/418/418_getting_the_most_out_of_simulator.pdf)。
- 格式对照范围补充 iPad NoteArchive/DocumentStore 和格式/CI 脚本；只改普通界面或模拟器诊断仍无需 Android 产品回归。
- 新建设备的 `1217beca` 运行 [46272575811](https://github.com/CBBoos0422/xnote-ipados/actions/runs/46272575811) 仍在 bootstatus 300 秒超时，截图失败；仅预置设备状态异常的解释不成立。后续用单次 `bootstatus -b` 负责启动和监听，补充 guest 日志、SpringBoard/backboardd 栈、磁盘和内存诊断；仍不能证明通知间隙就是根因。没有跳过就绪检查或提高门槛。
- 后台保存申请系统有限执行时间，截止后保留事务恢复语义。新增 UI 用例仅在测试构建关闭 debounce，通过真实 Home/前后台切换触发保存，终止重开验证对象；待 runner 验证，不当作真机后台策略验收。

## macOS 本地复现保存分支

先运行 `sh scripts/ipados/check-shared-core.sh` 生成当前源码的正式 KMP 三目标框架，再运行 `sh scripts/ipados/check.sh` 检查 Swift 包和模拟器应用。应用现在直接链接 `XNotesCore`，不能只生成旧探针框架。runner 传递模拟器及设备框架，并核对同一源码 SHA。

UI 流程由 `bash scripts/ipados/check-ui.sh <已启动模拟器 UUID>` 执行，生成 `.xcresult`、七张关键截图和录像；保存测试的注入与真实 Pencil 输入分开记账。引用式文档已接入 PDF 对象保护，PDF 编辑界面仍未完成。

### 文档库 UI 首次执行（faae1beb）

[run 46273998338](https://github.com/CBBoos0422/xnote-ipados/actions/runs/46273998338) 的 26 项 Swift 测试、双目标构建、模拟器就绪、两轮格式对照与进程恢复探针通过。3 项 UI 测试中探针导航通过；两项文档库测试均在重启后点击文档行、等待页面出现时失败，不能记为保存重开通过。

失败附件中的可访问性树仍停在文档库，无错误弹窗；文档行只暴露文字的 16 点高度，中央 Spacer 未定义命中区域。修复为标签设置完整矩形命中区域，并让回归明确点击行中心。后台保存后的截图也加入必需产物检查。修复后的完整 runner 结果待记录；不靠重跑旧断言掩盖失败。

### 正式共享核心阶段验收完成

PR #2 的 ceda5067 在 [全量 46270638819](https://github.com/CBBoos0422/xnote-ipados/actions/runs/46270638819) 与 [四组扩展 46272734403](https://github.com/CBBoos0422/xnote-ipados/actions/runs/46272734403) 全部通过。后者四组均首次通过，无重跑；8 个黄金文档每组完成两轮实际 iOS/Android 对照。核对 12 张关键截图、4 份非空录像及 xcresult，抽查 iOS 26 浅色竖屏和 iOS 18.5 夜间横屏界面。PR #2 已合并为 3d2b55bc3ee803fe90db9904e0b8e613c3472665。

阶段 2 补充正式文档与私有 PDF 对象库连接：引用式文档打开时校验并取得资源租约，关闭只释放读取保护，持久引用继续保留；同一文档不能因并发打开而替换底稿身份。新增关闭/重启后资源保留、身份冲突与缺失原件测试。PDF 导入/批注界面及重新关联仍属于阶段 4，本次不将探针预览称作 PDF 编辑器。

### 保存闭环通过与后续启动阻塞

文档行命中修复 `ddc57020` 在 [46276353461](https://github.com/CBBoos0422/xnote-ipados/actions/runs/46276353461) 全部通过：26 项 Swift、双目标编译、格式两轮往返、进程退出恢复，以及两项文档库 UI 和一项探针 UI（共 88.23 秒）。这验证了创建、后台/自动保存、关闭和终止后重开，但不是 Pencil 输入验证。

随后 PDF 资源保护提交 `3f07c0f6` 的 [46280795227](https://github.com/CBBoos0422/xnote-ipados/actions/runs/46280795227) 首次及一次环境任务重跑均通过 28 项 Swift 和双目标编译，却在 bootstatus 300 秒等待 BackBoard 超时，UI 未执行。首轮 backboardd 采样停在 `IOHIDEventSystemClientCreateWithType` / `io_hideventsystem_open`；进程存在和 simctl 的 Booted 状态不足以证明可交互。保留两次失败，不继续盲目重跑。

下一轮显式连接当前 Xcode 的 Simulator 前端，再运行相同 bootstatus 和完整 UI 检查，以检验 headless 启动变量；增加主机 HID 服务只读采样，提前导出本次设备 UUID 以便失败后定向关闭。不更换工具链、不放宽 300 秒预算、不跳过就绪断言；该变更是否有效尚待 runner 证据。

阶段 2 最新 `4ce600d4` 的 [46284252846](https://github.com/CBBoos0422/xnote-ipados/actions/runs/46284252846) 完整通过：28 项 Swift、KMP、双目标构建、三个探针、格式两轮往返、进程退出恢复及全部 3 项 UI（81.903 秒）。阶段四组合 [46286197950](https://github.com/CBBoos0422/xnote-ipados/actions/runs/46286197950) 已启动，验收完成前不合并。相同 Simulator 前端设置下，阶段 3 的 `a0a319cf` [46284384376](https://github.com/CBBoos0422/xnote-ipados/actions/runs/46284384376) 虽通过 33 项 Swift、KMP 和双目标编译，仍在 BackBoard 的 HID 打开处阻塞；所以前端启动并未证实修复间歇故障。

### 分页手写接线

阶段 2 的 [46286197950](https://github.com/CBBoos0422/xnote-ipados/actions/runs/46286197950) 四组全部首次通过，无重跑，最新 head 为 `4ce600d4`。已下载 28 张关键截图、四份 MP4 和 xcresult，四个产物 SHA-256 均与 GitHub 记录一致；抽查 iOS 26 中文夜间横屏与 iOS 18.5 中文浅色竖屏重开画面。PR #3 已合并为 `97e83c6151a9833322e086623b08148352a181d9`，开发分支保留。该阶段证明文档会话/保存，不包含手写画布验收。

PR #4 接入普通笔、荧光笔、整笔橡皮、页导航、缩放平移和撤销重做。UIKit 原始/合并/预测/取消/估计修正经同一输入控制器进入核心；WetRibbon 由后台 actor 独占，待处理批次合并排队。预测只参与预览；正常抬笔提交正式样本，整笔擦除在抬笔时作为一个命令提交，取消不改文档。当前只有黑色笔迹和固定基础宽度；完整工具设置及其他笔刷属于后续工具阶段。

新增实际输入路径的测试构建回放与文档结构断言，覆盖预测点不落盘、取消、擦除/撤销、迟到修正不增撤销、保存后终止重开。测试入口不会编译进普通 Debug/Release，且不等同于真实 Pencil 输入。独立 Metal 测试已在 macOS runner 执行，iPad GPU、实时多图层合成、Pencil 延迟和大文档内存仍待验收。

`f1b3405a` 的 [46285802821](https://github.com/CBBoos0422/xnote-ipados/actions/runs/46285802821) 完整通过：33 项 Swift、KMP、双目标构建、格式往返与全部 4 项 UI（157.644 秒）。其中手写回放、擦除、撤销、保存、终止重开用例为 32.675 秒。已下载并核对九张关键截图、49,327,921 字节录像及 xcresult；抽查重开截图确认两笔实际渲染。此提交尚未包含后续的连续擦除命中、迟到修正 UI 断言、真实模拟器缩放平移和连续书写回归，不能代表这些新检查通过。

截图审阅发现工具按钮显示 `tool.pen` 等内部键，改为先解析动态本地化键，并在 UI 测试中断言中英文名称。`33492586` 的 [46288557517](https://github.com/CBBoos0422/xnote-ipados/actions/runs/46288557517) 完整通过：35 项 Swift、KMP/Swift、双目标构建、格式往返和 4 项 UI（142.579 秒）；手写 UI 为 37.651 秒，包含标签、迟到修正、整笔擦除、模拟器缩放平移与终止重开。产物哈希 `57cefcb43ebb896a801e1cf4d6faf65caaa6490a6685e69ad8a1bc1514f01d6d` 已核对，重开截图确认工具名称与两笔画面正确。

代码复核还发现渲染版本检查可能拦截后台重建期间的下一笔：普通笔/荧光笔提交不依赖旧帧的几何，因此继续接收；依赖几何命中的橡皮仍等待当前帧。新增同一主线程回调内连续两笔的回放，检查两笔及各自撤销身份都保留。连续书写修复仍待 runner 验证，不将旧提交成功当作最新版本的验收证据。

`413e6b43` 的扩展运行 [46291731526](https://github.com/CBBoos0422/xnote-ipados/actions/runs/46291731526) 已结束：iOS 26 中文夜间横屏五项 UI 通过（153.890 秒），iOS 18.5 中文浅色竖屏五项 UI 通过（138.106 秒），两者都包含连续两笔与独立撤销回归。各九张截图、MP4、xcresult 已下载；产物 SHA-256 分别为 `5b7509ece8b385c265a9227d75c4e0ce97f6520ed7eca2ce1a2a051de5c9ce6b` 和 `720a70315e9a0772fd25d5ee76b34cd71c0f13f3a78121484b4f83066d79a36a`，均与 GitHub 记录一致，中文夜间重开画面已抽查。

该运行另外两组通过 Swift 和双目标编译后停在启动阶段：iOS 26 英文为 BackBoard 超时，iOS 18.5 英文为 code 405（设备已 Booted）。没有重跑该矩阵，总 gate 失败，不能宣布阶段验收完成。

独立启动修复 PR #6 的 `111b67c3` 在 [46296041833](https://github.com/CBBoos0422/xnote-ipados/actions/runs/46296041833) 首次完整通过，已合并为 `7ba07762ca65e135901d1ddd59ffd808e09b70d0` 并接入本分支。串行启动、连接前端和监视就绪合计约 112 秒，三步共享 300 秒预算；28 项 Swift、双目标构建、探针、格式往返与三项 UI（68.417 秒）通过。这不证明历史 HID 间歇故障已消失；接入后的最新手写提交仍须重新完成四组验收。
### PDF 阶段的容器准备

`codex/ipados-pdf-workspace` 在独立 PR 中准备资源与导入边界，不修改正在验收的手写分支。`NoteArchive` 增加 64 KiB 文件资源流、明确移除指定条目的接口，以及复制前后 CRC/长度验证；用于后续 PDF 便携包与引用包互换。`DocumentRepository.importArchive` 复用暂存、校验和原子发布协议，保留原包未知条目，身份冲突明确拒绝。新增资源嵌入/移除/重新嵌入、容量与重复来源拒绝、导入保存后资源保留、冲突和损坏包拒绝回归。

本段尚待 Swift runner 编译与测试；没有宣称便携包迁移端到端完成。PDF 对象去重/引用发布、原件重新关联、文件选择器、后台渲染缓存、文字批注与编辑 UI 仍需接入，并分别提供证据。现有主线程 PDF 预览探针继续只作为探针。

`codex/ipados-pdf-renderer` 另行准备 `PDFRenderSession`：PDFKit 对象由单一 actor 独占，仅输出不可变页面几何和 CGImage；请求取消后不发布图片。单张预览上限 4,194,304 像素，自己的图片缓存默认 32 MiB、最多八张，按最近使用淘汰。缓存上限不代表 PDFKit 内部或全进程的内存上限；此接口仍为完整页面预览，不是高倍缩放的分块渲染器。新测试覆盖四种旋转与裁切坐标、源 PDF 注释、原字节不变、后台执行、缓存淘汰、取消和关闭，尚待 runner 编译/执行。

该候选 `5df7ed62` 的 [46294240381](https://github.com/CBBoos0422/xnote-ipados/actions/runs/46294240381) 已完整通过：41 项 Swift（含后台 PDF 渲染与容器导入测试）、KMP/Swift、双目标构建、现有 iOS 探针、八包两轮往返及全部五项 UI（156.738 秒）。该运行中的 iOS PDF 探针仍使用旧预览实现，后台渲染测试在 macOS 执行；因此后续明确补充实际 iOS 调用，覆盖新 renderer 的四种旋转、源 PDF 注释像素、取消、关闭与资源保护。新增探针仍待最新提交的 runner 验证。
