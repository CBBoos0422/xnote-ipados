package com.xnotes.format

import com.xnotes.core.FakeImageCodec
import com.xnotes.core.FakeTextMeasurer
import com.xnotes.core.model.Document
import com.xnotes.core.model.Stroke
import com.xnotes.core.stroke.Sample
import com.xnotes.core.tools.Tool
import com.xnotes.core.tools.ToolDefaults
import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream

/** Compare persisted semantics, including historical defaults, without changing Android behavior. */
internal fun persistedAndroidConfig(tool: Tool) = DocumentCodec(FakeImageCodec(), FakeTextMeasurer()).let { codec ->
    val document = Document.blank()
    document.pages[0].items.add(Stroke(tool, ToolDefaults.configFor(tool), listOf(Sample(0.0, 0.0, 0.5))))
    val bytes = ByteArrayOutputStream().also { codec.write(document, it) }.toByteArray()
    (codec.read(ByteArrayInputStream(bytes)).pages[0].items.single() as Stroke).config
}
