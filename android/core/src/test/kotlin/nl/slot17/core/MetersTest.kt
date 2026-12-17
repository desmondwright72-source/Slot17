package nl.slot17.core

import kotlin.test.Test
import kotlin.test.assertEquals

/** The same cases as HoldBeepTests in ios/Slot17Tests/LiveTileTests.swift. */
class MetersTest {
    private val now = 1_800_000_000_000L

    private fun row(ch: Int, db: Double?, age: Double = 1.0) = MeterRow(ch, 384.0, db, age, 3, false)

    private fun beep(ch: Int = 183, secondsAgo: Double = 4.0, sound: SoundKind? = SoundKind.URGENT) =
        AlertRecord("a", now - (secondsAgo * 1000).toLong(), ch, 55.0, 0.5, sound, "")

    private val rows = listOf(row(60, 48.0), row(183, 14.8))

    @Test fun theBeepsReadingStaysWhenAWeakerBurstFollows() {
        val held = Meters.holdBeep(rows, beep(), now)
        assertEquals(listOf(183, 60), held.map { it.ch })
        assertEquals(55.0, held[0].strength)
        assertEquals(4.5, held[0].age)
    }

    @Test fun aLouderBurstReplacesItAtOnce() =
        assertEquals(58.0, Meters.holdBeep(listOf(row(183, 58.0, 0.0)), beep(), now)[0].strength)

    @Test fun itEndsAfterTenSecondsAndOnlyASoundHolds() {
        assertEquals(183, Meters.holdBeep(rows, beep(secondsAgo = 9.9), now)[0].ch)
        for (none in listOf(beep(secondsAgo = 10.0), beep(secondsAgo = -5.0), beep(sound = null), beep(sound = SoundKind.CALL), beep(ch = 99), null))
            assertEquals(rows, Meters.holdBeep(rows, none, now))
    }
}
