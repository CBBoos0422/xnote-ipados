package com.xnotes.shared.stroke

import com.xnotes.shared.SampleBatch
import kotlin.test.Test
import kotlin.test.assertContentEquals
import kotlin.test.assertFailsWith

class InkCaptureTest {
    private fun points(vararg time: Double) = SampleBatch(time.flatMap { listOf(it, it + 1, 0.5, it) }.toDoubleArray())

    @Test fun predictionsAreReplacedAndNeverCommitted() {
        val capture = InkCapture()
        capture.append(points(0.0, 1.0))
        capture.replacePredictions(points(2.0, 3.0))
        assertEquals(4, capture.previewSamples().count)
        capture.replacePredictions(points(2.5))
        assertEquals(3, capture.previewSamples().count)
        capture.append(points(2.0))
        assertEquals(0, capture.predictedCount)
        capture.replacePredictions(points(3.0, 4.0))
        val saved = capture.finish()
        assertContentEquals(points(0.0, 1.0, 2.0).packedCopy(), saved.packedCopy())
        assertEquals(0, capture.predictedCount)
    }

    @Test fun cancelledStrokeCannotCommitOrAcceptLateCorrection() {
        val capture = InkCapture()
        capture.append(points(0.0)); capture.replacePredictions(points(1.0))
        capture.cancel()
        assertEquals(0, capture.previewSamples().count)
        assertFalse(capture.correct(0, points(0.0)))
        assertFailsWith<IllegalArgumentException> { capture.finish() }
        assertFailsWith<IllegalArgumentException> { capture.append(points(2.0)) }
    }

    @Test fun invalidBatchCannotPartiallyMutateRealOrPredictedInput() {
        val capture = InkCapture()
        capture.append(points(0.0, 1.0)); capture.replacePredictions(points(2.0))
        val before = capture.previewSamples().packedCopy()
        assertFailsWith<IllegalArgumentException> { capture.append(points(2.0, 0.5)) }
        assertContentEquals(before, capture.previewSamples().packedCopy())
        assertFailsWith<IllegalArgumentException> { capture.replacePredictions(points(3.0, 0.5)) }
        assertContentEquals(before, capture.previewSamples().packedCopy())
    }

    @Test fun lateCorrectionDoesNotModifyFrozenCommitOrTimestamp() {
        val capture = InkCapture()
        capture.append(points(0.0, 1.0))
        val saving = capture.finish()
        assertTrue(capture.correct(1, SampleBatch(doubleArrayOf(90.0, 91.0, 0.9, 1.0))))
        assertContentEquals(points(0.0, 1.0).packedCopy(), saving.packedCopy())
        assertEquals(90.0, capture.completedSamples().packedCopy()[4])
        assertFailsWith<IllegalArgumentException> { capture.correct(1, points(2.0)) }
        assertFailsWith<IllegalArgumentException> { capture.finish() }
    }
}
