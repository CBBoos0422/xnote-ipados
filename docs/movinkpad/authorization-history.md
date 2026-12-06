# 一次性授权与合并记录（2026-11-05 整理）

用户要求：整理 `AGENTS.md`，只保留长期规则；以下一次性授权、合并与阶段边界从原 `AGENTS.md` 原文移入，按日期排列，供追溯。
状态：仅为历史记录。各条授权只对当次有效，不约束后续工作；其中仍有效的技术规则已归入 `AGENTS.md` 对应主题。
本轮边界：文档整理，不打包、不安装、不推送。

## 2026-12-01：Intel macOS runner

- 用户明确要求「继续使用 runner 的 intel macos 做编译调试」；本次在现有 iPad 功能分支上新增独立 CI 适配分支/PR，推送并运行 Intel 构建和测试，保留 ARM64 手动验证路径。沿用已批准的测试通过后合并规则；不包含签名、Archive、真机安装或发布。

## 2026-10-31

- 用户于 2026-10-31 最新要求本次直接在本机编译，覆盖此前“不在本机编译”的约定；使用 JDK 21，遵守执行环境权限。

## 2026-11-02

- 用户于 2026-11-02 确认当前分屏版本足够，授权打包覆盖早期 XNotes 的 Release；交付包使用 `com.xnotes.movinkpad`，独立测试包仍为 `com.xnotes.movinkpad.splitpreview`。不把打包授权扩展为 GitHub 推送或商店发布。
- 2026-11-02 用户要求本轮退出分屏后的实时笔迹修复不要直接打包 APK；只修改与验证代码，后续交付构建需用户另行要求。涉及前缓冲/Surface 重挂的显示修复必须区分源码验证与目标 GPU 真机验证。
- 用户随后于 2026-11-02 明确授权将上述修改打包并发布 APK，覆盖本轮先不打包约定。Release 80 沿用原应用身份和签名；发布说明必须保留实时笔迹修复尚待真机确认的边界。

## 2026-11-03

