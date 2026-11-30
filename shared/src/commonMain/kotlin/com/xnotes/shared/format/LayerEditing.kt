package com.xnotes.shared.format

/** 沿用 Android layers 元数据；未知容器和条目字段随编辑保留。 */
internal fun NotePage.layerMetadata(): JsonSlice = propertyJSON("layers")?.let(JsonSlice::parse)
    ?: JsonSlice.parse("""{"active":"default","entries":[{"id":"default","name":"","visible":true,"locked":false}]}""")

internal fun NoteManifest.editLayers(pageIndex: Int, active: String, entries: List<JsonSlice>): NoteManifest {
    val page = page(pageIndex)
    return replacingPage(pageIndex, page.replacingLayers(page.layerMetadata()
        .with("active", JsonSlice.text(active)).with("entries", JsonSlice.arrayOf(entries))))
}
internal fun NoteManifest.addLayer(page: Int, id: String, name: String): NoteManifest {
    require(id.isNotBlank() && name.length <= 200)
    val current = page(page)
    val entries = current.layerMetadata().fields().getValue("entries").elements()
    require(entries.none { it.fields().getValue("id").string() == id })
    val layer = JsonSlice.parse("""{"visible":true,"locked":false}""").with("id", JsonSlice.text(id)).with("name", JsonSlice.text(name))
    return editLayers(page, id, entries + layer)
}
internal fun NoteManifest.selectLayer(page: Int, id: String): NoteManifest = editLayers(page, id,
    page(page).layerMetadata().fields().getValue("entries").elements())

internal fun NoteManifest.updateLayer(page: Int, id: String, name: String, visible: Boolean, locked: Boolean): NoteManifest {
    require(name.length <= 200)
    val current = page(page)
    val entries = current.layerMetadata().fields().getValue("entries").elements()
    require(entries.any { it.fields().getValue("id").string() == id })
    return editLayers(page, current.activeLayerId, entries.map {
        if (it.fields().getValue("id").string() != id) it else it.with("name", JsonSlice.text(name))
            .with("visible", JsonSlice.parse(visible.toString())).with("locked", JsonSlice.parse(locked.toString()))
    })
}
internal fun NoteManifest.reorderLayer(page: Int, id: String, index: Int): NoteManifest {
    val current = page(page)
    val entries = current.layerMetadata().fields().getValue("entries").elements().toMutableList()
    val from = entries.indexOfFirst { it.fields().getValue("id").string() == id }
    require(from >= 0 && index in entries.indices)
    entries.add(index, entries.removeAt(from))
    return editLayers(page, current.activeLayerId, entries)
}
internal fun NoteManifest.deleteLayer(page: Int, id: String): NoteManifest {
    val current = page(page)
    val entries = current.layerMetadata().fields().getValue("entries").elements()
    require(entries.size > 1 && entries.any { it.fields().getValue("id").string() == id })
    val retained = entries.filterNot { it.fields().getValue("id").string() == id }
    val active = if (current.activeLayerId == id) retained.last().fields().getValue("id").string() else current.activeLayerId
    return replacingPage(page, current.replacing(current.itemsCopy().filterNot { it.layerId == id }))
        .editLayers(page, active, retained)
}
internal fun NoteManifest.moveItemsToLayer(page: Int, indices: Set<Int>, layer: String): NoteManifest {
    val current = page(page)
    val target = (0 until current.layerCount).map { current.layer(it) }.single { it.id == layer }
    require(target.visible && !target.locked)
    val items = current.itemsCopy().mapIndexed { index, item ->
        if (index !in indices) item else {
            val source = (0 until current.layerCount).map { current.layer(it) }.single { it.id == item.layerId }
            require(source.visible && !source.locked && item.propertyJSON("locked") != "true")
            NoteItem(item.payload.with("layer", JsonSlice.text(layer)))
        }
    }
    return replacingPage(page, current.replacing(items))
}
