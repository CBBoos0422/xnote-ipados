# iPadOS 功能与验收台账（2026-11-29）

用户要求：完整等价移植，分页手写优先，功能 PR 通过 runner 后推进。
状态：基线登记；下列产品功能均未完成 iPad 端验收。
本轮边界：建立逐项跟踪与证据要求，不据 Android 源码存在声称其真机已验证。

工具栏每个枚举项、设置字段以及菜单/界面标签的源码行见 `ipados-baseline-index.json`，可由 `node scripts/ci/index-baseline.mjs` 校验。标签索引包含说明文字，不能以索引行数作为功能数。新增工具必须先登记文档分类，不能默认为三种文档共用。JSON 每行固定包含 Android 入口、适用文档、iPad 实现、黄金样本、自动测试、真机结果、状态和差异说明。

下表给出产品行为的验收分组；组内每项的独立入口以 JSON 和对应源码为准。具体实现与验收以阶段记录为准；未记录通过的项目仍待验收，不删除未实现项。

索引生成器只更新源码定位和文档分类，保留实现 PR 填写的验收证据。状态使用 `pending`、`in_progress`、`automated_passed`、`verified`、`excluded`；`automated_passed` 不代表真机通过，`excluded` 必须写明计划中的平台差异或排除依据。

| ID | 功能/入口 | Android 来源 | 文档 | 阶段/必需证据 |
| --- | --- | --- | --- | --- |
| doc.note | 分页创建、打开、增删/移动页 | core/model/Document.kt、ui/Editor.kt | NOTE | 2/3，保存重开、页面身份 |
| doc.pdf | PDF 导入、阅读、批注 | ui/Editor.kt、core/pdf/PdfPageGeometry.kt | PDF | 4，旋转/裁剪/原件哈希 |
| doc.canvas | 无限画布、缩放、视口 | core/infinite/InfiniteDocument.kt | CANVAS | 5，大坐标与重开 |
| ink.brushes | PEN/DASHED/CALLIGRAPHY/SPEED/TAPER/HIGHLIGHTER | core/tools/Tool.kt、core/stroke | 全部 | 3/6，每笔刷独立输入与渲染样本 |
| edit.erase | 擦除模式、碎片和撤销 | core/model/EraseRule.kt、core/history | 全部 | 3/5，碎片样本/图层归属 |
| edit.navigation | PAN、缩放、适应、锁定、标尺 | core/tools/ToolbarLayout.kt | 按工具分类 | 3/6，变换与焦点 |
| edit.selection | SELECT、LASSO、移动/缩放/旋转/镜像/组合/顺序 | ui/CanvasMenus.kt | 全部 | 6，操作前后对象快照 |
| edit.history | 撤销、重做、复合命令 | core/history | 全部 | 2/3，命令序列与迟到回调 |
| content.shape | 形状、标签、连接线、填充 | core/model/ShapeItem.kt、ConnectorItem.kt | 全部 | 6，几何与连接身份 |
| content.image | 图片插入、裁剪、旋转、替换 | core/model/ImageItem.kt | 全部 | 6，资源字节与变换 |
| content.text | 文本框、标签、跨页正文、列表/表格/代码/公式 | core/text、platform/MathRendering.kt | 按入口 | 6，Unicode/组合输入/字体与排版 |
| content.tape | 遮盖胶带与揭开 | core/model/TapeItem.kt | 全部 | 6，遮盖状态和保存 |
| content.space | 插入/关闭空间 | core/model/Room.kt | NOTE/PDF | 6，切片与撤销 |
| content.markup | PDF 文本选择/高亮/下划线等 | core/tools/ToolConfig.kt | PDF | 4/6，文本命中与导出 |
| content.screenshot | 区域截图、图片分享、发送 AI | ui/CanvasMenus.kt | 全部 | 6/8，选区与内容坐标 |
| layers | 新建/命名/选择/显隐/锁定/删除/移动内容/排序/缩略图模式 | ui/LayersPanel.kt、core/model/DrawingLayers.kt | 全部 | 5，每操作独立回归 |
| page.display | 模板、背景、边距、页码、书签、搜索、阅读位置 | ui/Editor.kt、core/template | NOTE/PDF | 6，对应菜单逐项核对 |
| canvas.display | 路标、小地图、背景、视图位置 | core/infinite、ui/InfiniteToolbar.kt | CANVAS | 5/6，视口与重开 |
| files | 文件树、最近/固定、创建/重命名/移动/删除/回收站/恢复 | ui/Backstage.kt | 全部 | 2/7，失败/冲突与持久化 |
| notes.network | 收藏、手动关联、反向链接、关系图 | 用户 2026-12-03 新增需求 | APP | 已实现，runner 待验证；[实现与验收](ipados-note-network-2026-12-03.md) |
| workspace | 单窗格、首页替换、双窗格、同文档双位置、焦点、关闭 | ui/PaneHomeState.kt、SplitDocumentPicker.kt | 全部 | 7，共享会话不覆盖 |
| export.bundle | 可编辑包分享与跨设备导入 | format/DocumentCodec.kt、CanvasCodec.kt、BundleIdentity.kt | 全部 | 1/4，两轮往返 |
| export.pdf | 文档/选页 PDF、批量 PDF/ZIP | ui/Editor.kt、platform/Pdf.kt | 全部 | 6，页数/文本/原件与取消 |
| export.image | 选区 PNG 分享 | ui/CanvasMenus.kt | 全部 | 6，尺寸/透明度/坐标 |
| settings.backup | 设置导入/导出、字体/代码主题导入 | ui/PreferencesPane.kt | APP | 6/7，配置验证与错误 |
| ai | 供应商/模型/深度/会话/草稿/附件/截图/PDF工具/搜索/回收站 | ui/AskAi.kt、ai | APP | 8，模拟服务与生命周期 |
| platform | 中英文、主题、横竖屏、键鼠、Scene、可访问性 | ios/App、Android UI 对照 | APP | 0/7，UI 自动化与差异说明 |
| pencil | 接触、预测、估计修正、取消、hover、双击、挤压、旋转 | ios/Canvas/PencilCaptureView.swift | 全部 | 3/7，[双击与手势隔离实施/证据](ipados-pencil-input-2026-12-02.md)；自动回放与真机分开，未完成全部能力验收 |

导出范围以实际入口为准：已定位 PDF、批量 PDF/ZIP、可编辑包和 PNG。SVG 导入/剪贴板解析不等于存在 SVG 导出，不凭类型名增加功能承诺。录音/同步标记等既有模型负载必须保留；未确认开放的录音入口不在本轮新增。

## 黄金样本与风险

2026-12-02 书写增量：压感/等宽/书法三种笔样式、荧光笔浓度与细调宽度已实现，见 [书写笔刷扩展与验证范围](ipados-writing-brushes-2026-12-02.md)。这只覆盖 `ink.brushes` 的部分能力；虚线、速度、收锋与真实 Pencil 验收仍未完成。

`GoldenCorpusTest` 从 Android 基线生成固定包，覆盖分页、六笔刷、多层、大坐标、Unicode 文本、正文公式、图片形状、便携 PDF、旧身份与未知条目。`manifest.json` 记录包哈希；容器时间固定，内容由生产编解码器写入。

字体测量在 JVM 使用 FakeTextMeasurer，**仅用于格式测试**；不作为中文换行、公式尺寸或真实字形验收。字体/公式风险样本进入第 6 阶段的真实 CoreText/公式绘制对照。当前 PDF 样本是合成小文件，不替代大型扫描件和加密 PDF 测试。
