package com.xnotes.shared

import com.xnotes.shared.format.NoteCodec
import com.xnotes.shared.session.DocumentSession
import com.xnotes.shared.session.SessionException
import kotlin.test.*

class CanvasLayersTest {
    private val codec = NoteCodec()
    private val id = "8a5894d4-5696-40ab-bbf7-b0dd458b4265"
    private fun ink(layer: String = "default") = codec.strokeJSON(
        SampleBatch(doubleArrayOf(-100000.0, 200000.0, 0.5, 0.0, -99980.0, 200010.0, 0.7, 20.0)), 3.0, false, layer, -16777216)

    @Test fun canvasUsesRootItemsAndPreservesUnknownPayloadThroughTwoRounds() {
        val original = codec.createCanvas(id, 300.0)
        val raw = original.manifestJSON().replace("\"items\":[]", "\"future\":{\"precise\":12345678901234567890},\"items\":[]")
        val session = DocumentSession(codec.open(raw, original.identityJSON()), "canvas")
        session.append(0, ink())
        var saved = session.snapshot.document
        repeat(2) {
            val reopened = codec.open(saved.manifestJSON(), saved.identityJSON())
            assertEquals("xcanvas", reopened.format)
            assertNull(reopened.propertyJSON("pages"))
            assertNull(reopened.propertyJSON("width"))
            assertEquals("{\"precise\":12345678901234567890}", reopened.propertyJSON("future"))
            assertEquals(1, reopened.page(0).itemCount)
            assertTrue(reopened.page(0).item(0).json.contains("-100000"))
            saved = reopened
        }
        assertFailsWith<SessionException> { session.appendBlankPage(10.0, 10.0) }
    }
    @Test fun layerDeletionUndoAndLateCorrectionCannotReviveRemovedStroke() {
        val session = DocumentSession(codec.create(id, 100.0, 200.0, 300.0), "layers")
        session.addLayer(0, "top", "上层")
        val token = session.append(0, ink("top"), acceptsCorrections = true)
        val frozen = session.snapshot
        session.deleteLayer(0, "top")
        assertEquals(0, session.snapshot.document.page(0).itemCount)
        assertEquals(2, frozen.document.page(0).layerCount)
        assertTrue(session.undo())
        assertEquals(token, session.itemToken(0, 0))
        assertFalse(session.correct(token, ink("top")))
        assertEquals("top", session.snapshot.document.page(0).item(0).layerId)
    }
    @Test fun selectionDoesNotAddUndoAndMoveRetainsTokenAndFrozenMembership() {
        val session = DocumentSession(codec.createCanvas(id, 300.0), "move")
        val token = session.append(0, ink(), acceptsCorrections = true)
        session.addLayer(0, "top", "Top")
        val frozen = session.snapshot
        session.selectLayer(0, "default")
        session.moveToLayer(0, listOf(token), "top")
        assertEquals(token, session.itemToken(0, 0))
        assertEquals("default", frozen.document.page(0).item(0).layerId)
        assertEquals("top", session.snapshot.document.page(0).item(0).layerId)
        assertFalse(session.correct(token, ink()))
        assertTrue(session.undo())
        assertEquals("default", session.snapshot.document.page(0).item(0).layerId)
        assertTrue(session.undo()) // 选层没有额外撤销项，直接撤销新建层。
        assertEquals(1, session.snapshot.document.page(0).layerCount)
    }
    @Test fun layerOrderVisibilityLocksSurviveReopenAndRejectInvalidChanges() {
        val session = DocumentSession(codec.createCanvas(id, 300.0), "order")
        val token = session.append(0, ink())
        session.addLayer(0, "top", "上层")
        session.reorderLayer(0, "top", 0)
        session.updateLayer(0, "top", "中文名称", false, true)
        val saved = session.snapshot.document
        val page = codec.open(saved.manifestJSON(), saved.identityJSON()).page(0)
        assertEquals("top", page.layer(0).id)
        assertEquals("中文名称", page.layer(0).name)
        assertFalse(page.layer(0).visible); assertTrue(page.layer(0).locked)
        val revision = session.revision
        assertFailsWith<SessionException> { session.moveToLayer(0, listOf(token), "top") }
        assertFailsWith<SessionException> { session.selectLayer(0, "missing") }
        assertEquals(revision, session.revision)
    }
}