- 用户于 2026-11-03 要求：每完成一个功能阶段或修复并通过相关验证后，自动提交到本地 Git，无需再次询问；推送 GitHub 仍由用户手动操作或明确要求后执行。此约定覆盖此前“未经要求不提交”的限制，不授权自动推送、打包或发布。
- 2026-11-03 用户要求合并分屏与主分支；本地 `master` 已快进合入 `codex/split-workspace`，不再维持主分支仅含分屏前功能的边界。原分屏分支保留；未经要求仍不推送。
- 2026-11-03 用户在本服务器提供原签名密钥，要求 Debug 与 Release 共用。通过忽略提交的 `keystore.properties` 配置两种构建；不要覆盖服务器默认调试密钥、提交密钥或密码。证书 SHA-256 为 `A0:45:3B:7B:E6:C0:C8:23:9E:86:16:20:86:12:C4:12:CF:50:1D:A8:89:8C:7A:04:50:CC:92:3C:8E:35:84:51`。此要求不改变各构建的包名，也不授权本轮打包或安装。
- Ask AI development (2026-11-03): do not package APKs unless requested again. PDF, paged notes and infinite canvas screenshot actions must all support Ask AI. Real provider and target-device verification remain separate from JVM tests.
- 用户于 2026-11-03 随后授权导出 AI 独立测试 APK，使用 `-PaiPreview=true`，包名 `com.xnotes.movinkpad.aipreview`，不得覆盖正式版或双窗格测试版。此授权不包含提交、推送或设备安装。
- AI 设置（2026-11-03）：……本轮不打包 APK。（技术规则已移入 `AGENTS.md`「AI → 供应商与设置」。）
- AI chat interaction (2026-11-03): …… This interaction stage is code/test only; do not package APKs without a new request.（技术规则已移入 `AGENTS.md`「AI → 草稿与附件」。）
- Document registry migration (2026-11-03, in progress): …… No APK/install/push for this stage; the user subsequently authorized local integration into master.（技术规则已移入 `AGENTS.md`「存储、PDF 与迁移」。）
- 2026-11-03 用户授权将黑白层级与字号、间距规范打包为 Release 81（本地交付，同一身份和签名）；不包括推送或 GitHub Release。Release 构建的 buildDirectory 放到 iCloud 同步目录之外（见 Release 记录），避免出现 `… 2.*` 重复文件。
- 2026-11-03：插入空白在分页文档（笔记/PDF）分屏时属于顶部共用工具；工作区有画布时移至分页文档名称栏，画布不显示。布局按打开的文档类型分配，不随焦点切换。本轮只实现与验证，不打包 APK。
- 2026-11-03：用户要求将 AI 工作树合入主工作区，保留主分支已有 UI（灰阶、字号/间距 tokens、工具栏分配）；本轮不开始 UI 大改，不打包或推送。
- 用户随后于 2026-11-03 授权导出 AI preview3 覆盖测试包：`com.xnotes.movinkpad.aipreview` / versionCode 3，沿用 preview2 签名；不覆盖正式版，不包含设备安装或推送授权。
- 用户随后于 2026-11-03 授权制作正式 Release 82：包名 `com.xnotes.movinkpad`、versionCode 82，沿用正式版历史签名，启用 R8/资源压缩且关闭 debuggable。仅本地交付，不安装、不推送或发布 GitHub Release；继续保留现有 UI。
- 2026-11-03 用户在 UI 与翻译大改后授权代码检查并构建可覆盖安装的正式 Release 83；沿用 `com.xnotes.movinkpad` 和历史签名。仅本地交付，不包含真机安装、推送或 GitHub Release。
- 2026-11-03 用户在两轮提交核对后授权打包正式 Release 84，包含 AI 设置、新会话默认、默认提示词与侧栏修复；沿用 `com.xnotes.movinkpad` 和历史签名，仅本地交付，不安装、不推送或发布 GitHub Release。
- 用户随后于 2026-11-03 授权推送 `master` 并发布 GitHub Release 84（标签 `v0.9.7-movinkpad.84`）。此授权仅限本次，后续推送和发布仍需明确要求。

## 2026-11-04

- 用户于 2026-11-04 授权本地打包正式 Release 85，包含退出 PDF 分屏的前缓冲调整及 AI 未开始对话输入区清理；沿用 `com.xnotes.movinkpad` 和历史签名，提高 versionCode 以支持覆盖安装。仅本地交付，不包含设备安装、推送或 GitHub Release；前缓冲效果及平台交互仍待目标设备验证。
- 用户随后于 2026-11-04 授权打包交付 Release 86，用于测试湿墨层生命周期候选修复；沿用正式包名和历史签名、递增 versionCode。仅本地交付，不安装用户设备、不推送或发布 GitHub Release；尚未确认候选修复消除目标设备半屏刷新现象。
- Release 86 真机反馈无改善后，用户于 2026-11-04 授权打包 Release 87，测试分页编辑器重挂时替换湿墨 View 的下一候选；沿用正式身份与签名，仅本地交付 APK，目标设备效果仍待确认，不扩大为 GitHub 发布授权。
- 用户随后于 2026-11-04 确认 Release 87 解决原 PDF 退出空分屏后的半屏实时笔迹问题。（重挂规则已移入 `AGENTS.md`「文档打开与分屏」。）
- 用户于 2026-11-04 在远端 AI 更新合并后授权本地打包 Release 88 测试；沿用正式包名及历史签名、递增 versionCode，保留 Release 87 湿墨修复。仅本地交付，不安装、不推送或发布 GitHub Release；多截图、浮窗历史及原生联网工具仍需真实供应商和目标设备验收。
- 用户随后于 2026-11-04 再次授权拉取远端并构建 Release 89，包含 AI 回收站及搜索栏更新；沿用正式身份与历史签名，仅本地交付，不安装、不推送或发布 GitHub Release。

## 2026-11-05

