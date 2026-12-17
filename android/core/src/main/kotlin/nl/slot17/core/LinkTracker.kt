package nl.slot17.core

import kotlin.math.max

/** One accepted message, with what is needed to age it later. */
class Frame(val message: ServerMessage, var ageFloor: Double, var acceptedAt: Double)

/**
 * Ordering and timing of server messages. Port of ios/Slot17/Core/LinkTracker.swift (itself the web
 * page's accept/elapsed/live logic): ages are upper bounds, so a slow clock sample may suppress a
 * sound but never freshen data. Times are seconds on a monotonic clock that keeps counting in sleep
 * (on Android, SystemClock.elapsedRealtime), passed in so the rules stay testable.
 */
class LinkTracker {
    data class ClockSync(val boot: String, val upper: Double, val at: Double)
    enum class Acceptance { REFUSED, REPEATED, FRESH, FRESH_AND_NEW_SCOPE }

    var frame: Frame? = null
        private set
    var rxAt = 0.0
        private set
    var clock: ClockSync? = null
        private set
    /** The phone's last timed request to the server, there and back, in seconds. */
    var lastRoundTrip: Double? = null
        private set
    var scope: String? = null
        private set
    var authFailed = false
    var demo = false
    private var boot: String? = null
    private var lastSeq = -1
    private var lastStamp = Double.NEGATIVE_INFINITY
    private val retired = HashSet<String>()

    fun reset() {
        frame = null; rxAt = 0.0; clock = null; scope = null; boot = null
        lastSeq = -1; lastStamp = Double.NEGATIVE_INFINITY; retired.clear(); authFailed = false
    }

    fun accept(m: ServerMessage, now: Double): Acceptance {
        var newScope = false
        if (m.boot != boot) {
            if (m.boot in retired) return Acceptance.REFUSED
            if (boot != null && clock?.boot != m.boot && !demo) return Acceptance.REFUSED
            boot?.let { retired.add(it) }
            boot = m.boot; lastSeq = -1; lastStamp = Double.NEGATIVE_INFINITY
            newScope = true
        }
        if (m.seq < lastSeq || m.serverMono <= lastStamp) return Acceptance.REFUSED
        val fresh = m.seq > lastSeq
        val thisScope = "${m.state?.source ?: ""}/${m.state?.session ?: ""}"
        if (scope != thisScope) { scope = thisScope; newScope = true }
        val current = frame
        val floor = if (!fresh && current != null && clockReady(now)) elapsed(current, now) else 0.0
        lastStamp = m.serverMono
        lastSeq = m.seq
        frame = Frame(m, floor, now)
        rxAt = now
        authFailed = false
        if (!fresh) return Acceptance.REPEATED
        return if (newScope) Acceptance.FRESH_AND_NEW_SCOPE else Acceptance.FRESH
    }

    /** A timed request gives an upper bound on the server-to-phone clock offset. */
    fun applyProbe(m: ServerMessage, begin: Double, end: Double): Acceptance {
        if (m.boot in retired || end - begin > 4) return Acceptance.REFUSED
        val current = frame
        val floor = if (current != null && clockReady(end)) elapsed(current, end) else 0.0
        clock = better(clock, m.boot, m.serverMono, begin, end)
        lastRoundTrip = end - begin
        if (current != null && current.message.boot == m.boot) {
            current.ageFloor = floor
            current.acceptedAt = end
        }
        return accept(m, end)
    }

    fun clockReady(now: Double): Boolean {
        if (demo) return true
        val c = clock ?: return false
        if (c.boot != boot) return false
        return now - c.at <= CLOCK_TTL
    }

    fun elapsed(f: Frame, now: Double): Double {
        if (!clockReady(now)) return Double.POSITIVE_INFINITY
        val m = f.message
        val c = clock
        val transit = when {
            demo -> now - m.serverMono
            c != null -> max(0.0, now + c.upper - m.serverMono) + 0.03 + max(0.0, now - c.at) * 0.001
            else -> return Double.POSITIVE_INFINITY
        }
        return max((m.serverAge ?: 0.0) + transit, f.ageFloor + (now - f.acceptedAt))
    }

