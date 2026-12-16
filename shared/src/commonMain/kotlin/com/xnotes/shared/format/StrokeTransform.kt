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

/** 书法笔沿用 Android 的变换语义：变换采样后按新行笔方向重建粗细；不固化旧几何。 */
internal fun NoteItem.transformedStroke(cx: Double, cy: Double, scale: Double, radians: Double): String {
    val fields = payload.fields()
    require(kind == "stroke" && fields["tool"]?.string() in setOf("pen", "calligraphy", "highlighter", "dashed", "speed", "taper"))
    require(fields["cuts"]?.elements()?.isEmpty() != false)
    val config = fields.getValue("config")
    val style = config.fields()
    require(fields["tool"]?.string() == "calligraphy" || style["direction_strength"]?.number()?.let { it == 0.0 } != false)
    require(style["neon"]?.boolean() != true)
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
    var resized = config.with("base_width", JsonSlice.number(width))
    for (key in listOf("dash_length","dash_gap")) style[key]?.let { resized = resized.with(key, JsonSlice.number(it.number() * scale)) }
    var transformed = payload.with("samples", JsonSlice.arrayOf(samples)).with("config", resized)
    fields["speed_scale"]?.let { transformed = transformed.with("speed_scale", JsonSlice.number(it.number() / scale)) }
    if (scale != 1.0) transformed = transformed.with("smooth_scale", JsonSlice.number((fields["smooth_scale"]?.number() ?: 1.0) / scale))
    return transformed.raw
}
