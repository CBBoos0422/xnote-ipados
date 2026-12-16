package com.xnotes.shared.stroke

/** 正式笔刷的不可变设置；实时、预测与落盘使用同一份参数，不改写原始压力样本。 */
class InkBrush private constructor(val kind: String, val opacity: Double, val speedScale: Double) {
    @Throws(IllegalArgumentException::class)
    constructor(kind: String, opacity: Double) : this(kind, opacity, 1.0)
    @Throws(IllegalArgumentException::class)
    fun atZoom(zoom: Double) = InkBrush(kind, opacity, zoom)
    init {
        require(kind in setOf("pressure", "uniform", "calligraphy", "highlighter", "gel", "brush", "pencil", "dashed", "speed", "taper"))
        require(speedScale.isFinite() && speedScale > 0)
        require(opacity.isFinite() && opacity in 0.1..1.0)
    }
    val highlighter: Boolean get() = kind == "highlighter"
    val tool: String get() = when (kind) {
        "calligraphy", "highlighter", "dashed", "speed", "taper" -> kind
        else -> "pen"
    }
    val speedStrength: Double get() = if (kind == "speed") 0.88 else 0.0
    val taperEnabled: Boolean get() = kind == "taper"
    val taperMinimum: Double get() = 0.06
    val pressureEnabled: Boolean get() = minimumFactor != 1.0
    val minimumFactor: Double get() = when (kind) {
        "pressure" -> 0.35
        "calligraphy" -> 0.40
        "gel" -> 0.82
        "brush" -> 0.08
        "pencil" -> 0.24
        else -> 1.0
    }
    val directionStrength: Double get() = if (kind == "calligraphy") 0.60 else 0.0
    val holdEnds: Boolean get() = kind != "calligraphy"
}
