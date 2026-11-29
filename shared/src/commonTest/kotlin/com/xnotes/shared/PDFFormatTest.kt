package com.xnotes.shared.format

import kotlin.test.*

class PDFFormatTest {
    private val codec = NoteCodec()
    private val id = "8a5894d4-5696-40ab-bbf7-b0dd458b4265"
    private val resource = "a".repeat(64)

    @Test fun pdfDimensionsBecomeNoteUnitsAndRetainPageIndices() {
        val sizes = doubleArrayOf(200.0, 300.0, 300.0, 200.0)
        val note = codec.createPDF(id, resource, sizes, 300.0)
        sizes[0] = -1.0
        assertEquals(2, note.pageCount)
        assertEquals(200.0 * 300.0 / 72.0, note.page(0).width, 1e-9)
        assertEquals(1250.0, note.page(0).height)
        assertEquals(1250.0, note.page(1).width)
        assertEquals(0, note.page(0).pdfPage)
        assertEquals(1, note.page(1).pdfPage)
        assertEquals(resource, note.pdfResourceId)
        assertTrue(note.externalPDF)
        assertEquals("true", note.propertyJSON("has_pdf"))
    }

    @Test fun storageConversionPreservesEditsIdentityAndUnknownPayloads() {
        val fresh = codec.createPDF(id, resource, doubleArrayOf(200.0, 300.0), 300.0)
        val identity = fresh.identityJSON()!!.dropLast(1) + """, "future": {"huge":123456789012345678901234567890,"scale":1e999}}"""
        val original = codec.open(fresh.manifestJSON(), identity)
        val edited = original.appendItem(0, """{"kind":"future","id":12,"payload":{"ratio":1e999}}""").appendBlankPage(800.0, 1000.0)
        val portable = edited.withPDFStorage(resource, false)
        val referenced = portable.withPDFStorage(resource, true)
        assertFalse(portable.externalPDF)
        assertTrue(referenced.externalPDF)
        for (value in listOf(portable, referenced)) {
            assertEquals(id, value.documentId)
            assertEquals(resource, value.pdfResourceId)
            assertEquals(edited.manifestJSON(), value.manifestJSON())
            assertEquals(JsonSlice.parse(identity).fields().getValue("future").raw,
                JsonSlice.parse(value.identityJSON()!!).fields().getValue("future").raw)
        }
        assertEquals(0, original.page(0).itemCount)
        assertEquals(1, referenced.page(0).itemCount)
        assertNull(referenced.page(1).pdfPage)
    }

    @Test fun legacyPortableIdentityCanBeBoundButNeverSilentlyReassigned() {
        val fresh = codec.createPDF(id, resource, doubleArrayOf(200.0, 300.0), 300.0)
        val legacy = codec.open(fresh.manifestJSON(), """{"version":1,"documentId":"$id","pdfResource":null,"future":[1e999]}""")
        val bound = legacy.withPDFStorage(resource, true)
        assertEquals(resource, bound.pdfResourceId)
        assertFailsWith<NoteFormatException> { bound.withPDFStorage("b".repeat(64), false) }
        assertFailsWith<NoteFormatException> { bound.withPDFStorage("invalid", true) }
        assertFailsWith<NoteFormatException> { codec.open(fresh.manifestJSON(), null).withPDFStorage(resource, true) }
        assertFailsWith<NoteFormatException> { codec.create(id, 800.0, 1000.0, 300.0).withPDFStorage(resource, true) }
    }

    @Test fun invalidSizesAndOverflowUseDeclaredSwiftBoundaryError() {
        for (sizes in listOf(doubleArrayOf(), doubleArrayOf(200.0), doubleArrayOf(-1.0, 300.0),
            doubleArrayOf(Double.NaN, 300.0), doubleArrayOf(Double.POSITIVE_INFINITY, 300.0), doubleArrayOf(Double.MAX_VALUE, 300.0))) {
            assertFailsWith<NoteFormatException> { codec.createPDF(id, resource, sizes, 300.0) }
        }
        assertFailsWith<NoteFormatException> { codec.createPDF(id, resource, doubleArrayOf(200.0, 300.0), 0.0) }
        assertFailsWith<NoteFormatException> { codec.createPDF(id, "bad", doubleArrayOf(200.0, 300.0), 300.0) }
    }
}
