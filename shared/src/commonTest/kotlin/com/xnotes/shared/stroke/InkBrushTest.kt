package com.xnotes.shared.stroke

import com.xnotes.shared.SampleBatch
import com.xnotes.shared.format.NoteCodec
import com.xnotes.shared.session.DocumentSession
import com.xnotes.shared.session.SessionException
import kotlin.test.*

class InkBrushTest {
    private val codec = NoteCodec()
    private val samples = SampleBatch(doubleArrayOf(10.0, 10.0, 0.2, 0.0, 40.0, 20.0, 0.8, 20.0))
    private fun ink(kind: String, alpha: Double = 0.9, points: SampleBatch = samples) = codec.styledStrokeJSONAtScale(points, 6.0, InkBrush(kind, alpha), "default", -16777216, 0.5)

    @Test fun defaultsKeepExistingFormatAndUniformPreservesRawPressure() {
        for (marker in listOf(false, true)) assertEquals(
            codec.strokeJSONAtScale(samples, 6.0, marker, "default", -16777216, 0.5),
            ink(if (marker) "highlighter" else "pressure"))
        val document = codec.create("8a5894d4-5696-40ab-bbf7-b0dd458b4265", 800.0, 1000.0, 300.0)
        val uniform = document.appendItem(0, ink("uniform")).page(0).item(0)
        assertEquals("[[10,10,0.2],[40,20,0.8]]", uniform.propertyJSON("samples"))
        assertTrue(uniform.propertyJSON("config")!!.contains("\"pressure_enabled\":false"))
    }

    @Test fun stylesSurviveCorrectionsUndoRedoAndReopeningWithoutMutatingFrozenSave() {
        for (kind in listOf("pressure", "uniform", "calligraphy", "highlighter", "gel", "brush", "speed", "taper", "dashed", "pencil")) {
            val document = codec.create("8a5894d4-5696-40ab-bbf7-b0dd458b4265", 800.0, 1000.0, 300.0)
            val session = DocumentSession(document, kind)
            val token = session.append(0, ink(kind, 0.25), true)
            val saved = session.snapshot
            if (kind == "highlighter") assertFailsWith<SessionException> { session.correct(token, ink(kind, 0.75)) }
            val corrected = ink(kind, 0.25, SampleBatch(doubleArrayOf(12.0, 10.0, 0.9, 0.0, 40.0, 20.0, 0.8, 20.0)))
            assertTrue(session.correct(token, corrected))
            assertEquals(ink(kind, 0.25), saved.document.page(0).item(0).json)
            assertTrue(session.undo()); assertFalse(session.canUndo)
            assertFalse(session.correct(token, ink(kind)))
            assertTrue(session.redo())
            val reopened = codec.open(session.snapshot.document.manifestJSON(), document.identityJSON())
            assertEquals(corrected, reopened.page(0).item(0).json)
        }
    }

    @Test fun speedTimeAndDashesAreIndependentOfStabilization() {
        val brush = InkBrush("speed", 1.0).atZoom(2.5)
        val timed = codec.styledStrokeJSONAtScale(samples, 3.0, brush, "default", -1, 0.5)
        assertTrue(timed.contains("\"speed_scale\":2.5"))
        assertTrue(timed.contains("[40,20,0.8,20]"))
        assertTrue(ink("dashed").contains("\"dash_length\":24"))
        assertTrue(ink("taper").contains("\"taper_enabled\":true"))
        assertFailsWith<IllegalArgumentException> { brush.atZoom(0.0) }
    }

    @Test fun uniformIsConstantAndCalligraphyRespondsToDirection() {
        fun geometry(kind: String, vertical: Boolean): StrokeGeometry {
            val brush = InkBrush(kind, 0.9)
            return StrokeEngine.build(DoubleArray(41) { if (vertical) 0.0 else it * 3.0 },
                DoubleArray(41) { if (vertical) it * 3.0 else 0.0 }, DoubleArray(41) { it / 40.0 }, null,
                6.0, brush.pressureEnabled, brush.minimumFactor, brush.directionStrength, holdEnds = brush.holdEnds)
        }
        val uniform = geometry("uniform", false)
        for (i in 0..40) assertEquals(3.0, uniform.hw(i), 0.00001)
        assertTrue(geometry("calligraphy", true).hw(20) > geometry("calligraphy", false).hw(20))
        assertTrue(geometry("pressure", false).hw(35) > geometry("pressure", false).hw(5))
    }

    @Test fun calligraphySelectionTransformRetainsStyleAndUndo() {
        val session = DocumentSession(codec.createCanvas("8a5894d4-5696-40ab-bbf7-b0dd458b4265", 300.0), "calligraphy-selection")
        val token = session.append(0, ink("calligraphy"), true)
        val before = session.snapshot
        session.transformStrokes(listOf(token), 0.0, 0.0, 1.25, kotlin.math.PI / 2)
        val item = session.snapshot.document.page(0).item(0)
        assertEquals("\"calligraphy\"", item.propertyJSON("tool"))
        assertTrue(item.propertyJSON("config")!!.contains("\"base_width\":7.5"))
        assertTrue(item.propertyJSON("config")!!.contains("\"direction_strength\":0.6"))
        assertNotEquals(before.document.page(0).item(0).propertyJSON("samples"), item.propertyJSON("samples"))
        assertFalse(session.correct(token, ink("calligraphy")))
        assertTrue(session.undo())
        assertEquals(before.document.manifestJSON(), session.snapshot.document.manifestJSON())
        assertTrue(session.redo())
        assertEquals(item.json, codec.open(session.snapshot.document.manifestJSON(), before.document.identityJSON()).page(0).item(0).json)
    }

    @Test fun invalidStylesAndOpacityAreRejectedAtTheBoundary() {
        assertFailsWith<IllegalArgumentException> { InkBrush("unknown", 0.9) }
        for (alpha in listOf(Double.NaN, Double.POSITIVE_INFINITY, 0.0, 1.1)) {
            assertFailsWith<IllegalArgumentException> { InkBrush("highlighter", alpha) }
        }
    }
}
