package com.xnotes.shared.format

import kotlin.math.cos
import kotlin.math.sin

/** 内容命令单独替换，估计输入修正仍只能修改 samples，不能借此改笔刷样式。 */
internal fun NoteManifest.transformStroke(pageIndex: Int, itemIndex: Int, cx: Double, cy: Double, scale: Double, radians: Double): NoteManifest {
    val page = page(pageIndex)
    val items = page.itemsCopy().toMutableList()
    items[itemIndex] = NoteItem(JsonSlice.parse(items[itemIndex].transformedStroke(cx, cy, scale, radians)))
    return replacingPage(pageIndex, page.replacing(items))
}

/** 首批仅处理已支持的普通笔/荧光笔，未知字段原样保留；有方向的笔刷需独立变换语义。 */
internal fun NoteItem.transformedStroke(cx: Double, cy: Double, scale: Double, radians: Double): String {
    val fields = payload.fields()
    require(kind == "stroke" && fields["tool"]?.string() in setOf("pen", "highlighter"))
    require(fields["cuts"]?.elements()?.isEmpty() != false)
    val config = fields.getValue("config")
    val style = config.fields()
    require(style["direction_strength"]?.number()?.let { it == 0.0 } != false)
    require(style["speed_strength"]?.number()?.let { it == 0.0 } != false)
    require(style["taper_enabled"]?.boolean() != true && style["neon"]?.boolean() != true)
    val width = style.getValue("base_width").number() * scale
    require(width.isFinite() && width > 0)
    val c = cos(radians); val s = sin(radians)
    val samples = fields.getValue("samples").elements().map { point ->
        val values = point.elements().toMutableList(); require(values.size in 3..4)
        val x = values[0].number() - cx; val y = values[1].number() - cy
        values[0] = JsonSlice.number(cx + scale * (x * c - y * s))
        values[1] = JsonSlice.number(cy + scale * (x * s + y * c))
        JsonSlice.arrayOf(values)
    }
    var transformed = payload.with("samples", JsonSlice.arrayOf(samples)).with("config", config.with("base_width", JsonSlice.number(width)))
    fields["smooth_scale"]?.let { transformed = transformed.with("smooth_scale", JsonSlice.number(it.number() / scale)) }
    return transformed.raw
}
