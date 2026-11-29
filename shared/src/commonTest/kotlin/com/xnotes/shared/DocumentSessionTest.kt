package com.xnotes.shared

import com.xnotes.shared.format.NoteCodec
import com.xnotes.shared.session.DocumentSession
import com.xnotes.shared.session.SessionException
import kotlin.test.*

class DocumentSessionTest {
    private val codec = NoteCodec()
    private fun document() = codec.create("8a5894d4-5696-40ab-bbf7-b0dd458b4265", 800.0, 1000.0, 300.0)
    private fun ink(x: Double) = codec.strokeJSON(SampleBatch(doubleArrayOf(x, 20.0, 0.5, 0.0)), 3.0, false, "default", -16777216)

    @Test fun eraserGestureIsOneUndoAndInvalidatesAllLateCorrections() {
        val session = DocumentSession(document(), "erase")
        val first = session.append(0, ink(1.0), acceptsCorrections = true)
        val second = session.append(0, ink(2.0), acceptsCorrections = true)
        val frozen = session.snapshot
        assertEquals(2, session.eraseMany(listOf(first, second, first, "missing")))
        assertEquals(3L, session.revision)
        assertEquals(2, frozen.document.page(0).itemCount)
        assertEquals(0, session.snapshot.document.page(0).itemCount)
        assertTrue(session.undo())
        assertEquals(2, session.snapshot.document.page(0).itemCount)
        assertFalse(session.correct(first, ink(5.0)))
        assertFalse(session.correct(second, ink(6.0)))
        assertTrue(session.redo())
        val revision = session.revision
        assertEquals(0, session.eraseMany(listOf(first)))
        assertEquals(revision, session.revision)
    }

    @Test fun appendPageParticipatesInHistoryAndSurvivesReopening() {
        val session = DocumentSession(document(), "pages")
        val original = session.snapshot
        assertEquals(1, session.appendBlankPage(900.0, 1200.0))
        val token = session.append(1, ink(2.0), acceptsCorrections = true)
        val saving = session.snapshot
        assertEquals(1, original.document.pageCount)
        assertTrue(session.undo()) // 笔画
        assertTrue(session.undo()) // 页面
        assertEquals(1, session.snapshot.document.pageCount)
        assertFalse(session.correct(token, ink(9.0)))
        assertTrue(session.redo()); assertTrue(session.redo())
        assertEquals(token, session.itemToken(1, 0))
        val reopened = codec.open(saving.document.manifestJSON(), saving.document.identityJSON())
        assertEquals(2, reopened.pageCount)
        assertEquals(900.0, reopened.page(1).width)
        assertEquals(1, reopened.page(1).itemCount)
        assertFailsWith<SessionException> { session.appendBlankPage(Double.NaN, 1.0) }
        assertEquals(2, session.snapshot.document.pageCount)
    }

    @Test fun saveCompletionCannotClearNewerEdits() {
        val session = DocumentSession(document(), "open-1", initiallySaved = false)
        assertTrue(session.isDirty)
        session.append(0, ink(1.0))
        val saving = session.snapshot
        session.append(0, ink(2.0))
        session.markSaved(saving)
        assertTrue(session.isDirty)
        assertEquals(1, saving.document.page(0).itemCount)
        assertEquals(2, session.snapshot.document.page(0).itemCount)
        session.markSaved(session.snapshot)
        assertFalse(session.isDirty)
        session.markSaved(saving) // Out-of-order completion cannot regress the saved marker.
        assertFalse(session.isDirty)
    }

    @Test fun correctionPreservesFrozenSaveAndDoesNotAddUndoStep() {
        val session = DocumentSession(document(), "open-1")
        val token = session.append(0, ink(1.0), acceptsCorrections = true)
        val saving = session.snapshot
        assertTrue(session.correct(token, ink(9.0)))
        assertEquals(2L, session.revision)
        assertEquals("[[1,20,0.5]]", saving.document.page(0).item(0).propertyJSON("samples"))
        assertEquals("[[9,20,0.5]]", session.snapshot.document.page(0).item(0).propertyJSON("samples"))
        session.markSaved(saving); assertTrue(session.isDirty)
        assertTrue(session.undo()); assertFalse(session.canUndo)
        assertEquals(0, session.snapshot.document.page(0).itemCount)
        assertFalse(session.correct(token, ink(10.0)))
        assertTrue(session.redo())
        assertEquals("[[9,20,0.5]]", session.snapshot.document.page(0).item(0).propertyJSON("samples"))
        assertFalse(session.correct(token, ink(11.0)))
    }

    @Test fun correctionFlowsThroughLaterHistoryWithoutChangingWireIdentity() {
        val session = DocumentSession(document(), "open-1")
        val first = session.append(0, ink(1.0), acceptsCorrections = true)
        session.append(0, ink(2.0))
        assertTrue(session.correct(first, ink(7.0)))
        session.undo()
        assertEquals("[[7,20,0.5]]", session.snapshot.document.page(0).item(0).propertyJSON("samples"))
        session.redo()
        assertEquals(2, session.snapshot.document.page(0).itemCount)
        assertEquals(first, session.itemToken(0, 0))
        assertFailsWith<SessionException> { session.correct(first, """{"kind":"stroke","id":999,"samples":[]}""") }
        assertFailsWith<SessionException> { session.correct(first, ink(7.0).replace("\"base_width\":3", "\"base_width\":9")) }
        assertEquals(5L, session.revision)
    }

    @Test fun deletionUndoAndCloseRejectLateCallbacks() {
        val session = DocumentSession(document(), "open-1")
        val token = session.append(0, ink(1.0), acceptsCorrections = true)
        assertTrue(session.erase(token)); assertFalse(session.correct(token, ink(3.0)))
        session.undo()
        assertEquals(1, session.snapshot.document.page(0).itemCount)
        assertFalse(session.correct(token, ink(4.0)))
        session.close()
        assertFalse(session.correct(token, ink(5.0)))
        assertFalse(session.canUndo)
        assertFailsWith<SessionException> { session.append(0, ink(6.0)) }
    }

    @Test fun invalidCommandsAndForeignSaveLeaveSessionIntact() {
        val session = DocumentSession(document(), "open-1")
        assertFailsWith<SessionException> { session.append(9, ink(1.0)) }
        assertFailsWith<SessionException> { session.markSaved(DocumentSession(document(), "open-2").snapshot) }
        assertEquals(0L, session.revision)
        assertFalse(session.isDirty); assertFalse(session.canUndo)
        assertFalse(session.erase("missing"))
    }

    @Test fun newEditDropsRedoAndHistoryHasAnExplicitBound() {
        val session = DocumentSession(document(), "open-1", historyLimit = 2)
        repeat(3) { session.append(0, ink(it.toDouble())) }
        assertTrue(session.undo()); assertTrue(session.undo()); assertFalse(session.undo())
        assertEquals(1, session.snapshot.document.page(0).itemCount)
        session.append(0, ink(9.0))
        assertFalse(session.canRedo)
    }
}
