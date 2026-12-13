package com.xnotes.shared.stroke

/** 正式笔刷的不可变设置；实时、预测与落盘使用同一份参数，不改写原始压力样本。 */
class InkBrush @Throws(IllegalArgumentException::class) constructor(val kind: String, val opacity: Double) {
    init {
        require(kind in setOf("pressure", "uniform", "calligraphy", "highlighter", "gel", "brush"))
        require(opacity.isFinite() && opacity in 0.1..1.0)
    }
    val highlighter: Boolean get() = kind == "highlighter"
    val tool: String get() = if (kind == "calligraphy") "calligraphy" else if (highlighter) "highlighter" else "pen"
    val pressureEnabled: Boolean get() = kind != "uniform" && !highlighter
    val minimumFactor: Double get() = when (kind) {
        "pressure" -> 0.35
        "calligraphy" -> 0.40
        "gel" -> 0.82
        "brush" -> 0.08
        else -> 1.0
    }
    val directionStrength: Double get() = if (kind == "calligraphy") 0.60 else 0.0
    val holdEnds: Boolean get() = kind != "calligraphy"
}
