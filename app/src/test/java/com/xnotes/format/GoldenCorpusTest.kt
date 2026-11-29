package com.xnotes.format

import com.xnotes.core.FakeImageCodec
import com.xnotes.core.FakeTextMeasurer
import com.xnotes.core.geometry.Pt
import com.xnotes.core.infinite.InfiniteDocument
import com.xnotes.core.model.*
import com.xnotes.core.stroke.Sample
import com.xnotes.core.tools.Tool
import com.xnotes.core.tools.ToolDefaults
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
        if (expected.isFile) assertArrayEquals("Golden fixture changed: $name", expected.readBytes(), bytes)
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
        val text = document("text")
        text.pages[0].items.add(TextItem(Pt(20.0, 50.0), width = 160.0, text = "中文换行测试\nEnglish café — é", measurer = FakeTextMeasurer()))
        for ((name, doc) in listOf("blank.xnote" to blank, "strokes-layers.xnote" to ink, "text-unicode.xnote" to text)) {
            val raw = ByteArrayOutputStream().also { codec.write(doc, it) }.toByteArray()
            val decoded = codec.read(ByteArrayInputStream(raw), imageDir = Files.createTempDirectory("golden-read").toFile())
            assertEquals(doc.pages.size, decoded.pages.size)
            assertEquals(doc.pages.sumOf { it.items.size }, decoded.pages.sumOf { it.items.size })
            assertEquals(doc.identity.documentId, decoded.identity.documentId)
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
