package com.xnotes.shared

import com.xnotes.shared.format.NoteCodec
import com.xnotes.shared.session.DocumentSession
import kotlin.test.*

class PartialEraserTest {
    private val codec = NoteCodec()
    @Test fun compositeDiagramIsAtomicAndDoesNotDuplicateIdentities() {
        val s = DocumentSession(codec.createCanvas("8a5894d4-5696-40ab-bbf7-b0dd458b4265",300.0),"axes")
        val line = ink.replace("\"id\":47,", "")
        s.appendDrawing(0, listOf(line,line,line))
        assertEquals(3, s.snapshot.document.page(0).itemCount)
        assertTrue(s.undo()); assertEquals(0, s.snapshot.document.page(0).itemCount)
        assertTrue(s.redo())
        assertFailsWith<com.xnotes.shared.session.SessionException> { s.appendDrawing(0, listOf(line,ink)) }
        assertEquals(3, s.snapshot.document.page(0).itemCount)
    }
    private val ink = """{"kind":"stroke","tool":"pen","id":47,"config":{"base_width":4},"samples":[[0,0,0.2],[100,0,0.8]],"future":1234567890123456789}"""
    @Test fun cutBetweenSparseSamplesPreservesStyleAndHistory() {
        val doc = codec.create("8a5894d4-5696-40ab-bbf7-b0dd458b4265", 800.0, 1000.0, 300.0)
        val s = DocumentSession(doc, "cut")
        val token = s.append(0, ink, true)
        val path = SampleBatch(doubleArrayOf(50.0,-20.0,1.0,0.0,50.0,20.0,1.0,1.0))
        assertTrue(s.cutStrokes(0, listOf(token), path, 5.0))
        val cut = s.snapshot.document
        val page = codec.open(cut.manifestJSON(), cut.identityJSON()).page(0)
        assertEquals(2, page.itemCount)
        assertEquals("47", page.item(0).wireIdentity)
        assertNull(page.item(1).wireIdentity)
        assertEquals("1234567890123456789", page.item(1).propertyJSON("future"))
        assertEquals(45.0, page.item(0).payload.fields().getValue("samples").elements().last().elements()[0].number(), 1e-8)
        assertEquals(55.0, page.item(1).payload.fields().getValue("samples").elements().first().elements()[0].number(), 1e-8)
        assertFalse(s.correct(token, ink))
        assertNotEquals(s.itemToken(0,0), s.itemToken(0,1))
        assertTrue(s.undo()); assertEquals(ink, s.snapshot.document.page(0).item(0).json)
        assertTrue(s.redo()); assertEquals(cut.manifestJSON(), s.snapshot.document.manifestJSON())
    }
}
