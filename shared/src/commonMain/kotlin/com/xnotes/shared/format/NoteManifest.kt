package com.xnotes.shared.format

import com.xnotes.shared.SampleBatch
import com.xnotes.shared.stroke.InkBrush

class NoteFormatException(message: String) : Exception(message)

/** 档案里的对象保持完整 JSON；尚未提供编辑 UI 的类型也不能在保存时被丢弃。 */
class NoteItem internal constructor(internal val payload: JsonSlice) {
    private val fields = payload.fields()
    val kind: String = fields["kind"]?.string() ?: "unknown"
    val layerId: String = fields["layer"]?.string() ?: "default"
    val wireIdentity: String? = fields["id"]?.raw
    val json: String get() = payload.raw
    fun propertyJSON(name: String): String? = fields[name]?.raw
}

class NoteLayer internal constructor(val id: String, val name: String, val visible: Boolean, val locked: Boolean)

internal class PageData(val payload: JsonSlice) {
    val fields = payload.fields()
    val width: Double = fields.getValue("width").number().also { require(it > 0) }
    val height: Double = fields.getValue("height").number().also { require(it > 0) }
    val pdfPage: Int? = fields["pdf_page"]?.takeUnless { it.isNull() }?.integer()
    val contents = fields.getValue("items").elements().map(::NoteItem)
    private val layerFields = fields["layers"]?.fields()
    val layers = layerFields?.get("entries")?.elements()?.map {
        val layer = it.fields()
        NoteLayer(layer.getValue("id").string(), layer["name"]?.string() ?: "",
            layer["visible"]?.boolean() ?: true, layer["locked"]?.boolean() ?: false)
    } ?: listOf(NoteLayer("default", "", true, false))
    val activeLayerId: String = layerFields?.get("active")?.string() ?: "default"
    init {
        require(layers.isNotEmpty() && layers.all { it.id.isNotBlank() })
        require(layers.map { it.id }.distinct().size == layers.size)
        require(layers.any { it.id == activeLayerId }) { "Missing active layer" }
    }
}

class NotePage private constructor(private val data: PageData, private val changedItems: List<NoteItem>? = null) {
    internal constructor(payload: JsonSlice) : this(PageData(payload))
    private val contents get() = changedItems ?: data.contents
    val width: Double get() = data.width
    val height: Double get() = data.height
    val pdfPage: Int? get() = data.pdfPage
    val activeLayerId: String get() = data.activeLayerId
    val itemCount: Int get() = contents.size
    val layerCount: Int get() = data.layers.size
    @Throws(NoteFormatException::class)
    fun item(index: Int): NoteItem = boundary { contents[index] }
    @Throws(NoteFormatException::class)
    fun layer(index: Int): NoteLayer = boundary { data.layers[index] }
    internal fun replacing(items: List<NoteItem>) = NotePage(data, items.toList())
    internal fun replacingLayers(layers: JsonSlice) = NotePage(encoded().with("layers", layers))
    internal fun itemsCopy(): List<NoteItem> = contents.toList()
    internal fun encoded(): JsonSlice = if (changedItems == null) data.payload else data.payload.with("items", JsonSlice.arrayOf(contents.map { it.payload }))
    @Throws(NoteFormatException::class)
    fun propertyJSON(name: String): String? = boundary { if (name == "items" && changedItems != null) JsonSlice.arrayOf(contents.map { it.payload }).raw else data.fields[name]?.raw }
}

/** 平台只管理 ZIP/文件/资源流；领域层不持有 File、URL 或 PDFKit 对象。 */
internal class ManifestData(val payload: JsonSlice, val identity: JsonSlice?) {
    val fields = payload.fields()
    private val identityFields = identity?.fields()
    val format: String = fields.getValue("format").string()
    val dpi: Double = fields.getValue("dpi").number().also { require(it > 0) }
    val documentId: String? = identityFields?.get("documentId")?.string()
    val pdfResourceId: String? = identityFields?.get("pdfResource")?.takeUnless { it.isNull() }?.string()
    val externalPDF: Boolean = identityFields?.get("version")?.integer() == 2
    val pages: List<NotePage>
    init {
        require(format == "xnote" || format == "xcanvas") { "Unsupported document format" }
        require(fields.getValue("version").integer() == 1) { "Unsupported manifest version" }
        if (identityFields != null) {
            require(identityFields.getValue("version").integer() in 1..2) { "Unsupported identity version" }
            require(documentId != null && NoteManifest.UUID_PATTERN.matches(documentId)) { "Invalid document UUID" }
            if (externalPDF) require(pdfResourceId != null && Regex("[a-f0-9]{64}").matches(pdfResourceId)) { "Invalid PDF resource identity" }
        }
        // 画布只在会话内部呈现为单一编辑表面，序列化仍使用原 xcanvas 根 items/layers。
        pages = if (format == "xnote") fields.getValue("pages").elements().map(::NotePage)
        else listOf(NotePage(payload.with("width", JsonSlice.number(1000.0)).with("height", JsonSlice.number(1000.0))))
        if (format == "xnote") require(pages.isNotEmpty()) { "Paged note has no pages" }
        else fields.getValue("items").elements().forEach { NoteItem(it) }
    }
}

