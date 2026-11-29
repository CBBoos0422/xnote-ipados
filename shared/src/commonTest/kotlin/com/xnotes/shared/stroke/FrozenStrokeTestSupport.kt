package com.xnotes.shared.stroke

// 保留冻结 Android 测试的参数顺序和容差，让同一组向量同时运行于 JVM/Native。
// 这些适配器仅属于测试源码，不引入 Android/JUnit 生产依赖。
internal fun assertTrue(value: Boolean) = kotlin.test.assertTrue(value)
internal fun assertTrue(message: String, value: Boolean) = kotlin.test.assertTrue(value, message)
internal fun assertFalse(value: Boolean) = kotlin.test.assertFalse(value)
internal fun assertSame(expected: Any?, actual: Any?) = kotlin.test.assertSame(expected, actual)
internal fun <T> assertEquals(expected: T, actual: T) = kotlin.test.assertEquals(expected, actual)
internal fun <T> assertEquals(message: String, expected: T, actual: T) = kotlin.test.assertEquals(expected, actual, message)
internal fun assertEquals(expected: Double, actual: Double, delta: Double) = kotlin.test.assertEquals(expected, actual, delta)
internal fun assertEquals(expected: Float, actual: Float, delta: Float) = kotlin.test.assertEquals(expected, actual, delta)
internal fun assertEquals(message: String, expected: Float, actual: Float, delta: Float) = kotlin.test.assertEquals(expected, actual, delta, message)
internal fun assertEquals(message: String, expected: Double, actual: Double, delta: Double) = kotlin.test.assertEquals(expected, actual, delta, message)
internal fun assertArrayEquals(expected: FloatArray, actual: FloatArray, delta: Float) {
    kotlin.test.assertEquals(expected.size, actual.size)
    expected.indices.forEach { kotlin.test.assertEquals(expected[it], actual[it], delta, "index $it") }
}

// WetRibbon 原测试只使用这些数值字段，固定自冻结 ToolDefaults；不复制平台工具/UI 模型。
internal enum class InkTestTool { PEN, DASHED, CALLIGRAPHY, SPEED, HIGHLIGHTER }
internal data class InkTestConfig(
    val baseWidth: Double = 3.0,
    val pressureEnabled: Boolean = true,
    val pressureMinFactor: Double = 0.35,
    val directionStrength: Double = 0.0,
    val speedStrength: Double = 0.0,
    val taperEnabled: Boolean = false,
    val taperMinFactor: Double = 0.0,
)
internal object InkTestDefaults {
    fun configFor(tool: InkTestTool): InkTestConfig = when (tool) {
        InkTestTool.PEN -> InkTestConfig()
        InkTestTool.DASHED -> InkTestConfig(pressureEnabled = false, pressureMinFactor = 1.0)
        InkTestTool.CALLIGRAPHY -> InkTestConfig(baseWidth = 6.0, pressureMinFactor = 0.40, directionStrength = 0.60)
        InkTestTool.SPEED -> InkTestConfig(baseWidth = 4.0, speedStrength = 0.8)
        InkTestTool.HIGHLIGHTER -> InkTestConfig(baseWidth = 16.0, pressureEnabled = false, pressureMinFactor = 1.0)
    }
}
