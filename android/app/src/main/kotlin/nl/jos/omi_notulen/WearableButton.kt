package nl.jos.omi_notulen

/** Omi firmware reports a single tap (1) or a double tap (2) as one gesture. */
internal class WearableButton {
    enum class Action { START, MARK, STOP, IGNORE }
    private var acceptSingleFrom = 0L

    fun tap(code: Int, now: Long, enabled: Boolean, live: Boolean,
            recording: Boolean, paused: Boolean): Action {
        if (!enabled) return Action.IGNORE
        // Stop even during a pause, a stream gap or shortly after a bookmark.
        if (code == 2) {
            // A third press can arrive as a delayed single after the double tap.
            acceptSingleFrom = now + 1000L
            return if (recording) Action.STOP else Action.IGNORE
        }
        if (code != 1 || paused || now < acceptSingleFrom) return Action.IGNORE
        acceptSingleFrom = now + 350L
        return when {
            recording -> Action.MARK
            live -> Action.START
            else -> Action.IGNORE
        }
    }
}