class NoteManifest private constructor(private val data: ManifestData, private val changedPages: List<NotePage>? = null) {
    internal constructor(payload: JsonSlice, identity: JsonSlice?) : this(ManifestData(payload, identity))
    private val pages get() = changedPages ?: data.pages
    val format: String get() = data.format
    val dpi: Double get() = data.dpi
    val documentId: String? get() = data.documentId
    val pdfResourceId: String? get() = data.pdfResourceId
    val externalPDF: Boolean get() = data.externalPDF
    val pageCount: Int get() = pages.size
    @Throws(NoteFormatException::class)
    fun page(index: Int): NotePage = boundary { pages[index] }
    @Throws(NoteFormatException::class)
    fun manifestJSON(): String = boundary {
        if (changedPages == null) data.payload.raw
        else if (format == "xnote") data.payload.with("pages", encodedPages()).raw
        else {
            var root = data.payload.with("items", JsonSlice.arrayOf(pages.single().itemsCopy().map { it.payload }))
            pages.single().propertyJSON("layers")?.let { root = root.with("layers", JsonSlice.parse(it)) }
            pages.single().propertyJSON("background")?.let { root = root.with("background", JsonSlice.parse(it)) }
            root.raw
        }
    }
    fun identityJSON(): String? = data.identity?.raw
    /** 只改变资源存储方式；不改变底稿、文档身份、已编辑页面或未知负载。 */
    @Throws(NoteFormatException::class)
    fun withPDFStorage(resourceId: String, external: Boolean): NoteManifest = boundary {
        require(format == "xnote" && data.fields["has_pdf"]?.boolean() == true && pages.any { it.pdfPage != null }) { "Document has no PDF pages" }
        require(RESOURCE_PATTERN.matches(resourceId)) { "Invalid PDF resource identity" }
        require(pdfResourceId == null || pdfResourceId == resourceId) { "PDF resource identity conflict" }
        val identity = requireNotNull(data.identity) { "Missing document identity" }
            .with("version", JsonSlice.parse(if (external) "2" else "1"))
            .with("pdfResource", JsonSlice.text(resourceId))
        // 存储迁移不在笔输入热路径执行。重新验证完整模型，保留 changedPages 的修改。
        NoteManifest(JsonSlice.parse(manifestJSON()), identity)
    }
    @Throws(NoteFormatException::class)
    fun propertyJSON(name: String): String? = boundary {
        if (changedPages != null && format == "xcanvas" && name in listOf("items", "layers", "background")) pages.single().propertyJSON(name)
        else if (name == "pages" && changedPages != null && format == "xnote") encodedPages().raw else data.fields[name]?.raw
    }
    private fun encodedPages() = JsonSlice.arrayOf(pages.map { it.encoded() })

    /** 未实现的跨页引用不能随删页/排序静默指向另一页。平台还须检查独立 ZIP 负载。 */
    val canRestructurePages: Boolean get() = runCatching { format == "xnote" &&
        data.fields.keys.all { it in setOf("format", "version", "writer", "dpi", "has_pdf", "bookmarks", "pages") } &&
        (data.fields["bookmarks"]?.elements()?.isEmpty() != false) }.getOrDefault(false)

    @Throws(NoteFormatException::class)
    fun removePage(index: Int): NoteManifest = boundary {
        require(canRestructurePages && pages.size > 1 && index in pages.indices)
        NoteManifest(data, pages.filterIndexed { i, _ -> i != index })
    }
    @Throws(NoteFormatException::class)
    fun reorderPage(from: Int, to: Int): NoteManifest = boundary {
        require(canRestructurePages && from in pages.indices && to in pages.indices)
        val updated = pages.toMutableList(); updated.add(to, updated.removeAt(from))
        NoteManifest(data, updated)
    }