- 单份 PDF：此阶段不打包 APK、不安装、不推送；平台及目标设备验收仍待执行。（技术规则已移入 `AGENTS.md`「存储、PDF 与迁移」。）
- 通用按键录入：用户授权本功能新建远端分支并推送；随后于 2026-11-05 确认合入本地 master，继续不打包 APK，本次合并不包含主分支推送。（技术规则已移入 `AGENTS.md`「笔输入」。）
- 图层第一版（`drawing-layers` 开发分支）：本次仅代码验证；用户授权将 `drawing-layers` 推送远端，不授权打包、安装或发布 Release。
- 2026-11-05 用户授权将 drawing-layers 合入本地 master，包含图层侧栏、直接拖拽和缩略图范围模式；保留主分支单份 PDF、通用按键及焦点高亮逻辑。不包含打包、安装或推送授权。

### 本机交付授权与文档合并补充

- 2026-11-05 用户要求拉取远端主分支与新增功能分支，分别本地打包独立测试 APK；旧 AI/分屏专用测试包不再维护，可清理旧测试产物。各分支使用独立工作树、构建目录及 `com.xnotes.movinkpad.branchtest.<id>` 包名，保留原签名，不覆盖正式版；交付时报告包名和源码提交。保留用户未提交修改，不将不同功能分支擅自互相合并。本次不包含设备安装、推送或 GitHub Release。
- 2026-11-05 用户随后授权将当前主分支打包为正式覆盖更新 Release 90，沿用 `com.xnotes.movinkpad` 和历史签名，递增 versionCode；只本地交付，不安装、不推送、不发布 GitHub Release。图层和按键录入分支保持独立。
- 2026-11-05 用户要求再次拉取远端 master 并打包，授权本地交付 Release 91：包含已在远端主分支合入的图层、通用按键及共享 PDF 存储，沿用正式包名和签名、递增版本。不安装用户设备、不推送或发布 GitHub Release；设备与真实 SAF 迁移验收仍单独记录。
- 随后用户要求拉取远端更新并合并。本次获取 `6a93afc4`，仅合并协作规则文档重组；本地分支构建隔离与版本递增规则归入对应主题，Release 90/91 及测试包授权移入本节。未改应用代码，未打包、安装或推送。检查文档链接、冲突标记、差异空白和原有用户修改；无需重跑应用测试。README 当前功能、交付和构建入口仍准确，无需改写。
- 2026-11-05 用户授权将本地 `master` 推送远端 `origin`，包含「关于」页改为指向 `Hshevin/xnotes-android`（Issues、Releases、许可证，上游署名），以及此前未推送的 PDF 重新关联与无限画布黑屏调查记录。仅本次推送，不包含打包、安装或 GitHub Release。
- 2026-11-05 用户授权将本工作区 `origin` 从 `https://github.com/Hshevin/xnotes-android.git` 改为 `https://github.com/Hshevin/xnote-ipados.git`，并推送当前 `master`（包含 iPadOS 第一版计划及审查修订）。本次只更换远端地址并推送该分支，不强制覆盖远端历史，不推送其他分支或标签，不包含打包、安装或发布。

## 2026-11-06

- 用户在暂停 iPadOS 开发并保留当前成果后，明确要求推送远端。本次授权推送当前 `master` 到现有 `origin`（`https://github.com/Hshevin/xnote-ipados.git`），包含截至 `35bd90b9` 的七个 iPadOS 开发提交及本授权记录。推送前获取远端确认无分叉，使用普通快进推送；不推送其他分支或标签，不打包、签名、真机安装或发布。完整移植仍未完成，开发目标继续保持暂停。

## 2026-11-29：个人 Fork 云端验证

- 用户要求「同步最新 master 到自己的仓库，再配置 github runner，把现有的编译和测试跑通」。本轮在 `CBBoos0422/xnote-ipados` 快进同步上游 `ec05b26a`，将默认分支改为 `master`，配置并推送编译测试工作流及必要修复，运行并检查 Actions。使用现有仓库权限，无签名设备目标编译及模拟器验证，不进行 Archive、签名、真机安装、TestFlight 或 Release 发布。上游仓库不变。

## 2026-11-29：完整 iPadOS 计划实施

