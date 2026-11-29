package com.xnotes.shared

import com.xnotes.shared.stroke.StrokeEngine
import kotlinx.cinterop.ExperimentalForeignApi
import kotlinx.cinterop.addressOf
import kotlinx.cinterop.usePinned
import platform.Foundation.NSData
import platform.Foundation.create
import platform.posix.memcpy

/**
 * Apple ARM64 的批量桥接：输入为原生端序 Double x/y/pressure/elapsed-ms，
 * 输出为 Float x/y/radius。只在调用期间固定数组；NSData 总是复制，不借用 Kotlin 指针。
 * 一次输入调用最多 65,536 个样本；它是桥接批次限制，不是文档总点数限制。
 */
@OptIn(ExperimentalForeignApi::class)
class AppleInkBuffer {
    @Throws(IllegalArgumentException::class)
    fun samples(data: NSData): SampleBatch {
        require(data.length % 32uL == 0uL && data.length <= 65_536uL * 32uL) { "Invalid input batch length" }
        val packed = DoubleArray((data.length / 8uL).toInt())
        if (packed.isNotEmpty()) packed.usePinned { memcpy(it.addressOf(0), data.bytes, data.length) }
        return SampleBatch(packed)
    }

    /** 仅用于不可变、已完成笔画的后台重建；实时输入采用 WetRibbon 增量路径。 */
    @Throws(IllegalArgumentException::class)
    fun finishedGeometry(samples: SampleBatch, width: Double, highlighter: Boolean, smoothScale: Double): NSData {
        require(width.isFinite() && width > 0 && smoothScale.isFinite() && smoothScale > 0)
        val n = samples.count
        val geometry = StrokeEngine.build(
            DoubleArray(n) { samples.x(it) }, DoubleArray(n) { samples.y(it) },
            DoubleArray(n) { samples.pressure(it) }, null, width, !highlighter,
            if (highlighter) 1.0 else 0.35, 0.0, holdEnds = true, smoothScale = smoothScale,
        )
        val output = FloatArray(n * 3)
        for (i in 0 until n) {
            output[i * 3] = geometry.cx(i).toFloat()
            output[i * 3 + 1] = geometry.cy(i).toFloat()
            output[i * 3 + 2] = geometry.hw(i).toFloat()
        }
        return if (output.isEmpty()) NSData() else output.usePinned {
            NSData.create(bytes = it.addressOf(0), length = (output.size * 4).toULong())
        }
    }
}