    /** 追加普通空白页，不复制 PDF 绑定、资源或旧页面内容。已有页面及未知属性原样保留。 */
    @Throws(NoteFormatException::class)
    fun appendBlankPage(width: Double, height: Double): NoteManifest = boundary {
        require(format == "xnote" && width.isFinite() && height.isFinite() && width > 0 && height > 0)
        val page = NotePage(JsonSlice.parse("""{"width":$width,"height":$height,"pdf_page":null,"items":[]}"""))
        NoteManifest(data, pages + page)
    }

    /** 修改指定页，其余页面/属性/未知数据原样保留；返回新快照。 */
    @Throws(NoteFormatException::class)
    fun appendItem(pageIndex: Int, itemJSON: String): NoteManifest = boundary {
        val page = pages[pageIndex]
        val item = NoteItem(JsonSlice.parse(itemJSON))
        require((0 until page.layerCount).any { page.layer(it).id == item.layerId }) { "Item targets missing layer" }
        replacingPage(pageIndex, page.replacing(page.itemsCopy() + item))
    }
    @Throws(NoteFormatException::class)
    fun removeItem(pageIndex: Int, itemIndex: Int): NoteManifest = boundary {
        val page = pages[pageIndex]
        val items = page.itemsCopy().toMutableList()
        items.removeAt(itemIndex)
        replacingPage(pageIndex, page.replacing(items))
    }
    @Throws(NoteFormatException::class)
    fun replaceItem(pageIndex: Int, itemIndex: Int, itemJSON: String): NoteManifest = boundary {
        val page = pages[pageIndex]
        val replacement = NoteItem(JsonSlice.parse(itemJSON))
        val previous = page.item(itemIndex)
        require(replacement.kind == previous.kind && replacement.wireIdentity == previous.wireIdentity && replacement.layerId == previous.layerId) {
            "Correction must preserve object kind, identity and layer"
        }
        require(previous.kind == "stroke" && previous.payload.fields().filterKeys { it != "samples" }.mapValues { it.value.raw } ==
            replacement.payload.fields().filterKeys { it != "samples" }.mapValues { it.value.raw }) {
            "Estimated input correction may only replace stroke samples"
        }
        val items = page.itemsCopy().toMutableList()
        items[itemIndex] = replacement
        replacingPage(pageIndex, page.replacing(items))
    }
    internal fun replacingPage(index: Int, page: NotePage): NoteManifest {
        val updated = pages.toMutableList(); updated[index] = page
        // 编辑只复制页面/对象引用，完整 JSON 编码留给保存任务，不在每笔提交时重扫全篇。
        return NoteManifest(data, updated.toList())
    }
    companion object {
        internal val UUID_PATTERN = Regex("[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}")
        internal val RESOURCE_PATTERN = Regex("[a-f0-9]{64}")
    }
}

/** 所有可能失败的跨 Swift 边界调用都声明同一种可捕获的格式错误。 */
class NoteCodec {
    @Throws(NoteFormatException::class)
    fun createCanvas(documentId: String, dpi: Double): NoteManifest = boundary {
        require(NoteManifest.UUID_PATTERN.matches(documentId) && dpi.isFinite() && dpi > 0)
        open("""{"format":"xcanvas","version":1,"writer":67,"dpi":$dpi,"background":{"pattern":"none","pattern_color":[200,200,200,255],"spacing":100},"items":[]}""",
            """{"version":1,"documentId":"$documentId","pdfResource":null}""")
    }
    /** 页面尺寸为 PDFKit 裁切、旋转后的 72 dpi 显示尺寸，每页连续传入 width/height。 */
    @Throws(NoteFormatException::class)
    fun createPDF(documentId: String, resourceId: String, pageDimensions: DoubleArray, dpi: Double): NoteManifest = boundary {
        require(NoteManifest.UUID_PATTERN.matches(documentId)) { "Invalid document UUID" }
        require(NoteManifest.RESOURCE_PATTERN.matches(resourceId)) { "Invalid PDF resource identity" }
        require(dpi.isFinite() && dpi > 0)
        val dimensions = pageDimensions.copyOf()
        require(dimensions.isNotEmpty() && dimensions.size % 2 == 0) { "Expected PDF page width/height pairs" }
        val pages = (dimensions.indices step 2).map { index ->
            val width = dimensions[index] * (dpi / 72.0)
            val height = dimensions[index + 1] * (dpi / 72.0)
            require(width.isFinite() && height.isFinite() && width > 0 && height > 0) { "Invalid PDF page dimensions" }
            """{"width":$width,"height":$height,"pdf_page":${index / 2},"items":[]}"""
        }.joinToString(",", "[", "]")
        open("""{"format":"xnote","version":1,"writer":67,"dpi":$dpi,"has_pdf":true,"bookmarks":[],"pages":$pages}""",
            """{"version":2,"documentId":"$documentId","pdfResource":"$resourceId"}""")
    }

