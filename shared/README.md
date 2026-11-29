# 正式共享核心（开发中）

用户要求：单个正式 KMP 模块用于 iPadOS；按后续澄清冻结 Android 功能，仅保留格式对照。
状态：首轮 JVM/Native 与 macOS Swift 调用通过；新的容器读写和范围调整尚待 runner 验证，不代表阶段 1 完整通过。
本轮边界：几何/样本抽取、不可变分页快照与增量编辑、原始未知 JSON 保留、Android 独立编解码对照。完整 iOS ZIP 往返、存储会话和编辑器仍未完成。

- 几何与笔迹算法从冻结 Android 源码复制，保留原算法，采用 `com.xnotes.shared.geometry` / `com.xnotes.shared.stroke` 包名。Android 生产源码及运行依赖不接入新模块；不同包名确保格式对照不会因 JVM 类路径重名而误用 iPad 实现。
- `SampleBatch` 复制调用方数据，提供批量输入边界；其本身不区分正式和预测点，后续会话必须明确区分，不能将预测样本传给持久化编码器。
- `NoteCodec` 接受平台解出的 manifest/identity 字符串。`NoteManifest`、`NotePage` 和 `NoteItem` 不携带文件对象；编辑仅复制对象/页面引用，完整 JSON 编码留给保存任务。
- 尚未有编辑工具的对象保留完整 JSON。未知大整数/指数不会经过 Double 强制转换。未知 ZIP 负载必须由后续平台档案层原样转交，不能据 JSON 保留就宣称整个包已兼容。
- `JsonWrite` 是从 Android 算法抽取并检查入库的源码，使用字符输出接口；正式模块构建不运行临时源码生成器。旧 `probes/kmp` 仍独立保留历史 17 项回归。
- 跨 Swift 的可失败入口使用声明的错误类型；范围检查、损坏 JSON、身份或图层冲突应失败并向调用方反馈。

`shared` 独立构建供 Apple runner 使用；根 Gradle 仅通过 Android 测试依赖加载它用于格式对照。`scripts/ipados/check-shared-core.sh` 执行 JVM/Native 测试和 macOS Swift 调用；`check-shared-ios.sh` 在启动的 iPad 模拟器内执行正式模块。`SharedManifestCompatibilityTest` 只证明 JVM 上的两轮 Android 对照，不能当作 iPad 实际 ZIP 往返证据。

现阶段仍有明确边界：共享核心尚未迁入所有工具语义；分页格式只新增笔/荧光笔构造及对象增删接口，其他对象完整保留但无专用编辑 API；画布可读取和无编辑保留，完整画布编辑另阶段实现。大文档内存/性能及真实字体排版尚未验收。
