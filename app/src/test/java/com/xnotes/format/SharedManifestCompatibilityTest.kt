package com.xnotes.format

import com.xnotes.core.FakeImageCodec
import com.xnotes.core.FakeTextMeasurer
import com.xnotes.core.model.Document
import com.xnotes.core.model.Stroke
import com.xnotes.core.tools.Tool
import com.xnotes.shared.SampleBatch
import com.xnotes.shared.format.NoteCodec
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test
import java.io.*
import java.nio.file.Files
import java.util.zip.*

/** 真正的 Android 编解码器作为独立对照；这是 JVM 测试，不能冒充 iOS 运行证据。 */
class SharedManifestCompatibilityTest {
    private val root = generateSequence(File(System.getProperty("user.dir"))) { it.parentFile }
        .first { File(it, "settings.gradle.kts").isFile }
    private val android = DocumentCodec(FakeImageCodec(), FakeTextMeasurer())
    private val shared = NoteCodec()
    @Test fun newWritingStylesSurviveTwoFrozenAndroidRounds() {
        val samples = SampleBatch(doubleArrayOf(10.0, 20.0, 0.2, 0.0, 60.0, 90.0, 0.8, 30.0))
        for (kind in listOf("pressure", "uniform", "calligraphy", "highlighter")) {
            val brush = com.xnotes.shared.stroke.InkBrush(kind, 0.25)
            val session = com.xnotes.shared.session.DocumentSession(shared.create("8a5894d4-5696-40ab-bbf7-b0dd458b4265", 800.0, 1000.0, 300.0), "brush-reference")
            session.addLayer(0, "ink", "笔迹")
            var note = session.snapshot.document
            note = note.appendItem(0, shared.styledStrokeJSONAtScale(samples, 7.0, brush, "ink", -16777216, 0.5))
            repeat(2) {
                val decoded = read(zip(mapOf("manifest.json" to note.manifestJSON().encodeToByteArray(), BundleIdentity.ENTRY to note.identityJSON()!!.encodeToByteArray())))
                val stroke = decoded.pages.single().items.single() as Stroke
                assertEquals(when (kind) { "calligraphy" -> Tool.CALLIGRAPHY; "highlighter" -> Tool.HIGHLIGHTER; else -> Tool.PEN }, stroke.tool)
                assertEquals(brush.pressureEnabled, stroke.config.pressureEnabled)
                assertEquals(brush.minimumFactor, stroke.config.pressureMinFactor, 0.0)
                assertEquals(brush.directionStrength, stroke.config.directionStrength, 0.0)
                assertEquals(7.0, stroke.config.baseWidth, 0.0)
                assertEquals(0.5, stroke.smoothScale, 0.0)
                assertEquals("ink", stroke.layerId)
                if (kind == "highlighter") assertEquals(0.25, stroke.config.highlighterAlpha, 0.0)
                val geometry = stroke.geometry()
                assertTrue(geometry.hw(0) > 0)
                if (kind == "uniform") assertEquals(3.5, geometry.hw(0), 0.0001)
                val archive = entries(write(decoded))
                note = shared.open(archive.getValue("manifest.json").decodeToString(), archive.getValue(BundleIdentity.ENTRY).decodeToString())
                assertEquals("[[10,20,0.2],[60,90,0.8]]", note.page(0).item(0).propertyJSON("samples"))
                assertEquals("8a5894d4-5696-40ab-bbf7-b0dd458b4265", note.documentId)
            }
        }
    }
    @Test fun transformedStrokeAndPageOrderRemainEditableByAndroid() {
        val session = com.xnotes.shared.session.DocumentSession(shared.create("8a5894d4-5696-40ab-bbf7-b0dd458b4265", 100.0, 200.0, 300.0), "transform-reference")
        val token = session.append(0, shared.strokeJSON(SampleBatch(doubleArrayOf(10.0, 0.0, 0.5, 0.0, 20.0, 0.0, 0.7, 1.0)), 4.0, false, "default", -16777216))
        session.transformStrokes(listOf(token), 0.0, 0.0, 2.0, Math.PI / 2)
        session.appendBlankPage(300.0, 400.0); session.reorderPage(0, 1)
        var note = session.snapshot.document
        repeat(2) {
            val decoded = read(zip(mapOf("manifest.json" to note.manifestJSON().encodeToByteArray(), BundleIdentity.ENTRY to note.identityJSON()!!.encodeToByteArray())))
            assertEquals(300.0, decoded.pages[0].width, 0.0001)
            val stroke = decoded.pages[1].items.single() as Stroke
            assertEquals(0.0, stroke.samples.first().x, 0.0001)
            assertEquals(20.0, stroke.samples.first().y, 0.0001)
            val archive = entries(write(decoded))
            note = shared.open(archive.getValue("manifest.json").decodeToString(), archive.getValue(BundleIdentity.ENTRY).decodeToString())
            assertEquals(8.0, JSONObject(note.page(1).item(0).propertyJSON("config")!!).getDouble("base_width"), 0.0001)
        }
    }
    @Test fun canvasLayersAndNegativeCoordinatesSurviveTwoAndroidRounds() {
        val canvasCodec = CanvasCodec(FakeImageCodec(), FakeTextMeasurer())
        val session = com.xnotes.shared.session.DocumentSession(shared.createCanvas("8a5894d4-5696-40ab-bbf7-b0dd458b4265", 300.0), "canvas-reference")
        session.addLayer(0, "top", "中文图层")
        val token = session.append(0, shared.strokeJSON(SampleBatch(doubleArrayOf(-100000.0, 200000.0, 0.5, 0.0, -99980.0, 200010.0, 0.7, 20.0)), 3.0, false, "top", -16777216))
        session.translateStrokes(listOf(token), 100.0, 0.0)
        session.updateLayer(0, "top", "中文图层", false, true)
        var note = session.snapshot.document
        repeat(2) {
            val input = zip(mapOf("manifest.json" to note.manifestJSON().encodeToByteArray(), BundleIdentity.ENTRY to note.identityJSON()!!.encodeToByteArray()))
            val decoded = canvasCodec.read(ByteArrayInputStream(input))
            assertEquals(note.documentId, decoded.identity.documentId)
            val stroke = decoded.items.single() as Stroke
            assertEquals(-99900.0, stroke.samples.first().x, 0.0001)
            assertEquals("top", stroke.layerId)
            val output = entries(ByteArrayOutputStream().also { canvasCodec.write(decoded, it) }.toByteArray())
            note = shared.open(output.getValue("manifest.json").decodeToString(), output.getValue(BundleIdentity.ENTRY).decodeToString())
            assertEquals("xcanvas", note.format)
            assertEquals(2, note.page(0).layerCount)
            assertEquals("top", note.page(0).activeLayerId)
            assertFalse(note.page(0).layer(1).visible)
            assertTrue(note.page(0).layer(1).locked)
            assertEquals("中文图层", note.page(0).layer(1).name)
        }
    }
    private fun entries(bytes: ByteArray): LinkedHashMap<String, ByteArray> = linkedMapOf<String, ByteArray>().also { result ->
        ZipInputStream(ByteArrayInputStream(bytes)).use { zip ->
            while (true) { val entry = zip.nextEntry ?: break; check(result.put(entry.name, zip.readBytes()) == null) }
        }
    }
    private fun zip(entries: Map<String, ByteArray>): ByteArray = ByteArrayOutputStream().also { output ->
        ZipOutputStream(output).use { zip -> entries.forEach { (name, data) -> zip.putNextEntry(ZipEntry(name)); zip.write(data); zip.closeEntry() } }
    }.toByteArray()
    private fun write(document: Document): ByteArray = ByteArrayOutputStream().also { android.write(document, it) }.toByteArray()
    private fun read(bytes: ByteArray): Document = android.read(ByteArrayInputStream(bytes),
        pdfDir = Files.createTempDirectory("shared-pdf").toFile(), imageDir = Files.createTempDirectory("shared-image").toFile())

