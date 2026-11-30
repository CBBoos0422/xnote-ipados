package com.xnotes.shared

import com.xnotes.shared.format.NoteCodec
import com.xnotes.shared.session.DocumentSession
import com.xnotes.shared.session.SessionException
import kotlin.test.*

class PageTransformTest {
    private val codec = NoteCodec()
    private val id = "8a5894d4-5696-40ab-bbf7-b0dd458b4265"
    private fun ink() = codec.strokeJSON(SampleBatch(doubleArrayOf(10.0, 0.0, 0.5, 0.0, 20.0, 0.0, 0.7, 1.0)), 4.0, false, "default", -16777216)
    @Test fun pageReorderRetainsPdfMappingTokensAndFrozenSnapshots() {
        val session = DocumentSession(codec.createPDF(id, "a".repeat(64), doubleArrayOf(100.0, 200.0, 300.0, 400.0), 72.0), "pdf")
        val token = session.append(0, ink(), true); val frozen = session.snapshot
        session.reorderPage(0, 1)
        assertEquals(0, session.snapshot.document.page(1).pdfPage)
        assertEquals(token, session.itemToken(1, 0))
        assertEquals(0, frozen.document.page(0).pdfPage)
        assertTrue(session.correct(token, ink()))
        session.removePage(1)
        assertFalse(session.correct(token, ink()))
        session.undo()
        assertEquals(token, session.itemToken(1, 0))
        assertFalse(session.correct(token, ink()))
        val saved = session.snapshot.document
        assertEquals(0, codec.open(saved.manifestJSON(), saved.identityJSON()).page(1).pdfPage)
    }
    @Test fun finalPageAndUnknownCrossPageReferencesAreRejected() {
        val note = codec.create(id, 100.0, 100.0, 300.0)
        assertFailsWith<SessionException> { DocumentSession(note, "single").removePage(0) }
        val unknown = codec.open(note.manifestJSON().replace("\"bookmarks\":[]", "\"bookmarks\":[1]"), note.identityJSON())
        assertFalse(unknown.canRestructurePages)
        assertFailsWith<SessionException> { DocumentSession(unknown.appendBlankPage(100.0, 100.0), "refs").reorderPage(0, 1) }
    }
    @Test fun rotationAndScalePreservePressureLayerAndSingleUndo() {
        val session = DocumentSession(codec.createCanvas(id, 300.0), "transform")
        val token = session.append(0, ink(), true); val frozen = session.snapshot
        assertFailsWith<SessionException> { session.correct(token, ink().replace("\"base_width\":4", "\"base_width\":8")) }
        assertEquals(frozen.revision, session.revision)
        session.transformStrokes(listOf(token), 0.0, 0.0, 2.0, kotlin.math.PI / 2)
        val item = session.snapshot.document.page(0).item(0)
        assertTrue(item.propertyJSON("config")!!.contains("\"base_width\":8.0"))
        assertTrue(item.propertyJSON("samples")!!.contains(",20.0,0.5"))
        assertEquals("default", item.layerId)
        assertFalse(session.correct(token, ink()))
        session.undo()
        assertEquals(frozen.document.manifestJSON(), session.snapshot.document.manifestJSON())
        val revision = session.revision
        assertFailsWith<SessionException> { session.transformStrokes(listOf(token), 0.0, 0.0, Double.NaN, 0.0) }
        assertEquals(revision, session.revision)
    }
}
