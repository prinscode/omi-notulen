package nl.jos.omi_notulen

import android.media.MediaCodec
import android.media.MediaFormat
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.concurrent.ArrayBlockingQueue
import java.util.concurrent.ThreadPoolExecutor
import java.util.concurrent.TimeUnit

/** Preview only. Never block Bluetooth or the recording writer waiting for the decoder. */
internal class AudioMeter(private val format: Int) : AutoCloseable {
    private val level = SoundLevel()
    private val worker = ThreadPoolExecutor(1, 1, 0, TimeUnit.MILLISECONDS,
        ArrayBlockingQueue(12), ThreadPoolExecutor.DiscardOldestPolicy())
    private var decoder: MediaCodec? = null
    private val info = MediaCodec.BufferInfo()
    private var pts = 0L
    private var rate = 48000
    private var failures = 0

    fun takeLevel() = level.take()

    fun offer(bytes: ByteArray) {
        worker.execute {
            if (failures >= 3) return@execute
            try {
                if (format == 20 || format == 21) {
                    decode(bytes)
                } else {
                    val hz = if (format == 1 || format == 11) 8000 else 16000
                    level.push(ByteBuffer.wrap(bytes), hz, format == 10 || format == 11)
                }
            } catch (_: Exception) {
                // A failed preview must not interrupt an otherwise usable recording.
                release()
                failures++
            }
        }
    }

    private fun open(): MediaCodec {
        val mime = MediaFormat.MIMETYPE_AUDIO_OPUS
        val config = MediaFormat.createAudioFormat(mime, 48000, 1).apply {
            setByteBuffer("csd-0", ByteBuffer.wrap(opusHead()))
            setByteBuffer("csd-1", ByteBuffer.allocate(8)) // no pre-skip for a live stream
            setByteBuffer("csd-2", ByteBuffer.allocate(8).order(ByteOrder.nativeOrder()).putLong(0, 80000000L))
        }
        val codec = MediaCodec.createDecoderByType(mime)
        decoder = codec
        codec.configure(config, null, null, 0)
        codec.start()
        return codec
    }

    private fun decode(bytes: ByteArray) {
        val codec = decoder ?: open()
        val input = codec.dequeueInputBuffer(3000)
        if (input >= 0) {
            codec.getInputBuffer(input)!!.put(bytes)
            codec.queueInputBuffer(input, 0, bytes.size, pts, 0)
            pts += if (format == 21) 20000L else 10000L
        }
        while (true) {
            val index = codec.dequeueOutputBuffer(info, 0)
            when {
                index == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED ->
                    rate = codec.outputFormat.getInteger(MediaFormat.KEY_SAMPLE_RATE).coerceIn(8000, 48000)
                index == MediaCodec.INFO_OUTPUT_BUFFERS_CHANGED -> continue
                index < 0 -> return
                else -> try {
                    if (info.size > 0) level.push(codec.getOutputBuffer(index)!!, rate, false)
                } finally {
                    codec.releaseOutputBuffer(index, false)
                }
            }
        }
    }

    private fun release() {
        runCatching { decoder?.release() }
        decoder = null
    }

    override fun close() {
        worker.queue.clear()
        worker.execute { release() }
        worker.shutdown()
    }
}