    @Throws(NoteFormatException::class)
    fun strokeJSONAtScale(samples: SampleBatch, width: Double, highlighter: Boolean, layerId: String, argb: Int, smoothScale: Double): String = boundary {
        styledStrokeJSONAtScale(samples, width, InkBrush(if (highlighter) "highlighter" else "pressure", 0.90), layerId, argb, smoothScale)
    }

    @Throws(NoteFormatException::class)
    fun styledStrokeJSONAtScale(samples: SampleBatch, width: Double, brush: InkBrush, layerId: String, argb: Int, smoothScale: Double): String = boundary {
        require(smoothScale.isFinite() && smoothScale > 0)
        val plain = styledStrokeJSON(samples, width, brush, layerId, argb)
        if (smoothScale == 1.0) plain else JsonSlice.parse(plain).with("smooth_scale", JsonSlice.number(smoothScale)).raw
    }
    @Throws(NoteFormatException::class)
    fun open(manifestJSON: String, identityJSON: String?): NoteManifest = boundary {
        NoteManifest(JsonSlice.parse(manifestJSON), identityJSON?.let { JsonSlice.parse(it) })
    }

    @Throws(NoteFormatException::class)
    fun create(documentId: String, width: Double, height: Double, dpi: Double): NoteManifest = boundary {
        require(NoteManifest.UUID_PATTERN.matches(documentId))
        require(width.isFinite() && height.isFinite() && dpi.isFinite() && width > 0 && height > 0 && dpi > 0)
        // 沿用当前 Android writer 的格式语义，避免触发旧 writer 的平滑/模板迁移。
        open("""{"format":"xnote","version":1,"writer":67,"dpi":$dpi,"has_pdf":false,"bookmarks":[],"pages":[{"width":$width,"height":$height,"pdf_page":null,"items":[]}]}""",
            """{"version":1,"documentId":"$documentId","pdfResource":null}""")
    }

    /** 初始分页闭环的笔/荧光笔记录；样本按 Android 既有量化规则写入。 */
    @Throws(NoteFormatException::class)
    fun strokeJSON(samples: SampleBatch, width: Double, highlighter: Boolean, layerId: String, argb: Int): String = boundary {
        styledStrokeJSON(samples, width, InkBrush(if (highlighter) "highlighter" else "pressure", 0.90), layerId, argb)
    }

    private fun styledStrokeJSON(samples: SampleBatch, width: Double, brush: InkBrush, layerId: String, argb: Int): String {
        require(width.isFinite() && width > 0 && samples.count > 0 && layerId.isNotBlank())
        // 使用已抽取的 Android 数值写入算法，不能依赖平台 Double.toString 的差异。
        val out = StringSink()
        val json = JsonWrite(out)
        json.beginObject().name("kind").value("stroke").name("tool").value(brush.tool)
        json.name("config").beginObject().name("base_width").value(width)
            .name("pressure_enabled").value(brush.pressureEnabled).name("pressure_min_factor").value(brush.minimumFactor)
            .name("direction_strength").value(brush.directionStrength).name("rgba").beginArray()
            .value((argb ushr 16) and 255).value((argb ushr 8) and 255).value(argb and 255).value((argb ushr 24) and 255).endArray()
        if (brush.highlighter) json.name("highlighter_alpha").value(brush.opacity)
        if (brush.kind == "dashed") json.name("dash_length").value(width * 4).name("dash_gap").value(width * 2.5)
        if (brush.taperEnabled) json.name("taper_enabled").value(true).name("taper_min_factor").value(brush.taperMinimum)
        val timed = brush.speedStrength > 0
        if (timed) json.name("speed_strength").value(brush.speedStrength)
        json.endObject().name("samples").beginArray()
        for (i in 0 until samples.count) json.samplePoint(samples.x(i), samples.y(i), samples.pressure(i), if (timed) samples.time(i) else null)
        json.endArray()
        if (timed) json.name("speed_scale").value(brush.speedScale)
        if (layerId != "default") json.name("layer").value(layerId)
        json.endObject()
        return out.toString()
    }
}

internal inline fun <T> boundary(block: () -> T): T = try { block() } catch (error: NoteFormatException) { throw error }
catch (error: Exception) { throw NoteFormatException(error.message ?: "Invalid note data") }
