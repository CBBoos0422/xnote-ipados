package com.xnotes.shared

import com.xnotes.shared.stroke.StrokeEngine
import com.xnotes.shared.stroke.WetRibbon
import com.xnotes.shared.stroke.InkBrush
import com.xnotes.shared.format.NoteItem
import com.xnotes.shared.format.NoteFormatException
import com.xnotes.shared.format.boundary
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
    /** 档案读取不受实时输入批次大小限制；从核心 JSON 顺序读取，避免 Swift 逐点桥接。 */
    @Throws(NoteFormatException::class)
    fun documentSamples(item: NoteItem): SampleBatch = boundary {
        require(item.kind == "stroke")
        val values = item.payload.fields().getValue("samples")
        var count = 0
        values.visitArray { require(count < Int.MAX_VALUE / 4); count += 1 }
        val packed = DoubleArray(count * 4)
        var index = 0
        values.visitArray { sample ->
            val fields = sample.elements()
            require(fields.size in 3..4) { "Unsupported sample layout" }
            packed[index++] = fields[0].number(); packed[index++] = fields[1].number()
            packed[index++] = fields[2].number(); packed[index++] = if (fields.size == 4) fields[3].number() else 0.0
        }
        SampleBatch(packed)
    }
    @Throws(IllegalArgumentException::class)
    fun samples(data: NSData): SampleBatch {
        require(data.length % 32uL == 0uL && data.length <= 65_536uL * 32uL) { "Invalid input batch length" }
        val packed = DoubleArray((data.length / 8uL).toInt())
        if (packed.isNotEmpty()) packed.usePinned { memcpy(it.addressOf(0), data.bytes, data.length) }
        return SampleBatch(packed)
    }

    /** 修正后重置实时几何时按整批复制，不让 Swift 逐点读取 Kotlin 对象。 */
    fun packed(samples: SampleBatch): NSData {
        val output = DoubleArray(samples.count * 4)
        for (i in 0 until samples.count) {
            output[i * 4] = samples.x(i); output[i * 4 + 1] = samples.y(i)
            output[i * 4 + 2] = samples.pressure(i); output[i * 4 + 3] = samples.time(i)
        }
        return if (output.isEmpty()) NSData() else output.usePinned {
            NSData.create(bytes = it.addressOf(0), length = (output.size * 8).toULong())
        }
    }

    @Throws(IllegalArgumentException::class)
    fun suffix(samples: SampleBatch, start: Int): SampleBatch {
        require(start in 0..samples.count)
        val output = DoubleArray((samples.count - start) * 4)
        for (i in start until samples.count) {
            val j = (i - start) * 4
            output[j] = samples.x(i); output[j+1] = samples.y(i)
            output[j+2] = samples.pressure(i); output[j+3] = samples.time(i)
        }
        return SampleBatch(output)
    }

    /** 仅用于不可变、已完成笔画的后台重建；实时输入采用 WetRibbon 增量路径。 */
    @Throws(IllegalArgumentException::class)
    fun finishedGeometry(samples: SampleBatch, width: Double, highlighter: Boolean, smoothScale: Double): NSData =
        configuredGeometry(samples, width, !highlighter, if (highlighter) 1.0 else 0.35, 0.0, false, smoothScale, true, true)

    @Throws(IllegalArgumentException::class)
    fun configuredGeometry(samples: SampleBatch, width: Double, pressureEnabled: Boolean, minimumFactor: Double,
                           directionStrength: Double, straight: Boolean, smoothScale: Double, holdEnds: Boolean, finished: Boolean,
                           speedStrength: Double = 0.0, speedScale: Double = 1.0,
                           taperEnabled: Boolean = false, taperMinimum: Double = 0.0): NSData {
        require(speedScale.isFinite() && speedScale > 0 && speedStrength in 0.0..1.0 && taperMinimum in 0.0..1.0)
        require(width.isFinite() && width > 0 && smoothScale.isFinite() && smoothScale > 0)
        require(minimumFactor.isFinite() && minimumFactor in 0.0..1.0 && directionStrength.isFinite() && directionStrength >= 0)
        val n = samples.count
        val geometry = StrokeEngine.build(
            DoubleArray(n) { samples.x(it) }, DoubleArray(n) { samples.y(it) },
            DoubleArray(n) { samples.pressure(it) }, if (speedStrength > 0) DoubleArray(n) { samples.time(it) } else null, width, pressureEnabled,
            minimumFactor, directionStrength, speedStrength, taperEnabled, taperMinimum, speedScale,
            smooth = !straight, holdEnds = holdEnds, finished = finished, smoothScale = smoothScale,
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

/** 一个串行绘制工作队列拥有一条实时笔画；不与 UI 主线程共享此可变实例。 */
@OptIn(ExperimentalForeignApi::class)
class AppleLiveInk @Throws(IllegalArgumentException::class) constructor(width: Double, private val brush: InkBrush, private val smoothScale: Double) {
    private val ribbon: WetRibbon
    private var elapsed = 0.0
    init {
        require(width.isFinite() && width > 0 && smoothScale.isFinite() && smoothScale > 0)
        ribbon = WetRibbon(width, brush.pressureEnabled, brush.minimumFactor, brush.directionStrength, brush.speedStrength, brush.speedScale, true, brush.holdEnds, smoothScale)
    }
    @Throws(IllegalArgumentException::class)
    fun append(data: NSData) {
        val batch = AppleInkBuffer().samples(data)
        var last = elapsed
        for (i in 0 until batch.count) { require(batch.time(i) >= last); last = batch.time(i) }
        for (i in 0 until batch.count) ribbon.append(batch.x(i), batch.y(i), batch.pressure(i), batch.time(i))
        elapsed = last
    }
    /** 每帧至多调用一次；一次复制整条显示快照，不逐点跨语言。后续优化可只上传未稳定尾部。 */
    fun geometry(): NSData {
        val output = FloatArray(ribbon.pointCount * 3)
        val taper = if (brush.taperEnabled) {
            val arc = DoubleArray(ribbon.pointCount)
            for (i in 1 until arc.size) arc[i] = arc[i-1] + kotlin.math.hypot(ribbon.cx(i)-ribbon.cx(i-1), ribbon.cy(i)-ribbon.cy(i-1))
            StrokeEngine.taperFactors(arc, brush.taperMinimum, smoothScale)
        } else null
        for (i in 0 until ribbon.pointCount) {
            output[i * 3] = ribbon.cx(i).toFloat(); output[i * 3 + 1] = ribbon.cy(i).toFloat()
            output[i * 3 + 2] = (ribbon.hw(i) * (taper?.get(i) ?: 1.0)).toFloat()
        }
        return if (output.isEmpty()) NSData() else output.usePinned {
            NSData.create(bytes = it.addressOf(0), length = (output.size * 4).toULong())
        }
    }
}
