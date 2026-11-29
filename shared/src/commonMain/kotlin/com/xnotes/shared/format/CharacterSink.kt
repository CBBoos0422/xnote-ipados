package com.xnotes.shared.format

/** 编码输出边界，可由平台流适配；不要求领域对象携带文件句柄。 */
internal interface CharacterSink {
    fun write(value: String)
    fun write(value: Int)
    fun write(value: CharArray, offset: Int, count: Int)
}
internal class StringSink : CharacterSink {
    private val buffer = StringBuilder()
    override fun write(value: String) { buffer.append(value) }
    override fun write(value: Int) { buffer.append(value.toChar()) }
    override fun write(value: CharArray, offset: Int, count: Int) { buffer.appendRange(value, offset, offset + count) }
    override fun toString(): String = buffer.toString()
}
internal fun roundLikeJava(value: Double): Long {
    if (value.isNaN()) return 0L
    val floor = kotlin.math.floor(value)
    return (if (value - floor >= 0.5) floor + 1.0 else floor).toLong()
}
