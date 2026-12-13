package com.xnotes.shared

import com.xnotes.shared.format.NoteCodec
import com.xnotes.shared.session.DocumentSession
import com.xnotes.shared.session.SessionException
import kotlin.test.*

class PaperTest {
    private val id = "8a5894d4-5696-40ab-bbf7-b0dd458b4265"
    private val codec = NoteCodec()
    @Test fun axesReopenEditWithoutResurrectingMissingLines() {
        val initial = DocumentSession(codec.create(id,800.0,1000.0,300.0),"graph")
        val style = """{"kind":"stroke","tool":"pen","samples":[[0,0,1]],"config":{"base_width":3}}"""
        initial.putAxes(0,null,style,"a",150.0,250.0,100.0,20.0,0)
        val saved = initial.snapshot.document
        assertEquals(22,saved.page(0).itemCount)
        val s = DocumentSession(codec.open(saved.manifestJSON(),saved.identityJSON()),"reopen")
        val axes = s.graphAxes(0,6)
        val token = s.itemToken(0,4)
        val other = s.append(0,"""{"kind":"other","important":1234567890123456789}""")
        assertFailsWith<SessionException> { s.putAxes(0,axes,null,"a",150.0,250.0,150.0,10.0,0) }
        s.putAxes(0,axes,null,"a",180.0,280.0,150.0,10.0,s.revision)
        assertEquals(180.0,s.graphAxes(0,61).x)
        assertEquals(other,s.itemToken(0,62))
        assertEquals(token,s.itemToken(0,4))
        assertTrue(s.undo())
        assertEquals(20.0,s.graphAxes(0,0).pitch)
        assertTrue(s.redo())
        s.putAxes(0,s.graphAxes(0,1),null,"a",150.0,250.0,80.0,20.0,s.revision)
        assertEquals(other,s.itemToken(0,18))
        val path = SampleBatch(doubleArrayOf(151.0,250.0,1.0,0.0))
        assertTrue(s.cutStrokes(0,listOf(s.itemToken(0,0)),path,3.0))
        assertNull(s.snapshot.document.page(0).item(0).propertyJSON("xnotes_axes"))
        assertFailsWith<SessionException> { s.graphAxes(0,2) }
        assertTrue(s.undo())
        assertTrue(s.erase(token))
        assertFailsWith<SessionException> { s.graphAxes(0,0) }
        assertFailsWith<SessionException> { s.putAxes(0,axes,null,"a",150.0,250.0,80.0,20.0,s.revision) }
        assertEquals(18,s.snapshot.document.page(0).itemCount)
    }
    @Test fun appendInheritsRulingWithoutCopyingInk() {
        val s = DocumentSession(codec.create(id,800.0,1000.0,300.0),"paper")
        s.append(0,"""{"kind":"stroke","samples":[[15,10,1]]}""")
        s.setPaper(0,"lines",42.0,2,false)
        val index = s.appendPaperPage(0,500.0,300.0)
        val added = s.snapshot.document.page(index)
        assertEquals(0,added.itemCount)
        assertEquals(500.0,added.width)
        assertEquals(s.snapshot.document.page(0).propertyJSON("style"),added.propertyJSON("style"))
        assertTrue(s.undo()); assertEquals(1,s.snapshot.document.pageCount)
    }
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
