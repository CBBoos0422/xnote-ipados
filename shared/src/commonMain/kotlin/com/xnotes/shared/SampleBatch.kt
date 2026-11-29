package com.xnotes.shared

/** 一次跨平台调用传入一批 x/y/pressure/time；复制所有权，后续输入不能修改冻结快照。 */
class SampleBatch @Throws(IllegalArgumentException::class) constructor(packed: DoubleArray) {
    private val values = packed.copyOf()
    init {
        require(values.size % 4 == 0) { "Samples require four components" }
        require(values.all { it.isFinite() }) { "Samples must be finite" }
        for (i in 0 until values.size / 4) {
            require(values[i * 4 + 2] in 0.0..1.0) { "Pressure outside 0..1" }
            require(values[i * 4 + 3] >= 0.0) { "Negative elapsed time" }
        }
    }
    val count: Int get() = values.size / 4
    fun packedCopy(): DoubleArray = values.copyOf()
    internal fun x(index: Int) = values[index * 4]
    internal fun y(index: Int) = values[index * 4 + 1]
    internal fun pressure(index: Int) = values[index * 4 + 2]
    internal fun time(index: Int) = values[index * 4 + 3]
}
