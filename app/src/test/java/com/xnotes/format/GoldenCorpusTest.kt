package com.xnotes.format

import com.xnotes.core.FakeImageCodec
import com.xnotes.core.FakeTextMeasurer
import com.xnotes.core.geometry.Pt
import com.xnotes.core.geometry.Rect
import com.xnotes.core.infinite.InfiniteDocument
import com.xnotes.core.model.*
import com.xnotes.core.stroke.Sample
import com.xnotes.core.tools.Tool
import com.xnotes.core.tools.ToolDefaults
import com.xnotes.core.shapes.ShapeKind
import com.xnotes.core.text.CharStyle
import com.xnotes.core.text.Paragraph
import com.xnotes.core.text.Run
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test
import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.io.File
import java.nio.file.Files
import java.security.MessageDigest
import java.time.LocalDateTime
import java.util.UUID
import java.util.zip.CRC32
import java.util.zip.ZipEntry
import java.util.zip.ZipInputStream
import java.util.zip.ZipOutputStream

/** 黄金包由真实 Android 编解码器生成；ZIP 容器规范化只消除时间戳和压缩器差异。 */
class GoldenCorpusTest {
    private val root = generateSequence(File(System.getProperty("user.dir"))) { it.parentFile }
        .first { File(it, "settings.gradle.kts").isFile }
    private val output = File(root, "tmp/golden-corpus").apply { mkdirs() }
    private val committed = File(root, "compatibility-tests/fixtures")
    private val codec = DocumentCodec(FakeImageCodec(), FakeTextMeasurer())
    private val records = JSONArray()

    private fun pdfBytes(): ByteArray {
        val stream = "BT /F1 18 Tf 20 100 Td (Golden PDF) Tj ET\n"
        val objects = listOf("<< /Type /Catalog /Pages 2 0 R >>", "<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
            "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 200 200] /CropBox [10 10 190 190] /Rotate 90 /Resources << /Font << /F1 4 0 R >> >> /Contents 5 0 R >>",
            "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>", "<< /Length ${stream.length} >>\nstream\n${stream}endstream")
        val out = StringBuilder("%PDF-1.4\n")
        val offsets = objects.mapIndexed { index, body -> out.length.also { out.append("${index + 1} 0 obj\n$body\nendobj\n") } }
        val xref = out.length
        out.append("xref\n0 6\n0000000000 65535 f \n")
        offsets.forEach { out.append("%010d 00000 n \n".format(it)) }
        out.append("trailer\n<< /Size 6 /Root 1 0 R >>\nstartxref\n$xref\n%%EOF\n")
        return out.toString().toByteArray(Charsets.US_ASCII)
    }

    private fun document(name: String, pages: Int = 1) = Document.blank(count = pages).apply {
        identity = BundleIdentity(UUID.nameUUIDFromBytes(name.toByteArray()).toString())
        created = 1795910400000L
    }

    private fun entries(bytes: ByteArray): MutableMap<String, ByteArray> {
        val entries = sortedMapOf<String, ByteArray>()
        ZipInputStream(ByteArrayInputStream(bytes)).use { zip ->
            while (true) { val entry = zip.nextEntry ?: break; entries[entry.name] = zip.readBytes() }
        }
        return entries
    }

    private fun archive(entries: Map<String, ByteArray>): ByteArray = ByteArrayOutputStream().also { out ->
        ZipOutputStream(out).use { zip ->
            for ((name, bytes) in entries.toSortedMap()) {
                val entry = ZipEntry(name).apply {
                    method = ZipEntry.STORED; size = bytes.size.toLong(); compressedSize = size
                    crc = CRC32().apply { update(bytes) }.value
                    setTimeLocal(LocalDateTime.of(1980, 1, 1, 0, 0))
                }
                zip.putNextEntry(entry); zip.write(bytes); zip.closeEntry()
            }
        }
    }.toByteArray()

    private fun save(name: String, entries: Map<String, ByteArray>, itemCount: Int, note: String) {
        val bytes = archive(entries)
        File(output, name).writeBytes(bytes)
        val expected = File(committed, name)
        assertTrue("Missing committed golden fixture: $name", expected.isFile)
        assertArrayEquals("Golden fixture changed: $name", expected.readBytes(), bytes)
        val hash = MessageDigest.getInstance("SHA-256").digest(bytes).joinToString("") { "%02x".format(it) }
        records.put(JSONObject().put("file", name).put("sha256", hash).put("items", itemCount).put("note", note))
    }