    @Test fun goldenPagedNotesSurviveTwoEditedJvmRoundsAgainstAndroid() {
        for (fixture in File(root, "compatibility-tests/fixtures").listFiles()!!.filter { it.extension == "xnote" }) {
            val originalBytes = fixture.readBytes()
            val original = read(originalBytes)
            val canonicalOriginal = JSONObject(entries(write(original)).getValue("manifest.json").decodeToString())
            var archive = entries(originalBytes)
            var priorIdentity: String? = null
            for (round in 1..2) {
                val note = shared.open(archive.getValue("manifest.json").decodeToString(), archive[BundleIdentity.ENTRY]?.decodeToString())
                if (priorIdentity != null) assertEquals(priorIdentity, note.documentId)
                val layer = note.page(0).activeLayerId
                val stroke = shared.strokeJSON(SampleBatch(doubleArrayOf(12.345, 20.0, 0.5555, 0.0, 55.0, 80.0, 0.75, 12.0)), 3.0, false, layer, -16718218)
                val edited = note.appendItem(0, stroke)
                val before = archive.toMap()
                archive["manifest.json"] = edited.manifestJSON().encodeToByteArray()
                for ((name, data) in before) if (name != "manifest.json") assertArrayEquals(data, archive[name])
                val decoded = read(zip(archive))
                assertEquals(original.pages.size, decoded.pages.size)
                assertEquals(original.pages[0].items.size + round, decoded.pages[0].items.size)
                if (note.documentId != null) assertEquals(note.documentId, decoded.identity.documentId)
                val added = decoded.pages[0].items.last() as Stroke
                assertEquals(layer, added.layerId ?: "default")
                assertEquals(12.35, added.samples.first().x, 0.0000001)
                assertEquals(0.556, added.samples.first().pressure, 0.0000001)
                assertEquals(persistedAndroidConfig(Tool.PEN), added.config)
                assertEquals(original.flow.plainText(), decoded.flow.plainText())
                if (original.pdfFile != null) assertArrayEquals(original.pdfFile!!.readBytes(), decoded.pdfFile!!.readBytes())
                val normalized = entries(write(decoded))
                val actual = JSONObject(normalized.getValue("manifest.json").decodeToString())
                val items = actual.getJSONArray("pages").getJSONObject(0).getJSONArray("items")
                repeat(round) { items.remove(items.length() - 1) }
                assertTrue("Existing objects/styles changed in ${fixture.name}, round $round", equivalentFormatJSON(canonicalOriginal, actual))
                priorIdentity = decoded.identity.documentId
                // 原 Android writer 对未知 ZIP 负载的既有丢弃行为不在此改写。
                archive = normalized
            }
        }
    }

