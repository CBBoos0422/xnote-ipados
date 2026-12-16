package com.xnotes.shared.format

import com.xnotes.shared.SampleBatch
import kotlin.math.*

private data class XY(val x: Double, val y: Double) {
    operator fun minus(p: XY) = XY(x - p.x, y - p.y)
    infix fun dot(p: XY) = x * p.x + y * p.y
    infix fun cross(p: XY) = x * p.y - y * p.x
}

/** 在笔迹段参数 [0,1] 上求与橡皮扫过的胶囊相交的区间，长直线也能在两个采样点之间被切断。 */
private fun cuts(p: XY, q: XY, path: List<XY>, r: Double): List<Pair<Double, Double>> {
    val d = q - p
    val dd = d dot d
    val ranges = mutableListOf<Pair<Double, Double>>()
    fun interval(start: Double, end: Double) {
        if (start < 1 && end > 0 && start < end) ranges += max(0.0, start) to min(1.0, end)
    }
    fun clip(origin: Double, delta: Double, lo: Double, hi: Double): Pair<Double, Double> {
        if (delta == 0.0) return if (origin in lo..hi) 0.0 to 1.0 else 1.0 to 0.0
        val a = (lo - origin) / delta; val b = (hi - origin) / delta
        return min(a,b) to max(a,b)
    }
    for (i in path.indices) {
        val a = path[i]
        val b = path.getOrElse(i + 1) { a }
        if (max(p.x,q.x) < min(a.x,b.x)-r || min(p.x,q.x) > max(a.x,b.x)+r ||
            max(p.y,q.y) < min(a.y,b.y)-r || min(p.y,q.y) > max(a.y,b.y)+r) continue
        val u = p - a
        val v = b - a
        val vv = v dot v
        val k = u dot d
        val c = (u dot u) - r*r
        if (dd == 0.0) {
            if (c <= 0.0) return listOf(0.0 to 1.0)
        } else {
            val discriminant = k*k - dd*c
            if (discriminant > 0.0) {
                val h = sqrt(discriminant)
                interval((-k-h)/dd, (-k+h)/dd)
            }
        }
        if (vv == 0.0) continue
        val span = r*sqrt(vv)
        val along = clip(u dot v, d dot v, 0.0, vv)
        val across = clip(u cross v, d cross v, -span, span)
        interval(max(along.first, across.first), min(along.second, across.second))
    }
    return ranges.sortedBy { it.first }
}

internal fun NoteItem.cutStroke(eraser: SampleBatch, radius: Double): List<NoteItem> {
    require(kind == "stroke" && radius.isFinite() && radius > 0 && eraser.count > 0)
    val fields = payload.fields()
    require(fields["locked"]?.boolean() != true && fields["cuts"]?.elements()?.isEmpty() != false)
    // 凸形和遮挡胶带作为完整对象擦除，避免切开轮廓后重新闭合出意外的填充区域。
    if (fields["xnotes_fill"]?.boolean() == true || fields["xnotes_tape"]?.boolean() == true) return emptyList()
    val path = List(eraser.count) { XY(eraser.x(it), eraser.y(it)) }
    val source = fields.getValue("samples").elements()
    val samples = source.map { it.elements().also { a -> require(a.size in 3..4) } }
    val points = samples.map { XY(it[0].number(), it[1].number()) }
    require(points.isNotEmpty())
    val parts = mutableListOf<NoteItem>()
    val part = mutableListOf<JsonSlice>()
    fun flush() {
        if (part.isEmpty()) return
        val copy = fields.toMutableMap()
        copy.remove("xnotes_axes")
        // 只有首段继承原文件身份，新段与普通新笔迹一样由会话分配独立 token。
        if (parts.isNotEmpty()) copy.remove("id")
        copy["samples"] = JsonSlice.arrayOf(part)
        parts += NoteItem(JsonSlice.objectOf(copy))
        part.clear()
    }
    if (points.size == 1) return if (cuts(points[0], points[0], path, radius).isEmpty()) listOf(this) else emptyList()
    var hit = false
    for (i in 1..points.lastIndex) {
        fun at(t: Double): JsonSlice {
            if (t == 0.0) return source[i - 1]
            if (t == 1.0) return source[i]
            val a = samples[i - 1]; val b = samples[i]
            return JsonSlice.arrayOf(List(min(a.size, b.size)) { j ->
                JsonSlice.number(a[j].number() * (1-t) + b[j].number() * t)
            })
        }
        var start = 0.0
        for ((left, right) in cuts(points[i-1], points[i], path, radius)) {
            if (right <= start) continue
            hit = true
            if (left > start) {
                if (part.isEmpty()) part.add(at(start))
                part.add(at(left))
            }
            flush()
            start = right
        }
        if (start < 1.0) {
            if (part.isEmpty()) part.add(at(start))
            part.add(source[i])
        }
    }
    if (!hit) return listOf(this)
    flush()
    return parts
}