- 用户明确要求实施完整分阶段计划，选择分页手写为首个可用阶段、分层 runner 测试、截图和录像交付，以及功能 PR 测试通过后自动合并推进。本轮授权在个人仓库创建开发分支、推送、建立 PR、执行 CI、配置稳定合并检查并在对应最新提交全量验证通过后合并。保留开发分支，不修改上游；未授权 Apple 签名、Archive、真机安装、TestFlight 或 Release 发布。
- 同轮后续澄清「不需要同步推进android版了」：只推进 iPadOS，撤回未合并的 Android 生产共享模块接入，冻结 Android 功能。保留独立编解码器用于格式兼容对照；不再将 Android 全量构建、原生库和设备测试编译作为每次 iPad 开发的必需检查。签名和发布边界不变。

## 2026-11-30：工作区与前三项产品功能

- 用户要求中文、夜间和 iOS 18.5 扩展测试通过后将相关 PR 合入主分支；两次 macOS 任务分配均因 GitHub 明确提示 ARM64 容量不足而取消，未执行合并。
- 用户随后明确要求继续开发 PDF、无限画布与图层、绘图工具并请求 runner 编译测试，UI 沿用现有逻辑、可参考 Obsidian。允许整合现有相关开发分支及推送验证，保留原分支和原有合并验收条件；不扩展为签名、安装或发布授权。

## 2026-12-02：Pencil 日常手写输入

- 用户提供 iPad Pro 2018 / iPadOS 26 / Pencil 二代，并确认仅使用 GitHub macOS runner；回复「开始」执行第一批正式输入测试、系统双击与手指手势隔离。沿用当前 UI，允许功能分支提交、推送、PR 和 Intel runner 编译验证；保留中文/夜间/iOS 18.5 通过后才能合并的条件。本轮不做 Archive、签名、IPA、真机安装或发布。

- 用户继续要求「继续优化和UI设计」，在同一分阶段开发任务内推进笔记库、浮动工具栏和专注书写体验。沿用功能分支、PR、runner 验证与原合并条件；不扩展签名、安装或发布范围。

- 用户进一步要求「在书写上添加更多功能」，继续同一计划内的笔刷与书写工具开发、分支推送、PR 和 Intel runner 验证，保留原有合并及签名发布边界。

## 2026-12-03：笔记选择页与本地网络

- 用户要求继续深化功能，加入笔记选择页与类似 Obsidian 的笔记网络，次日验收。作为正在执行的 iPadOS 开发任务，继续功能分支、PR、推送和 Intel runner 测试；仍须最新提交及中文/夜间/iOS 18.5 检查通过后合并，不包含签名、安装或发布。

## 2026-12-03：整库备份与 Wi-Fi 上传

- 用户继续要求补齐整库打包备份、换设备恢复笔记网络及 Wi-Fi 文件上传；延续本阶段功能分支、PR、推送与 Intel runner 验证。局域网接收由用户在应用中显式开启，上传文件必须另行确认导入。保留现有合并条件，不包含签名、安装或发布。

## 2026-12-03：iPad 真机测试包与 Windows 准备

- 用户在确认 Windows 自签方案后明确要求「做测试包，并在 windows 准备」。本次授权增加真机 ARM64 IPA 打包、相关工作流推送/运行、下载测试包和安装官方 Windows 自签工具及必要组件；不要求 Apple 账号或密钥上传 runner。用户在本机完成 Apple 登录、双重认证及 iPad 信任/开发者模式操作。保留已有应用和配置，不卸载 Apple Devices；不包含 TestFlight、App Store 或公开 Release 发布。

## 2026-12-06：两小时审查与升级

- 用户要求「先不做真机验证，再根据现有情况做完善和升级，自行审查进化，2小时验收」。暂停设备、签名与 Windows 安装操作，继续当前 iPadOS 功能分支的审查、实现、提交、推送及 Intel runner 回归；保留原中文/夜间/iOS 18.5 合并门槛。此次不制作新 IPA、不安装、不发布；两小时报告严格区分已通过、失败和仍运行的检查。