    @Test fun newlyCreatedSharedNoteAndHighlighterAreReadableByAndroid() {
        val note = shared.create("8a5894d4-5696-40ab-bbf7-b0dd458b4265", 800.0, 1000.0, 300.0)
        val ink = shared.strokeJSON(SampleBatch(doubleArrayOf(10.0, 20.0, 0.25, 0.0, 80.0, 90.0, 0.75, 10.0)), 16.0, true, "default", -16718218)
        val edited = note.appendItem(0, ink)
        val decoded = read(zip(mapOf("manifest.json" to edited.manifestJSON().encodeToByteArray(), BundleIdentity.ENTRY to edited.identityJSON()!!.encodeToByteArray())))
        assertEquals(note.documentId, decoded.identity.documentId)
        assertEquals(persistedAndroidConfig(Tool.HIGHLIGHTER), (decoded.pages[0].items.single() as Stroke).config)
    }

    @Test fun sharedPdfStorageModesMatchFrozenAndroidIdentityAndPageReaders() {
        val source = entries(File(root, "compatibility-tests/fixtures/portable-pdf.xnote").readBytes()).getValue("assets/source.pdf")
        val digest = java.security.MessageDigest.getInstance("SHA-256").digest(source).joinToString("") { "%02x".format(it) }
        val referenced = shared.createPDF("8a5894d4-5696-40ab-bbf7-b0dd458b4265", digest, doubleArrayOf(200.0, 300.0), 300.0)
        val externalIdentity = BundleIdentity.read(ByteArrayInputStream(referenced.identityJSON()!!.encodeToByteArray()))
        assertTrue(externalIdentity.externalPdf)
        assertEquals(digest, externalIdentity.pdfResource)
        val portable = referenced.withPDFStorage(digest, false)
        val archive = mapOf("manifest.json" to portable.manifestJSON().encodeToByteArray(),
            BundleIdentity.ENTRY to portable.identityJSON()!!.encodeToByteArray(), "assets/source.pdf" to source)
        val decoded = read(zip(archive))
        assertEquals(referenced.documentId, decoded.identity.documentId)
        assertFalse(decoded.identity.externalPdf)
        assertEquals(0, decoded.pages.single().pdfPage)
        assertEquals(200.0 * 300.0 / 72.0, decoded.pages.single().width, 1e-9)
        assertEquals(1250.0, decoded.pages.single().height, 1e-9)
        assertArrayEquals(source, decoded.pdfFile!!.readBytes())
        val roundTrip = entries(write(decoded))
        val reopened = shared.open(roundTrip.getValue("manifest.json").decodeToString(), roundTrip.getValue(BundleIdentity.ENTRY).decodeToString())
        assertEquals(digest, reopened.pdfResourceId)
        assertEquals(referenced.documentId, reopened.withPDFStorage(digest, true).documentId)
        assertArrayEquals(source, roundTrip.getValue("assets/source.pdf"))
    }

