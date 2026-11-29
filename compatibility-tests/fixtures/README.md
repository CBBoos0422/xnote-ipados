# Android 黄金文档

用户要求：固定 Android 格式样本，后续 iPad 移植必须保留对象、身份、图层与原件。
状态：8 个合成样本已固定；本轮新增严格逐字节回归，完整跨平台往返仍待阶段 1。
本轮边界：格式数据测试，不代表真实 Pencil、字体排版或大型 PDF 验收。

`manifest.json` 记录 Android 生产代码基线、生成器提交、来源运行和每个包的 SHA-256。样本由 `GoldenCorpusTest` 调用生产 `DocumentCodec` / `CanvasCodec` 写出，容器统一为固定时间的 STORED ZIP。混排图片的 PNG 校验和在冻结前修正；Android 测试必须重新生成同样字节，不能仅接受哈希表自洽。

- `blank.xnote`：两页及文档身份。
- `strokes-layers.xnote`：六种笔刷、压力与时间、多图层和对象归属。
- `text-unicode.xnote`：中文、组合字符、文本框、正文与行内/独立公式、分页。
- `mixed-image-shape.xnote`：图片原件、矩形与坐标。
- `portable-pdf.xnote`：嵌入 PDF、旋转与裁切框、叠加笔迹。
- `legacy-no-identity.xnote`：旧格式，未人为补身份。
- `unknown-entry.xnote`：未知二进制负载保留哨兵；当前 Android 模型写回会丢弃，不能标为已兼容。
- `large-coordinate.xcanvas`：大正负坐标附近的小幅笔迹。

`node scripts/ci/check-golden.mjs` 验证清单、哈希、规范包 CRC 和 PNG 数据；`:app:testDebugUnitTest` 使用独立 Android 编解码器重新生成并逐字节对照。任何黄金文件缺失都直接失败。更新样本必须连同来源、差异原因和往返证据一起审查，不能为了让新编码器通过而静默覆盖它们。
