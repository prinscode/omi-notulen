package nl.jos.omi_notulen

// One instance per GATT connection. All callbacks and timers run on the main thread.
internal class LinkSetup(private val port: Port, private val requestLargerMtu: Boolean) {
    interface Port {
        fun after(ms: Long, action: Runnable)
        fun status(text: String)
        fun discover(): Boolean
        fun requestMtu(): Boolean
        fun readCodec(): Boolean
        fun enableAudio(): Boolean
        fun ready(codec: Int)
        fun failed(reason: String)
    }

    private enum class Stage(val label: String) {
        CONNECT("Verbinden"), SETTLE("Omi gevonden"), SERVICES("Audiodienst zoeken"),
        MTU("Bluetooth instellen"), CODEC("Audioformaat lezen"),
        SUBSCRIBE("Audiostream inschakelen"), LIVE("Audio ontvangen"), CLOSED("")
    }

    private var stage = Stage.CONNECT
    private var mtu = 23
    private var codec = -1

    private fun later(ms: Long, action: () -> Unit) {
        val expected = stage
        port.after(ms, Runnable { if (stage == expected) action() })
    }

    fun start() = later(15000) { fail("geen antwoord") }

    fun connected() {
        if (stage != Stage.CONNECT) return
        stage = Stage.SETTLE
        port.status("Omi gevonden · Bluetooth instellen…")
        // Give the wearable time to finish its own PHY and MTU negotiation.
        later(if (requestLargerMtu) 1600 else 2400) {
            operation(Stage.SERVICES, port::discover)
        }
    }

    private fun operation(next: Stage, submit: () -> Boolean) {
        stage = next
        port.status(next.label + "…")
        later(if (next == Stage.SERVICES) 10000 else 6500) { fail("geen antwoord") }
        // Only retry submissions rejected synchronously, never an in-flight GATT operation.
        fun tryStart(retries: Int) {
            if (submit() || stage != next) return
            if (retries == 0) fail("Android is bezet")
            else later(400) { tryStart(retries - 1) }
        }
        tryStart(2)
    }

    fun services(status: Int, hasAudio: Boolean, hasCodec: Boolean) {
        if (stage != Stage.SERVICES) return
        when {
            status != 0 -> fail("GATT $status")
            !hasAudio -> fail("audiokanaal ontbreekt")
            !hasCodec -> fail("audioformaat ontbreekt")
            mtu > 23 || !requestLargerMtu -> read()
            else -> {
                stage = Stage.MTU
                port.status("Bluetooth instellen…")
                // MTU is optional. Android can ignore a repeat request without a callback.
                if (port.requestMtu()) later(2000) { read() } else read()
            }
        }
    }

    fun mtuChanged(bytes: Int, status: Int) {
        if (status == 0) mtu = bytes
        if (stage == Stage.MTU) read()
    }

    private fun read() = operation(Stage.CODEC, port::readCodec)

    fun codecRead(value: Int, status: Int) {
        if (stage != Stage.CODEC) return
        when {
            status != 0 -> fail("GATT $status")
            value < 0 -> fail("leeg antwoord")
            value !in listOf(0, 1, 10, 11, 20, 21) -> fail("onbekende codec $value")
            else -> {
                codec = value
                operation(Stage.SUBSCRIBE, port::enableAudio)
            }
        }
    }

    fun subscribed(status: Int) {
        if (stage != Stage.SUBSCRIBE) return
        if (status != 0) return fail("GATT $status")
        stage = Stage.LIVE
        port.ready(codec)
    }

    fun fail(reason: String) {
        if (stage == Stage.CLOSED) return
        val message = "${stage.label} · $reason"
        close()
        port.failed(message)
    }

    fun close() { stage = Stage.CLOSED }
}
