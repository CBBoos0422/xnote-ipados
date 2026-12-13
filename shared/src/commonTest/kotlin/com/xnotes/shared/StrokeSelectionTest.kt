package com.xnotes.shared

import com.xnotes.shared.format.NoteCodec
import com.xnotes.shared.session.DocumentSession
import com.xnotes.shared.session.SessionException
import kotlin.test.*

class StrokeSelectionTest {
    private val codec = NoteCodec()
    @Test fun clipboardAndRestyleKeepOriginalAndUndoHistory() {
        val s = session()
        val id = s.append(0, ink(), true)
        val copied = s.selectionCopy(0,listOf(id))
        s.restyle(0,listOf(id),-65536,7.0,true)
        assertTrue(s.snapshot.document.page(0).item(0).json.contains("[255,0,0,255]"))
        assertFalse(s.correct(id,ink()))
        s.pasteStrokes(0,copied,30.0,10.0)
        val duplicate = s.snapshot.document.page(0).item(1)
        assertNull(duplicate.wireIdentity)
        assertTrue(duplicate.json.contains("[22,44,66,255]"))
        assertTrue(duplicate.json.contains("[40.0,30.0,0.5]"))
        assertTrue(s.undo()); assertTrue(s.undo())
        assertEquals(ink(),s.snapshot.document.page(0).item(0).json)
    }
    private fun session() = DocumentSession(codec.createCanvas("8a5894d4-5696-40ab-bbf7-b0dd458b4265", 300.0), "selection")
    private fun ink() = """{"kind":"stroke","id":91,"future":{"raw":12345678901234567890},"config":{"rgba":[22,44,66,255],"base_width":12},"tool":"pen","samples":[[10,20,0.5],[30,40,0.8]]}"""
    @Test fun groupMoveKeepsIdentityStyleSnapshotAndSingleUndo() {
        val session = session()
        val a = session.append(0, ink(), true); val b = session.append(0, ink())
        val saved = session.snapshot
        session.translateStrokes(listOf(a, b), -1000.0, 2000.0)
        val moved = session.snapshot.document.page(0).item(0)
        assertEquals("[[-990.0,2020.0,0.5],[-970.0,2040.0,0.8]]", moved.propertyJSON("samples"))
        assertEquals("91", moved.wireIdentity)
        assertEquals("{\"raw\":12345678901234567890}", moved.propertyJSON("future"))
        assertEquals("[[10,20,0.5],[30,40,0.8]]", saved.document.page(0).item(0).propertyJSON("samples"))
        assertFalse(session.correct(a, ink()))
        assertTrue(session.undo())
        assertEquals(ink(), session.snapshot.document.page(0).item(0).json)
        assertEquals(ink(), session.snapshot.document.page(0).item(1).json)
        assertTrue(session.redo()); assertEquals(a, session.itemToken(0, 0))
    }
    @Test fun invalidGroupMoveIsAtomicAndLockedContentIsPreserved() {
        val session = session(); val a = session.append(0, ink())
        val b = session.append(0, ink().replace("\"kind\":", "\"locked\":true,\"kind\":"))
        val before = session.snapshot
        assertFailsWith<SessionException> { session.translateStrokes(listOf(a, b), 10.0, 0.0) }
        assertEquals(before.revision, session.revision)
        assertEquals(before.document.manifestJSON(), session.snapshot.document.manifestJSON())
        assertFailsWith<SessionException> { session.translateStrokes(listOf(a), Double.NaN, 0.0) }
    }
}
