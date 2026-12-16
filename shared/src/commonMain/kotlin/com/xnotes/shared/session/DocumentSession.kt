package com.xnotes.shared.session

import com.xnotes.shared.format.*
import com.xnotes.shared.SampleBatch

class SessionException(message: String) : Exception(message)

/** 保存任务持有不可变快照，后续编辑和估计值修正不会修改这个对象。 */
class DocumentSnapshot internal constructor(
    val document: NoteManifest,
    val sessionId: String,
    val revision: Long,
)

/**
 * 一个已打开文档对应一个会话，多个窗口共享同一实例。
 * 平台在 UI 主线程串行调用；后台存储/渲染只接收 snapshot，不调用可变会话。
 * token 是本次会话的编辑身份，不替换文件中的对象、文档或图层身份。
 */
class DocumentSession @Throws(SessionException::class) constructor(
    document: NoteManifest,
    val sessionId: String,
    initiallySaved: Boolean = true,
    private val historyLimit: Int = 100,
) {
    private data class State(val document: NoteManifest, val tokens: List<List<String>>)
    private data class Edit(val before: State, val after: State)
    private var tokenSequence = 0L
    private var state: State = sessionBoundary {
        require(sessionId.isNotBlank() && document.documentId != null) { "Session and document identity required" }
        require(historyLimit in 1..10_000)
        State(document, (0 until document.pageCount).map { page ->
            (0 until document.page(page).itemCount).map { nextToken() }
        })
    }
    private val undo = mutableListOf<Edit>()
    private val redo = mutableListOf<Edit>()
    private val correctable = mutableSetOf<String>()
    private var persistedRevision = if (initiallySaved) 0L else -1L
    var revision: Long = 0; private set
    var isClosed: Boolean = false; private set
    val isDirty: Boolean get() = revision != persistedRevision
    val canUndo: Boolean get() = !isClosed && undo.isNotEmpty()
    val canRedo: Boolean get() = !isClosed && redo.isNotEmpty()
    val snapshot: DocumentSnapshot get() = DocumentSnapshot(state.document, sessionId, revision)

    @Throws(SessionException::class)
    fun itemToken(page: Int, item: Int): String = sessionBoundary { state.tokens[page][item] }

    /** 整页传出对象身份，避免每次落笔逐个跨 Swift/Kotlin 边界。 */
    @Throws(SessionException::class)
    fun pageTokens(page: Int): List<String> = sessionBoundary { state.tokens[page].toList() }

    @Throws(SessionException::class)
    fun addLayer(page: Int, id: String, name: String) = sessionBoundary {
        ensureOpen(); commit(State(state.document.addLayer(page, id, name), state.tokens))
    }
    /** 选层改变持久化视图状态，不占用内容撤销。 */
    @Throws(SessionException::class)
    fun selectLayer(page: Int, id: String) = sessionBoundary {
        ensureOpen()
        if (state.document.page(page).activeLayerId != id) {
            state = State(state.document.selectLayer(page, id), state.tokens); advance()
        }
    }
    @Throws(SessionException::class)
    fun updateLayer(page: Int, id: String, name: String, visible: Boolean, locked: Boolean) = sessionBoundary {
        ensureOpen(); commit(State(state.document.updateLayer(page, id, name, visible, locked), state.tokens))
    }
    @Throws(SessionException::class)
    fun reorderLayer(page: Int, id: String, index: Int) = sessionBoundary {
        ensureOpen(); commit(State(state.document.reorderLayer(page, id, index), state.tokens))
    }
    @Throws(SessionException::class)
    fun deleteLayer(page: Int, id: String) = sessionBoundary {
        ensureOpen()
        val current = state.document.page(page)
        val document = state.document.deleteLayer(page, id)
        val removed = state.tokens[page].filterIndexed { index, _ -> current.item(index).layerId == id }.toSet()
        val tokens = state.tokens.toMutableList().apply { this[page] = this[page].filterNot { it in removed } }
        commit(State(document, tokens)); correctable.removeAll(removed)
    }
    @Throws(SessionException::class)
    fun moveToLayer(page: Int, tokens: List<String>, layer: String) = sessionBoundary {
        ensureOpen()
        val selected = tokens.toSet()
        val indices = state.tokens[page].indices.filter { state.tokens[page][it] in selected }.toSet()
        if (indices.isNotEmpty()) {
            commit(State(state.document.moveItemsToLayer(page, indices, layer), state.tokens))
            correctable.removeAll(selected)
        }
    }

    @Throws(SessionException::class)
    fun setPaper(page: Int, pattern: String, spacing: Double, layout: Int, allPages: Boolean) = sessionBoundary {
        ensureOpen()
        require(pattern in setOf("none", "grid", "dots", "lines"))
        require(spacing.isFinite() && spacing in 1.0..10000.0 && layout in 0..24)
        val key = if (state.document.format == "xcanvas") "background" else "style"
        require(key != "background" || layout == 0)
        var document = state.document
        val selected = if (allPages) 0 until document.pageCount else page..page
        for (index in selected) {
            val existing = document.page(index)
            require(existing.pdfPage == null)
            val style = existing.propertyJSON(key)?.let { JsonSlice.parse(it) } ?: JsonSlice.parse("{}")
            val fields = style.fields()
            require("template" !in fields) { "Embedded template must be retained" }
            fields["pattern"] = JsonSlice.text(pattern)
            fields["spacing"] = JsonSlice.number(spacing)
            if (key == "style") {
                // iPad 扩展使用已有数值参数区，旧端仍可显示基础格线。
                val params = fields["params"]?.fields() ?: linkedMapOf()
                if (layout == 0) params.remove("xnotes_layout_v1")
                else params["xnotes_layout_v1"] = JsonSlice.number(layout.toDouble())
                if (params.isEmpty()) fields.remove("params") else fields["params"] = JsonSlice.objectOf(params)
            }
            val updated = existing.encoded().with(key, JsonSlice.objectOf(fields))
            document = document.replacingPage(index, NotePage(updated))
        }
        commit(State(document, state.tokens))
    }

    @Throws(SessionException::class)
    fun appendPaperPage(sourcePage: Int, width: Double, height: Double): Int = sessionBoundary {
        ensureOpen()
        val page = state.document.pageCount
        val original = state.document.page(sourcePage)
        var document = state.document.appendBlankPage(width,height)
        val style = original.propertyJSON("style")
        if (original.pdfPage == null && style != null) {
            val paper = JsonSlice.parse(style)
            if ("template" !in paper.fields()) {
                document = document.replacingPage(page,NotePage(document.page(page).encoded().with("style",paper)))
            }
        }
        commit(State(document,state.tokens + listOf(emptyList())))
        page
    }

    @Throws(SessionException::class)
    fun appendBlankPage(width: Double, height: Double): Int = sessionBoundary {
        ensureOpen()
        val page = state.document.pageCount
        val document = state.document.appendBlankPage(width, height)
        commit(State(document, state.tokens + listOf(emptyList())))
        page
    }

    @Throws(SessionException::class)
    fun removePage(page: Int) = sessionBoundary {
        ensureOpen()
        val document = state.document.removePage(page)
        val removed = state.tokens[page].toSet()
        commit(State(document, state.tokens.filterIndexed { index, _ -> index != page }))
        correctable.removeAll(removed)
    }
    @Throws(SessionException::class)
    fun reorderPage(from: Int, to: Int) = sessionBoundary {
        ensureOpen()
        if (from == to) return@sessionBoundary
        val document = state.document.reorderPage(from, to)
        val tokens = state.tokens.toMutableList(); tokens.add(to, tokens.removeAt(from))
        commit(State(document, tokens))
    }

    /** 公式沿用文本对象，编辑时保留未知字段、对象身份、图层和原有顺序。 */
    @Throws(SessionException::class)
    fun putFormula(page: Int, token: String?, source: String, x: Double, y: Double,
                   width: Double, size: Double, argb: Int) = sessionBoundary {
        ensureOpen()
        require(source.isNotBlank() && source.length <= 2048 && x.isFinite() && y.isFinite())
        require(width.isFinite() && width > 0 && size in 6.0..144.0)
        val current = state.document.page(page)
        val layer = (0 until current.layerCount).map { current.layer(it) }.single { it.id == current.activeLayerId }
        require(layer.visible && !layer.locked)
        val index = if (token == null) current.itemCount else state.tokens[page].indexOf(token)
        require(index >= 0)
        val items = current.itemsCopy().toMutableList()
        val fields = if (token == null) linkedMapOf<String,JsonSlice>() else {
            val item = items[index]
            require(item.kind == "text" && item.layerId == layer.id && item.propertyJSON("xnotes_math") == "1")
            item.payload.fields().also { require(it["locked"]?.boolean() != true) }
        }
        fields["kind"] = JsonSlice.text("text")
        fields["xnotes_math"] = JsonSlice.parse("1")
        fields["text"] = JsonSlice.text(source)
        fields["point_size"] = JsonSlice.number(size)
        fields["width"] = JsonSlice.number(width)
        fields["pos"] = JsonSlice.arrayOf(listOf(JsonSlice.number(x),JsonSlice.number(y)))
        val rgb = listOf(16,8,0).map { (argb ushr it) and 255 }
        fields["rgba"] = JsonSlice.parse((rgb + 255).joinToString(",","[","]"))
        if (layer.id != "default") fields["layer"] = JsonSlice.text(layer.id)
        val newItem = NoteItem(JsonSlice.objectOf(fields))
        val tokens = state.tokens.toMutableList()
        if (token == null) {
            items.add(newItem)
            tokens[page] = tokens[page] + nextToken()
        } else items[index] = newItem
        commit(State(state.document.replacingPage(page,current.replacing(items)),tokens))
    }

    @Throws(SessionException::class)
    fun graphAxes(page: Int, index: Int): GraphAxes = sessionBoundary {
        ensureOpen()
        GraphAxes.read(state.document.page(page),index)
    }

    @Throws(SessionException::class)
    fun putAxes(page: Int, original: GraphAxes?, style: String?, group: String,
                x: Double, y: Double, radius: Double, pitch: Double, expectedRevision: Long) = sessionBoundary {
        ensureOpen()
        require(revision == expectedRevision)
        val p = state.document.page(page)
        val layer = (0 until p.layerCount).map { p.layer(it) }.single { it.id == p.activeLayerId }
        require(layer.visible && !layer.locked)
        val old = original?.let { GraphAxes.read(p,it.first).also { found -> require(found.group == group) } }
        val start = old?.first ?: p.itemCount
        val count = old?.count ?: 0
        val axes = GraphAxes(start,x,y,radius,pitch,group)
        val template = if (old != null) p.item(start) else NoteItem(JsonSlice.parse(requireNotNull(style)))
        require(template.kind == "stroke" && template.layerId == layer.id)
        val lines = List(axes.count) { i -> axes.line(i, if (i < count) p.item(start+i) else template, i < count) }
        val items = p.itemsCopy().toMutableList()
        items.subList(start,start+count).clear()
        items.addAll(start,lines)
        val tokens = state.tokens[page].toMutableList()
        if (count > axes.count) tokens.subList(start+axes.count,start+count).clear()
        if (count < axes.count) tokens.addAll(start+count,List(axes.count-count) { nextToken() })
        commit(State(state.document.replacingPage(page,p.replacing(items)),state.tokens.toMutableList().apply { this[page] = tokens }))
    }

    /** 整个图形（含刻度、箭头或虚线）作为一个历史命令提交。 */
    @Throws(SessionException::class)
    fun appendDrawing(page: Int, strokes: List<String>) = sessionBoundary {
        ensureOpen()
        require(strokes.size in 1..512)
        val source = state.document.page(page)
        val layer = (0 until source.layerCount).map { source.layer(it) }.single { it.id == source.activeLayerId }
        require(layer.visible && !layer.locked)
        val additions = strokes.map { json ->
            NoteItem(JsonSlice.parse(json)).also {
                require(it.kind == "stroke" && it.layerId == layer.id && it.wireIdentity == null)
                require(it.payload.fields().getValue("samples").elements().isNotEmpty())
            }
        }
        val document = state.document.replacingPage(page, source.replacing(source.itemsCopy() + additions))
        val tokens = state.tokens.toMutableList().apply { this[page] = this[page] + additions.map { nextToken() } }
        commit(State(document, tokens))
    }

    /** 一次完整笔画（或其他对象）对应一次撤销；预测点不能传到此接口。 */
    @Throws(SessionException::class)
    fun append(page: Int, itemJSON: String, acceptsCorrections: Boolean = false): String = sessionBoundary {
        ensureOpen()
        val document = state.document.appendItem(page, itemJSON)
        val token = nextToken()
        val tokens = state.tokens.toMutableList().apply { this[page] = this[page] + token }
        commit(State(document, tokens))
        if (acceptsCorrections) correctable.add(token)
        token
    }

    @Throws(SessionException::class)
    fun erase(token: String): Boolean = sessionBoundary {
        ensureOpen()
        val location = locate(state, token) ?: return@sessionBoundary false
        val (page, item) = location
        val document = state.document.removeItem(page, item)
        val tokens = state.tokens.toMutableList().apply { this[page] = this[page].toMutableList().apply { removeAt(item) } }
        commit(State(document, tokens))
        correctable.remove(token)
        true
    }

    @Throws(SessionException::class)
    fun cutStrokes(page: Int, tokens: List<String>, path: SampleBatch, radius: Double): Boolean = sessionBoundary {
        ensureOpen()
        val source = state.document.page(page)
        val selected = tokens.toSet()
        require(state.tokens[page].containsAll(selected))
        val layer = (0 until source.layerCount).map { source.layer(it) }.single { it.id == source.activeLayerId }
        require(layer.visible && !layer.locked)
        val members = mutableListOf<String>()
        val items = mutableListOf<NoteItem>()
        var changed = false
        for ((i, token) in state.tokens[page].withIndex()) {
            val item = source.item(i)
            if (token !in selected) { items.add(item); members.add(token); continue }
            require(item.layerId == layer.id)
            val fragments = item.cutStroke(path, radius)
            if (fragments.singleOrNull() !== item) changed = true
            fragments.forEachIndexed { index, fragment ->
                items.add(fragment); members.add(if (index == 0) token else nextToken())
            }
        }
        if (changed) {
            val document = state.document.replacingPage(page, source.replacing(items))
            commit(State(document, state.tokens.toMutableList().apply { this[page] = members }))
            correctable.removeAll(selected)
        }
        changed
    }

    /** 橡皮的一次手势提交一个命令；预览和取消留在平台层，不提前破坏文档。 */
    @Throws(SessionException::class)
    fun eraseMany(tokens: List<String>): Int = sessionBoundary {
        ensureOpen()
        val selected = tokens.toSet()
        var document = state.document
        val remaining = state.tokens.mapIndexed { page, members ->
            for (item in members.indices.reversed()) {
                if (members[item] in selected) document = document.removeItem(page, item)
            }
            members.filterNot { it in selected }
        }
        val removed = state.tokens.sumOf { it.size } - remaining.sumOf { it.size }
        if (removed > 0) {
            commit(State(document, remaining))
            correctable.removeAll(selected)
        }
        removed
    }

    /** 整组平移一次提交；保持原对象身份、样式及未知字段，旧估计值不能把对象移回原位。 */
    @Throws(SessionException::class)
    fun translateStrokes(tokens: List<String>, dx: Double, dy: Double) = sessionBoundary {
        ensureOpen(); require(dx.isFinite() && dy.isFinite())
        if (dx == 0.0 && dy == 0.0) return@sessionBoundary
        var next = state
        val selected = tokens.toSet()
        for (token in selected) {
            val (pageIndex, index) = locate(state, token) ?: continue
            val page = state.document.page(pageIndex)
            val item = page.item(index)
            val layer = (0 until page.layerCount).map { page.layer(it) }.single { it.id == item.layerId }
            require(layer.visible && !layer.locked && item.propertyJSON("locked") != "true")
            require(item.kind == "stroke" && (item.propertyJSON("cuts") == null || item.propertyJSON("cuts") == "[]"))
            val payload = item.payload
            val samples = payload.fields().getValue("samples").elements().map { sample ->
                val values = sample.elements().toMutableList()
                require(values.size in 3..4)
                val x = values[0].number() + dx; val y = values[1].number() + dy
                require(x.isFinite() && y.isFinite())
                values[0] = JsonSlice.number(x); values[1] = JsonSlice.number(y)
                JsonSlice.arrayOf(values)
            }
            next = replacing(next, token, payload.with("samples", JsonSlice.arrayOf(samples)).raw)
        }
        if (next !== state) { commit(next); correctable.removeAll(selected) }
    }

    @Throws(SessionException::class)
    fun restyle(page: Int, tokens: List<String>, argb: Int, width: Double, changeColor: Boolean) = sessionBoundary {
        ensureOpen()
        val p = state.document.page(page)
        val selected = tokens.toSet()
        require(selected.isNotEmpty() && state.tokens[page].containsAll(selected))
        val layer = (0 until p.layerCount).map { p.layer(it) }.single { it.id == p.activeLayerId }
        require(layer.visible && !layer.locked && width in 1.0..144.0)
        val items = p.itemsCopy().mapIndexed { i, item ->
            if (state.tokens[page][i] !in selected) return@mapIndexed item
            require(item.kind == "stroke" && item.layerId == layer.id && item.propertyJSON("locked") != "true")
            val style = item.payload.fields().getValue("config")
            val changed = if (changeColor) {
                val rgb = listOf(16,8,0).map { (argb ushr it) and 255 }
                val alpha = style.fields().getValue("rgba").elements()[3].raw
                style.with("rgba", JsonSlice.parse((rgb + alpha).joinToString(",","[","]")))
            } else style.with("base_width",JsonSlice.number(width))
            NoteItem(item.payload.with("config",changed))
        }
        commit(State(state.document.replacingPage(page,p.replacing(items)),state.tokens))
        correctable.removeAll(selected)
    }

    /** 同页分组 ID 沿用格式中的整数；批量构造后只提交一次，失败时不修改历史。 */
    private fun nextGroup(page: Int): Int {
        val used = state.document.page(page).itemsCopy().mapNotNull { it.propertyJSON("group")?.toIntOrNull() }.toSet()
        return (1..used.size+1).first { it !in used }
    }

    private fun editSelection(page: Int, tokens: List<String>, change: (JsonSlice) -> JsonSlice) {
        ensureOpen()
        val p = state.document.page(page)
        val layer = (0 until p.layerCount).map { p.layer(it) }.single { it.id == p.activeLayerId }
        val selected = tokens.toSet()
        require(layer.visible && !layer.locked && selected.isNotEmpty() && state.tokens[page].containsAll(selected))
        val items = p.itemsCopy().mapIndexed { i, item ->
            if (state.tokens[page][i] !in selected) item else {
                require(item.kind == "stroke" && item.layerId == layer.id && item.propertyJSON("locked") != "true")
                NoteItem(change(item.payload))
            }
        }
        commit(State(state.document.replacingPage(page, p.replacing(items)), state.tokens))
        correctable.removeAll(selected)
    }

    @Throws(SessionException::class)
    fun groupStrokes(page: Int, tokens: List<String>, join: Boolean) = sessionBoundary {
        require(!join || tokens.toSet().size >= 2)
        val group = JsonSlice.parse(nextGroup(page).toString())
        editSelection(page, tokens) { payload ->
            if (join) payload.with("group", group) else JsonSlice.objectOf(payload.fields().filterKeys { it != "group" })
        }
    }

    @Throws(SessionException::class)
    fun mirrorStrokes(page: Int, tokens: List<String>, horizontal: Boolean, center: Double) = sessionBoundary {
        require(center.isFinite())
        val axis = if (horizontal) 0 else 1
        editSelection(page, tokens) { payload ->
            val points = payload.fields().getValue("samples").elements().map { point ->
                val values = point.elements().toMutableList()
                require(values.size in 3..4)
                values[axis] = JsonSlice.number(2 * center - values[axis].number())
                JsonSlice.arrayOf(values)
            }
            JsonSlice.objectOf(payload.fields().filterKeys { it != "xnotes_axes" }).with("samples", JsonSlice.arrayOf(points))
        }
    }

    @Throws(SessionException::class)
    fun selectionCopy(page: Int, tokens: List<String>): List<String> = sessionBoundary {
        ensureOpen()
        val p = state.document.page(page)
        val selected = tokens.toSet()
        require(selected.isNotEmpty() && state.tokens[page].containsAll(selected))
        state.tokens[page].mapIndexedNotNull { i, token ->
            if (token !in selected) return@mapIndexedNotNull null
            val item = p.item(i)
            require(item.kind == "stroke" && item.propertyJSON("locked") != "true")
            // 副本不继承原对象、分组或图层身份。
            JsonSlice.objectOf(item.payload.fields().filterKeys { it !in setOf("id","group","layer","xnotes_axes") }).raw
        }
    }

    @Throws(SessionException::class)
    fun pasteStrokes(page: Int, strokes: List<String>, dx: Double, dy: Double) = sessionBoundary {
        ensureOpen()
        val layer = state.document.page(page).activeLayerId
        require(dx.isFinite() && dy.isFinite())
        val translated = strokes.map { raw ->
            val item = JsonSlice.parse(raw)
            val samples = item.fields().getValue("samples").elements().map { point ->
                val values = point.elements().toMutableList()
                require(values.size in 3..4)
                values[0] = JsonSlice.number(values[0].number() + dx)
                values[1] = JsonSlice.number(values[1].number() + dy)
                JsonSlice.arrayOf(values)
            }
            item.with("layer",JsonSlice.text(layer)).with("samples",JsonSlice.arrayOf(samples)).raw
        }
        appendDrawing(page,translated)
    }

    @Throws(SessionException::class)
    fun transformStrokes(tokens: List<String>, centerX: Double, centerY: Double, scale: Double, radians: Double) = sessionBoundary {
        ensureOpen()
        require(centerX.isFinite() && centerY.isFinite() && scale.isFinite() && scale in 0.01..100.0 && radians.isFinite())
        var next = state
        val selected = tokens.toSet()
        for (token in selected) {
            val (pageIndex, index) = locate(state, token) ?: continue
            val page = state.document.page(pageIndex)
            val item = page.item(index)
            val layer = (0 until page.layerCount).map { page.layer(it) }.single { it.id == item.layerId }
            require(layer.visible && !layer.locked && item.propertyJSON("locked") != "true")
            next = State(next.document.transformStroke(pageIndex, index, centerX, centerY, scale, radians), next.tokens)
        }
        if (next !== state) { commit(next); correctable.removeAll(selected) }
    }

    @Throws(SessionException::class)
    fun undo(): Boolean = sessionBoundary {
        ensureOpen()
        if (undo.isEmpty()) return@sessionBoundary false
        val edit = undo.removeAt(undo.lastIndex)
        invalidateRemoved(state, edit.before)
        state = edit.before; redo.add(edit); advance()
        true
    }

    @Throws(SessionException::class)
    fun redo(): Boolean = sessionBoundary {
        ensureOpen()
        if (redo.isEmpty()) return@sessionBoundary false
        val edit = redo.removeAt(redo.lastIndex)
        invalidateRemoved(state, edit.after)
        state = edit.after; undo.add(edit); advance()
        true
    }

    /** 迟到修正发布新 revision，但不新增撤销步骤；被删/撤销的身份不再接受旧回调。 */
    @Throws(SessionException::class)
    fun correct(token: String, itemJSON: String): Boolean = sessionBoundary {
        if (isClosed || token !in correctable || locate(state, token) == null) return@sessionBoundary false
        val updated = replacing(state, token, itemJSON)
        // 先构造所有新快照，验证失败时不能只修改一部分历史。
        val nextUndo = undo.map { Edit(replacing(it.before, token, itemJSON), replacing(it.after, token, itemJSON)) }
        val nextRedo = redo.map { Edit(replacing(it.before, token, itemJSON), replacing(it.after, token, itemJSON)) }
        state = updated
        undo.clear(); undo.addAll(nextUndo); redo.clear(); redo.addAll(nextRedo)
        advance()
        true
    }

    /** UIKit 不再等待此笔画的估计值更新后释放回调许可，避免长时间编辑积累身份。 */
    fun finishCorrections(token: String) { correctable.remove(token) }

    /** 存储仅在校验并原子发布成功后调用；完成旧快照不会把更新的编辑标成已保存。 */
    @Throws(SessionException::class)
    fun markSaved(saved: DocumentSnapshot) = sessionBoundary {
        require(saved.sessionId == sessionId && saved.document.documentId == state.document.documentId) { "Snapshot belongs to another document session" }
        require(saved.revision in 0..revision) { "Invalid saved revision" }
        persistedRevision = maxOf(persistedRevision, saved.revision)
    }

    fun close() { isClosed = true; correctable.clear(); undo.clear(); redo.clear() }

    private fun replacing(value: State, token: String, itemJSON: String): State {
        val location = locate(value, token) ?: return value
        val (page, item) = location
        return State(value.document.replaceItem(page, item, itemJSON), value.tokens)
    }
    private fun locate(value: State, token: String): Pair<Int, Int>? {
        for ((page, tokens) in value.tokens.withIndex()) {
            val item = tokens.indexOf(token)
            if (item >= 0) return page to item
        }
        return null
    }
    private fun commit(next: State) {
        undo.add(Edit(state, next))
        if (undo.size > historyLimit) undo.removeAt(0)
        redo.clear(); state = next; advance()
    }
    private fun invalidateRemoved(before: State, after: State) {
        val remaining = after.tokens.flatten().toSet()
        before.tokens.flatten().filterNot { it in remaining }.forEach { correctable.remove(it) }
    }
    private fun nextToken(): String = "$sessionId:${tokenSequence++}"
    private fun advance() { revision += 1 }
    private fun ensureOpen() { check(!isClosed) { "Document session is closed" } }
}

private inline fun <T> sessionBoundary(block: () -> T): T = try { block() }
catch (error: SessionException) { throw error }
catch (error: Exception) { throw SessionException(error.message ?: "Document operation failed") }