    fun sinceRx(now: Double): Double = if (frame == null) Double.POSITIVE_INFINITY else now - rxAt

    fun carAge(now: Double): Double {
        val f = frame ?: return Double.POSITIVE_INFINITY
        return (f.message.state?.snapshotAge ?: 0.0) + elapsed(f, now)
    }

    val detectorState: String? get() = frame?.message?.state?.detector?.state
    val detectorActive: Boolean get() = detectorState == "running" || detectorState == "degraded"

    fun live(now: Double): Boolean =
        !authFailed && clockReady(now) && frame != null && sinceRx(now) <= LINK_LOST &&
            carAge(now) <= CAR_STALE && detectorActive

    /**
     * Matches stay waiting only for a clock sample: the first, or a new one after a gap that outlasted the last.
     * Anything else discards them.
     */
    fun mayHoldMatches(now: Double): Boolean =
        !clockReady(now) && !authFailed && sinceRx(now) <= LINK_LOST && detectorActive

    companion object {
        const val LINK_LOST = 6.0
        const val CAR_STALE = 8.0
        const val CLOCK_TTL = 30.0
        const val CLOCK_REFRESH = 10.0
        const val REOPEN_AFTER = 9.0

        /**
         * The server sends something at least every 2 s. After this long without, the phone asks over a new
         * connection, at most every HEDGE_EVERY: after a gap in coverage the old one can stay silent for seconds.
         */
        const val HEDGE_AFTER = 2.5
        const val HEDGE_EVERY = 2.0
        /** Such a request gives up soon: one sent during the gap itself may never be answered, and holds up the next. */
        const val HEDGE_TIMEOUT_S = 2

        fun hedge(silent: Double, sinceProbe: Double): Boolean = silent > HEDGE_AFTER && sinceProbe >= HEDGE_EVERY

        /**
         * Whether to open another stream, the server having answered around this one. Each stream in a row that brought
         * nothing gets longer, so a slow link, or a server with no stream left, is not asked every 2 s for good.
         */
        fun mayReopen(silent: Double, sinceOpen: Double, emptyOpens: Int): Boolean =
            silent > HEDGE_AFTER && (emptyOpens == 0 || sinceOpen >= minOf(20.0, HEDGE_AFTER * Math.pow(2.0, emptyOpens - 1.0)))

        /**
         * The tighter of two upper bounds: the one in use, plus 1 ms/s for drift, and the new sample's. Until
         * 1.12.4 the newest always won, so one slow request made everything look up to 4 s older than it was. The
         * old bound goes when it is below what the new sample proves possible: one of the clocks then stood still.
         */
        fun better(old: ClockSync?, boot: String, serverMono: Double, begin: Double, end: Double): ClockSync {
            val fresh = ClockSync(boot, serverMono - begin, end)
            if (old == null || old.boot != boot || end < old.at || end - old.at > CLOCK_TTL) return fresh
            val aged = old.upper + (end - old.at) * 0.001
            return if (aged < fresh.upper && aged >= serverMono - end) ClockSync(boot, aged, end) else fresh
        }

        const val CLEAR_AFTER = 20.0

        /**
         * Bluetooth's data goes first, for the meters, while it is at most this old: it comes straight from the car
         * computer, so the server's copy of the same data can only be later. Past this (a radio link that stalled)
         * the server's, while that is fresh. Until 1.8.0 the server's always went first.
         */
        const val BLUETOOTH_FIRST_WITHIN = 4.0

        fun bluetoothFirst(live: Boolean, age: Double, serverFresh: Boolean): Boolean =
            live && (!serverFresh || age <= BLUETOOTH_FIRST_WITHIN)
    }
}
