package com.xnotes.shared

import com.xnotes.shared.format.NoteCodec
import com.xnotes.shared.session.DocumentSession
import com.xnotes.shared.session.SessionException
import kotlin.test.*

class PaperTest {
    private val id = "8a5894d4-5696-40ab-bbf7-b0dd458b4265"
    private val codec = NoteCodec()
    @Test fun editableFormulaSurvivesSaveAndUndo() {
        val s = DocumentSession(codec.create(id,800.0,1000.0,300.0),"formula")
        s.putFormula(0,null,"x^2",10.0,20.0,200.0,18.0,-16777216)
        val token = s.itemToken(0,0)
        val before = s.snapshot.document
        s.putFormula(0,token,"\\frac{1}{2}",20.0,30.0,300.0,24.0,-1)
        val saved = s.snapshot.document
        val loaded = codec.open(saved.manifestJSON(),saved.identityJSON())
        assertEquals("\"\\\\frac{1}{2}\"",loaded.page(0).item(0).propertyJSON("text"))
        assertEquals(token,s.itemToken(0,0))
        assertTrue(s.undo()); assertEquals(before.manifestJSON(),s.snapshot.document.manifestJSON())
        assertFailsWith<SessionException> { s.putFormula(0,"stale","x",0.0,0.0,1.0,16.0,-1) }
    }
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
