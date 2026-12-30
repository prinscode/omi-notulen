package nl.jos.omi_notulen

import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.math.log10
import kotlin.math.max
import kotlin.math.min

/** Relative speech level, using the strongest 10 ms RMS window since the last paint. */
internal class SoundLevel {
    private var peak = 0.0
    private var floor = -66.0
    private var ceiling = -28.0

    fun push(buffer: ByteBuffer, rate: Int, muLaw: Boolean) {
        buffer.order(ByteOrder.LITTLE_ENDIAN)
        val width = if (muLaw) 1 else 2
        while (buffer.remaining() >= width) {
            val n = min(rate / 100, buffer.remaining() / width)
            var sum = 0.0
            var squares = 0.0
            repeat(n) {
                val x = if (muLaw) muLawSample(buffer.get()) else buffer.short.toInt()
                sum += x
                squares += x.toDouble() * x
            }
            // Subtract the DC component so a microphone offset doesn't move the bars.
            val variance = squares / n - (sum / n) * (sum / n)
            val db = 10 * log10(max(1.0, variance) / (32768.0 * 32768.0))
            // Track quiet rooms quickly, and raise the noise floor only slowly during speech.
            floor += (db.coerceIn(-68.0, -42.0) - floor) * if (db < floor) .12 else .003
            ceiling = max(db, max(-32.0, ceiling - .025))
            val low = floor + 4
            val level = ((db - low) / max(22.0, ceiling - low)).coerceIn(0.0, 1.0)
            synchronized(this) { peak = max(peak, level) }
        }
    }

    @Synchronized fun take(): Double {
        val value = peak
        peak = 0.0
        return value
    }
}
