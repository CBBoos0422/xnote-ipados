package com.xnotes.shared

import com.xnotes.shared.format.NoteCodec
import com.xnotes.shared.session.DocumentSession
import com.xnotes.shared.session.SessionException
import kotlin.test.*

class PaperTest {
    private val id = "8a5894d4-5696-40ab-bbf7-b0dd458b4265"
    private val codec = NoteCodec()
    @Test fun paperSurvivesReloadAndIsOneEdit() {
        val note = codec.create(id,800.0,1000.0,300.0).appendBlankPage(800.0,1000.0)
        val s = DocumentSession(note,"paper")
        val token = s.append(0, """{"kind":"future","raw":1234567890123456789}""")
        val saved = s.snapshot.document
        s.setPaper(0,"grid",50.0,1,true)
        val changed = s.snapshot.document
        val reopened = codec.open(changed.manifestJSON(),changed.identityJSON())
        assertEquals(reopened.page(0).propertyJSON("style"),reopened.page(1).propertyJSON("style"))
        assertEquals(saved.page(0).item(0).json,reopened.page(0).item(0).json)
        assertTrue(s.undo()); assertEquals(saved.manifestJSON(),s.snapshot.document.manifestJSON())
        assertEquals(token,s.itemToken(0,0))
        assertFailsWith<SessionException> { s.setPaper(0,"grid",Double.NaN,1,true) }
    }
    @Test fun canvasWritesRootBackgroundOnly() {
        val s = DocumentSession(codec.createCanvas(id,300.0),"canvas")
        s.setPaper(0,"dots",60.0,0,false)
        val d = s.snapshot.document
        val reread = codec.open(d.manifestJSON(),d.identityJSON())
        assertTrue(reread.propertyJSON("background")!!.contains("dots"))
        assertNull(reread.propertyJSON("pages"))
    }
}