    @Test fun runnerOracleChecksAndroidPackedPressureRepresentation() {
        val fixture = File(root, "compatibility-tests/fixtures/blank.xnote")
        val archive = entries(fixture.readBytes())
        val note = shared.open(archive.getValue("manifest.json").decodeToString(), archive[BundleIdentity.ENTRY]?.decodeToString())
        val ink = shared.strokeJSON(SampleBatch(doubleArrayOf(12.345, 20.0, 0.5555, 0.0, 55.0, 80.0, 0.75, 12.0)), 3.0, false, note.page(0).activeLayerId, -16718218)
        archive["manifest.json"] = note.appendItem(0, ink).manifestJSON().encodeToByteArray()
        val directory = Files.createTempDirectory("runner-oracle-test-").toFile()
        try {
            val input = File(directory, "input.xnote").also { it.writeBytes(zip(archive)) }
            val output = File(directory, "output.xnote")
            FormatRoundTripOracle.main(arrayOf(fixture.path, input.path, output.path, "1"))
            assertEquals(1, read(output.readBytes()).pages[0].items.size)
            // 真正的坐标变化仍必须被同一个 CLI 拒绝。
            archive["manifest.json"] = archive.getValue("manifest.json").decodeToString().replace("12.35", "12.36").encodeToByteArray()
            input.writeBytes(zip(archive))
            assertThrows(IllegalStateException::class.java) {
                FormatRoundTripOracle.main(arrayOf(fixture.path, input.path, File(directory, "invalid.xnote").path, "1"))
            }
        } finally { directory.deleteRecursively() }
    }

    @Test fun independentComparisonDetectsSemanticChanges() {
        val expected = JSONObject("""{"id":1234567890123456789,"points":[1,2],"layer":"ink","optional":null}""")
        assertTrue(equivalentFormatJSON(expected, JSONObject("""{"optional":null,"layer":"ink","points":[1.0,2.0],"id":1234567890123456789}""")))
        for (changed in listOf(
            """{"id":1234567890123456788,"points":[1,2],"layer":"ink","optional":null}""",
            """{"id":1234567890123456789,"points":[2,1],"layer":"ink","optional":null}""",
            """{"id":1234567890123456789,"points":[1,2],"layer":"other","optional":null}""",
            """{"id":1234567890123456789,"points":[1,2],"layer":"ink"}""")) {
            assertFalse(equivalentFormatJSON(expected, JSONObject(changed)))
        }
    }
}
