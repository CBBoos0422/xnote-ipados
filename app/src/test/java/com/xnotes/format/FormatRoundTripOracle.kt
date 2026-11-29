package com.xnotes.format

import com.xnotes.core.FakeImageCodec
import com.xnotes.core.FakeTextMeasurer
import com.xnotes.core.model.Stroke
import com.xnotes.core.tools.Tool
import org.json.JSONObject
import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.io.File
import java.nio.file.Files
import java.util.zip.ZipInputStream

/** Runner CLI: executes the frozen Android codecs, never the iPad/shared decoder. */
object FormatRoundTripOracle {
    @JvmStatic fun main(args: Array<String>) {
        require(args.size == 4) { "fixture input output cumulative-added-strokes" }
        val fixture = File(args[0]); val input = File(args[1]); val output = File(args[2]); val added = args[3].toInt()
        require(added in 1..2 && !output.exists())
        val scratch = Files.createTempDirectory("xnotes-format-oracle-").toFile()
        try {
            fun directory(name: String) = File(scratch, name).also { check(it.mkdirs() || it.isDirectory) }
            val before = entries(input.readBytes())
            val encoded: ByteArray
            val original: ByteArray
            if (fixture.extension == "xnote") {
                val codec = DocumentCodec(FakeImageCodec(), FakeTextMeasurer())
                fun read(file: File) = file.inputStream().use { codec.read(it, pdfDir = directory(file.name + "-pdf"), imageDir = directory(file.name + "-images")) }
                val expected = read(fixture); val actual = read(input)
                check(actual.pages.size == expected.pages.size)
                check(actual.pages.first().items.size == expected.pages.first().items.size + added)
                for (stroke in actual.pages.first().items.takeLast(added)) {
                    check(stroke is Stroke && stroke.config == persistedAndroidConfig(Tool.PEN))
                    // Android Stroke 用 FloatArray 保存压力，再转回 Double 暴露。
                    // 按冻结实现的精确表示比较，不放宽为任意误差门槛。
                    val sample = stroke.samples.first()
                    check(sample.x == 12.35 && sample.pressure == 0.556.toFloat().toDouble()) {
                        "Unexpected persisted sample in ${fixture.name}: $sample"
                    }
                }
                check(actual.flow.plainText() == expected.flow.plainText())
                if (expected.pdfFile != null) check(expected.pdfFile!!.readBytes().contentEquals(actual.pdfFile!!.readBytes()))
                original = ByteArrayOutputStream().also { codec.write(expected, it) }.toByteArray()
                encoded = ByteArrayOutputStream().also { codec.write(actual, it) }.toByteArray()
            } else {
                val codec = CanvasCodec(FakeImageCodec(), FakeTextMeasurer())
                val expected = fixture.inputStream().use { codec.read(it, directory("original-images")) }
                val actual = input.inputStream().use { codec.read(it, directory("actual-images")) }
                original = ByteArrayOutputStream().also { codec.write(expected, it) }.toByteArray()
                encoded = ByteArrayOutputStream().also { codec.write(actual, it) }.toByteArray()
            }
            val canonical = JSONObject(entries(original).getValue("manifest.json").decodeToString())
            val after = entries(encoded)
            val actual = JSONObject(after.getValue("manifest.json").decodeToString())
            if (fixture.extension == "xnote") {
                val items = actual.getJSONArray("pages").getJSONObject(0).getJSONArray("items")
                repeat(added) { items.remove(items.length() - 1) }
            }
            check(equivalentFormatJSON(canonical, actual)) { "Original object, style, coordinate or layer metadata changed: ${fixture.name}" }
            val identity = before[BundleIdentity.ENTRY]?.let { BundleIdentity.read(ByteArrayInputStream(it)) }
            if (identity != null) check(identity == BundleIdentity.read(ByteArrayInputStream(after.getValue(BundleIdentity.ENTRY))))
            for ((name, bytes) in before) if (name.startsWith("assets/")) {
                check(bytes.contentEquals(after[name])) { "Resource bytes changed: $name" }
            }
            check(output.createNewFile())
            output.writeBytes(encoded)
            println("PASS: frozen Android codec verified ${fixture.name}, edited round $added")
            val omitted = before.keys - after.keys
            if (omitted.isNotEmpty()) println("KNOWN ANDROID BEHAVIOR: unknown entries omitted by legacy writer: ${omitted.sorted()}")
        } finally { scratch.deleteRecursively() }
    }
    private fun entries(bytes: ByteArray): Map<String, ByteArray> = linkedMapOf<String, ByteArray>().also { result ->
        ZipInputStream(ByteArrayInputStream(bytes)).use { zip ->
            while (true) {
                val entry = zip.nextEntry ?: break
                check(result.put(entry.name, zip.readBytes()) == null)
            }
        }
    }
}
