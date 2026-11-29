package com.xnotes.shared.format

import com.xnotes.shared.SampleBatch
import kotlin.test.*

class NoteFormatTest {
    private val codec = NoteCodec()
    private val id = "8a5894d4-5696-40ab-bbf7-b0dd458b4265"
    private val manifest = """{"format":"xnote","version":1,"writer":67,"dpi":300,"future":{"huge":123456789012345678901234567890,"scale":1e999,"text":"中文 é"},"pages":[{"width":800,"height":1000,"pdf_page":null,"items":[{"kind":"future-shape","id":17,"payload":[true,null,"\\u1234"]}]}]}"""

    @Test fun unknownFieldsNumbersAndObjectIdentitySurviveEditing() {
        val original = codec.open(manifest, null)
        val ink = codec.strokeJSON(SampleBatch(doubleArrayOf(12.345, 20.0, 0.5555, 0.0)), 3.0, false, "default", -16718218)
        val edited = original.appendItem(0, ink)
        assertEquals(1, original.page(0).itemCount)
        assertEquals(2, edited.page(0).itemCount)
        assertEquals(original.propertyJSON("future"), edited.propertyJSON("future"))
        assertEquals(original.page(0).item(0).json, edited.page(0).item(0).json)
        assertEquals("17", edited.page(0).item(0).wireIdentity)
        assertEquals("[[12.35,20,0.556]]", edited.page(0).item(1).propertyJSON("samples"))
        assertNull(edited.documentId) // 旧格式不能在读取时偷偷换身份。
        assertEquals(1, edited.removeItem(0, 1).page(0).itemCount)
    }

    @Test fun identityAndLayerMetadataRemainExact() {
        val identity = """{"version":2,"documentId":"$id","pdfResource":"${"a".repeat(64)}","future":9}"""
        val text = manifest.replace("\"items\":[", "\"layers\":{\"active\":\"ink\",\"entries\":[{\"id\":\"default\"},{\"id\":\"ink\",\"name\":\"注释\",\"visible\":false,\"locked\":true}]},\"items\":[")
        val note = codec.open(text, identity)
        assertEquals(id, note.documentId)
        assertTrue(note.externalPDF)
        assertEquals(identity, note.identityJSON())
        assertEquals("ink", note.page(0).activeLayerId)
        assertFalse(note.page(0).layer(1).visible)
        assertTrue(note.page(0).layer(1).locked)
        val updated = note.appendItem(0, """{"kind":"future","layer":"ink","x":12}""")
        assertEquals(note.page(0).propertyJSON("layers"), updated.page(0).propertyJSON("layers"))
        assertFailsWith<NoteFormatException> { note.appendItem(0, """{"kind":"future","layer":"missing"}""") }
    }

    @Test fun invalidDataUsesDeclaredBoundaryError() {
        for (bad in listOf("{}", "[]", manifest + "x", manifest.replace("300", "01"), manifest.replace("300", "NaN"), manifest.replace("300", "-1"), manifest.replace("\"version\":1", "\"version\":1,\"version\":2"))) {
            assertFailsWith<NoteFormatException>(bad) { codec.open(bad, null) }
        }
        assertFailsWith<NoteFormatException> { codec.open(manifest, """{"version":2,"documentId":"$id","pdfResource":"invalid"}""") }
        assertFailsWith<NoteFormatException> { codec.open(manifest, null).page(-1) }
    }

    @Test fun sampleBatchOwnsItsStorageAndRejectsInvalidInput() {
        val packed = doubleArrayOf(1.0, 2.0, 0.5, 0.0)
        val batch = SampleBatch(packed)
        packed[0] = 999.0
        val returned = batch.packedCopy(); returned[0] = -1.0
        assertEquals(1.0, batch.packedCopy()[0])
        assertFailsWith<IllegalArgumentException> { SampleBatch(doubleArrayOf(1.0)) }
        assertFailsWith<IllegalArgumentException> { SampleBatch(doubleArrayOf(Double.NaN, 2.0, 0.5, 0.0)) }
        assertFailsWith<IllegalArgumentException> { SampleBatch(doubleArrayOf(1.0, 2.0, 2.0, 0.0)) }
    }

    @Test fun createdNotesAndHighlighterUseCurrentAndroidSemantics() {
        val note = codec.create(id, 800.0, 1000.0, 300.0)
        assertEquals(id, note.documentId)
        assertEquals(0, note.page(0).itemCount)
        val ink = JsonSlice.parse(codec.strokeJSON(SampleBatch(doubleArrayOf(1.0, 2.0, 0.5, 0.0)), 16.0, true, "default", -16718218)).fields()
        val config = ink.getValue("config").fields()
        assertFalse(config.getValue("pressure_enabled").boolean())
        assertEquals(1.0, config.getValue("pressure_min_factor").number())
        assertEquals(0.90, config.getValue("highlighter_alpha").number())
        assertEquals("[0,230,118,255]", config.getValue("rgba").raw)
    }

    @Test fun rawStringsAndDeepStructuresAreValidatedWithoutNumericCoercion() {
        val value = JsonSlice.parse("""{"text":"\u4e2d\u6587","large":999999999999999999999999999999999,"array":[1,true,null]}""")
        assertEquals("中文", value.fields().getValue("text").string())
        assertEquals("999999999999999999999999999999999", value.fields().getValue("large").raw)
        for (bad in listOf("[1,]", "{\"a\":1,}", "{\"a\":0,\"a\":1}", "\"\\q\"", "1e+", "[01]", "[".repeat(130) + "0" + "]".repeat(130))) {
            assertFails { JsonSlice.parse(bad) }
        }
    }
}