    @Test fun generateAndVerifyAndroidCorpus() {
        val blank = document("blank", 2)
        val ink = document("ink")
        for ((index, tool) in listOf(Tool.PEN, Tool.DASHED, Tool.CALLIGRAPHY, Tool.SPEED, Tool.TAPER, Tool.HIGHLIGHTER).withIndex()) {
            ink.pages[0].items.add(Stroke(tool, ToolDefaults.configFor(tool), listOf(
                Sample(10.0, 20.0 + index * 30, 0.25, 10.0), Sample(45.0, 30.0 + index * 30, 0.75, 20.0))))
        }
        ink.pages[0].layers.restore(listOf(DrawingLayer(DrawingLayers.DEFAULT), DrawingLayer("layer-notes", "注释")), "layer-notes")
        ink.pages[0].items.last().layerId = "layer-notes"
        val text = document("text", 2)
        text.pages[0].items.add(TextItem(Pt(20.0, 50.0), width = 160.0, text = "中文换行测试\nEnglish café — é", measurer = FakeTextMeasurer()))
        text.flow.paragraphs.add(Paragraph(mutableListOf(Run("中文正文 "), Run("E=mc^2", CharStyle(math = true)), Run(" café é"))))
        text.flow.paragraphs.add(Paragraph(mutableListOf(Run("\\frac{1}{2}+\\sqrt{x}", CharStyle(math = true, mathDisplay = true))), breakBefore = true, breakToPage = 1))
        val mixed = document("mixed")
        mixed.pages[0].items.add(ShapeItem(ShapeKind.RECTANGLE, Pt(15.0, 15.0), Pt(95.0, 70.0), Rgba(0,0,0,255)))
        val image = File(output, "source-image.png").apply { writeBytes(java.util.Base64.getDecoder().decode("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+ip1sAAAAASUVORK5CYII=")) }
        mixed.pages[0].items.add(ImageItem(ImageData(image, 1, 1), Rect(100.0, 20.0, 40.0, 40.0)))
        val pdf = document("pdf").apply {
            pdfFile = File(output, "source.pdf").apply { writeBytes(pdfBytes()) }
            pages[0].pdfPage = 0
            pages[0].items.add(Stroke(Tool.PEN, ToolDefaults.configFor(Tool.PEN), listOf(Sample(20.0, 20.0, 0.5),Sample(80.0, 80.0, 0.8))))
        }
        for ((name, doc) in listOf("blank.xnote" to blank, "strokes-layers.xnote" to ink, "text-unicode.xnote" to text, "mixed-image-shape.xnote" to mixed, "portable-pdf.xnote" to pdf)) {
            val raw = ByteArrayOutputStream().also { codec.write(doc, it) }.toByteArray()
            val decoded = codec.read(ByteArrayInputStream(raw), pdfDir = Files.createTempDirectory("golden-pdf").toFile(), imageDir = Files.createTempDirectory("golden-read").toFile())
            assertEquals(doc.pages.size, decoded.pages.size)
            assertEquals(doc.pages.sumOf { it.items.size }, decoded.pages.sumOf { it.items.size })
            assertEquals(doc.identity.documentId, decoded.identity.documentId)
            assertEquals(doc.flow.plainText(), decoded.flow.plainText())
            if (doc.pdfFile != null) assertArrayEquals(doc.pdfFile!!.readBytes(), decoded.pdfFile!!.readBytes())
            save(name, entries(raw), doc.pages.sumOf { it.items.size }, "Android DocumentCodec; synthetic model, not real-device input")
        }
        val rawInk = ByteArrayOutputStream().also { codec.write(ink, it) }.toByteArray()
        save("legacy-no-identity.xnote", entries(rawInk).apply { remove(BundleIdentity.ENTRY) }, 6, "Legacy package without identity metadata")
        save("unknown-entry.xnote", entries(rawInk).apply { put("future/payload.bin", byteArrayOf(0, 1, 2, -1)) }, 6,
            "Unknown ZIP payload preservation sentinel; current Android model writer does not preserve it")
        val canvas = InfiniteDocument(created = 1795910400000L).apply {
            identity = BundleIdentity(UUID.nameUUIDFromBytes("canvas".toByteArray()).toString())
            add(Stroke(Tool.PEN, ToolDefaults.configFor(Tool.PEN), listOf(Sample(10000000.0, -10000000.0, 0.5), Sample(10000010.25, -9999990.25, 0.8))))
        }
        val canvasCodec = CanvasCodec(FakeImageCodec(), FakeTextMeasurer())
        val canvasBytes = ByteArrayOutputStream().also { canvasCodec.write(canvas, it) }.toByteArray()
        assertEquals(1, canvasCodec.read(ByteArrayInputStream(canvasBytes)).items.size)
        save("large-coordinate.xcanvas", entries(canvasBytes), 1, "Large origin with small relative stroke coordinates")
        File(output, "manifest.json").writeText(JSONObject().put("schema", 1)
            .put("androidBaseline", "ec05b26aca8be69fa0864651a844507685d69361")
            .put("generator", "GoldenCorpusTest.generateAndVerifyAndroidCorpus")
            .put("fixtures", records).toString(2) + "\n")
    }
}
