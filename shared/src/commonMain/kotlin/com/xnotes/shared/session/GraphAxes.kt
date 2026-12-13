package com.xnotes.shared.session

import com.xnotes.shared.format.JsonSlice
import com.xnotes.shared.format.NoteItem
import com.xnotes.shared.format.NotePage

/** 用普通直线记录轴和刻度。扩展字段仅用于确认这些线仍是同一个完整图形。 */
class GraphAxes internal constructor(
    val first: Int, val x: Double, val y: Double, val radius: Double, val pitch: Double,
    val group: String
) {
    init {
        require(first >= 0 && group.length in 1..64)
        require(x.isFinite() && y.isFinite() && radius.isFinite() && pitch.isFinite())
        require(radius > 0 && pitch > 0 && pitch >= radius / 32)
    }
    private val steps = (radius / pitch).toInt().coerceAtMost(32)
    internal val count = 2 + 4 * steps

    // 从原点往外排列，每增加一格只在尾部增加四条线，保留已有刻度的身份。
    private fun samples(i: Int): JsonSlice {
        val tick = minOf(radius / 12, pitch / 8)
        val distance = ((i - 2) / 4 + 1) * pitch * (if ((i - 2) % 4 < 2) 1 else -1)
        fun point(a: Double, b: Double) = JsonSlice.arrayOf(listOf(
            JsonSlice.number(a), JsonSlice.number(b), JsonSlice.parse("1")
        ))
        val ends = when {
            i == 0 -> listOf(point(x-radius,y), point(x+radius,y))
            i == 1 -> listOf(point(x,y+radius), point(x,y-radius))
            i % 2 == 0 -> listOf(point(x+distance,y-tick),point(x+distance,y+tick))
            else -> listOf(point(x-tick,y+distance),point(x+tick,y+distance))
        }
        return JsonSlice.arrayOf(ends)
    }
    private fun tag(i: Int) = JsonSlice.arrayOf(listOf(
        JsonSlice.text(group), JsonSlice.parse(i.toString()), JsonSlice.number(x),
        JsonSlice.number(y), JsonSlice.number(radius), JsonSlice.number(pitch)
    ))

    internal fun line(i: Int, source: NoteItem, existing: Boolean): NoteItem {
        val fields = source.payload.fields()
        if (!existing) fields.keys.retainAll(setOf("kind","tool","config","layer"))
        fields["straight"] = JsonSlice.parse("true")
        fields["samples"] = samples(i)
        fields["xnotes_axes"] = tag(i)
        return NoteItem(JsonSlice.objectOf(fields))
    }

    internal companion object {
        fun read(page: NotePage, index: Int): GraphAxes {
            val tag = page.item(index).payload.fields().getValue("xnotes_axes").elements()
            require(tag.size == 6)
            val part = tag[1].integer()
            val axes = GraphAxes(index-part,tag[2].number(),tag[3].number(),tag[4].number(),tag[5].number(),tag[0].string())
            require(part in 0 until axes.count && axes.first <= page.itemCount - axes.count)
            val layer = (0 until page.layerCount).map { page.layer(it) }.single { it.id == page.activeLayerId }
            require(layer.visible && !layer.locked)
            // 擦除、拆分或单独移动后只能按普通笔迹处理，避免重建时复活已擦内容。
            repeat(axes.count) { i ->
                val item = page.item(axes.first + i)
                require(item.kind == "stroke" && item.layerId == layer.id && item.propertyJSON("locked") != "true")
                require(item.propertyJSON("straight") == "true" && item.propertyJSON("cuts") == null)
                require(item.propertyJSON("xnotes_axes") == axes.tag(i).raw && item.propertyJSON("samples") == axes.samples(i).raw)
            }
            return axes
        }
    }
}
