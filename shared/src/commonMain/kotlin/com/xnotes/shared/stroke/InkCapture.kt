package com.xnotes.shared.stroke

import com.xnotes.shared.SampleBatch

/**
 * 单笔输入的所有权边界。平台串行提交合并点；预测只用于显示，从不进入完成结果。
 * 不执行距离抽样或抬笔简化，保留正式输入供格式编码和迟到估计值修正。
 */
class InkCapture {
    private val actual = mutableListOf<Sample>()
    private var predicted = emptyList<Sample>()
    var ended = false; private set
    var cancelled = false; private set
    val actualCount: Int get() = actual.size
    val predictedCount: Int get() = predicted.size

    @Throws(IllegalArgumentException::class)
    fun append(batch: SampleBatch) {
        require(!ended && !cancelled) { "Stroke no longer accepts input" }
        val points = unpack(batch)
        validateOrder(points, actual.lastOrNull()?.t ?: 0.0)
        actual.addAll(points)
        predicted = emptyList()
    }

    @Throws(IllegalArgumentException::class)
    fun replacePredictions(batch: SampleBatch) {
        require(!ended && !cancelled && actual.isNotEmpty()) { "Prediction requires active input" }
        val points = unpack(batch)
        validateOrder(points, actual.last().t)
        predicted = points
    }

    /** UIKit 的估计值索引由平台映射为正式样本下标；取消后所有修正失效。 */
    @Throws(IllegalArgumentException::class)
    fun correct(index: Int, batch: SampleBatch): Boolean {
        if (cancelled) return false
        require(batch.count == 1 && index in actual.indices) { "Invalid correction" }
        val point = unpack(batch).single()
        // 估计值只修正位置/压力，不改变正式时间轴和样本身份。
        require(point.t == actual[index].t) { "Correction cannot change elapsed time" }
        actual[index] = point
        predicted = emptyList()
        return true
    }

    @Throws(IllegalArgumentException::class)
    fun finish(): SampleBatch {
        require(!cancelled && !ended && actual.isNotEmpty()) { "Cannot finish stroke" }
        ended = true; predicted = emptyList()
        return pack(actual)
    }

    /** 完成后再次取快照用于迟到修正；此前返回的保存快照保持独立。 */
    @Throws(IllegalArgumentException::class)
    fun completedSamples(): SampleBatch {
        require(ended && !cancelled) { "Stroke is not committed" }
        return pack(actual)
    }

    /** 实时显示接口的名字明确表达其可能含预测点，不供持久化使用。 */
    fun previewSamples(): SampleBatch = pack(actual + predicted)

    fun cancel() {
        cancelled = true; predicted = emptyList(); actual.clear()
    }

    private fun unpack(batch: SampleBatch) = (0 until batch.count).map {
        Sample(batch.x(it), batch.y(it), batch.pressure(it), batch.time(it))
    }
    private fun validateOrder(points: List<Sample>, initial: Double) {
        var previous = initial
        for (point in points) { require(point.t >= previous) { "Out-of-order input" }; previous = point.t }
    }
    private fun pack(points: List<Sample>) = SampleBatch(DoubleArray(points.size * 4) { i ->
        val point = points[i / 4]
        when (i % 4) { 0 -> point.x; 1 -> point.y; 2 -> point.pressure; else -> point.t }
    })
}
