package app.scoretrackrr.mobile

import org.junit.Assert.*
import org.junit.Test

class PartyTests {
    @Test fun tiltRequiresNeutralBetweenGesturesAndRejectsJitter() {
        val gate = TiltGate()
        val inputs = listOf(1f, 1f, 0f, .8f, .4f, .86f, .91f, .9f, -.9f, -.9f, 0f, -.8f, -.85f, -.9f)
        assertEquals(listOf("skip", "guess"), inputs.mapNotNull(gate::sample))
    }

    @Test fun tiltRequiresRearmingAfterShakingOrInvalidSamples() {
        val gate = TiltGate()
        val inputs = listOf(0f, .9f, 2f, .85f, .9f, 0f, Float.NaN, -.9f, -.9f, 0f, .78f, .85f)
        assertEquals(listOf("skip"), inputs.mapNotNull(gate::sample))
    }

    @Test fun deckNamesAndWordsMatchEngineNormalization() {
        assertEquals("Café au lait", cleanPartyText("\uFEFF Cafe\u0301\t au\u00a0  lait "))
    }
}
