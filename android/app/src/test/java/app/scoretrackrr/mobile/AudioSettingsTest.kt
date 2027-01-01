package app.scoretrackrr.mobile

import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.luminance
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Job
import kotlinx.coroutines.async
import kotlinx.coroutines.runBlocking
import org.junit.Assert.*
import org.junit.Test
import kotlin.math.abs
import kotlin.random.Random

class AudioSettingsTest {
    @Test fun newSoundsAreDistinctAndPreserveImpactCountsAndTheTimer() {
        val cues = listOf("single", "double", "triple", "bull", "doubleBull", "miss", "bust", "next", "legWin", "win")
        val unique = mutableSetOf<Int>()
        for (style in DartSoundStyle.entries) {
            assertNull(dartSamples(style, "alarm"))
            if (style == DartSoundStyle.Classic || style == DartSoundStyle.Sitcom) {
                for (cue in cues) assertNull(dartSamples(style, cue))
                continue
            }
            val sizes = cues.associateWith { cue ->
                val samples = checkNotNull(dartSamples(style, cue))
                assertTrue("$style $cue", unique.add(samples.contentHashCode()))
                assertTrue(samples.maxOf { abs(it.toInt()) } in 1000..30000)
                assertEquals(0, samples.first().toInt())
                assertEquals(0, samples.last().toInt())
                samples.size
            }
            assertTrue(sizes.getValue("single") < sizes.getValue("double"))
            assertTrue(sizes.getValue("double") < sizes.getValue("triple"))
            assertTrue(sizes.getValue("bull") < sizes.getValue("doubleBull"))
        }
        assertEquals(DartSoundStyle.Classic, DartSoundStyle.from("unknown"))
    }

    @Test fun onlySitcomPlaysAudienceReactionsAndRespectsMuteAndRegularCues() {
        val sitcom = DartSoundStyle.from("sitcom")
        assertEquals(DartSoundStyle.Sitcom, sitcom)
        val manual = payload("ok" to true, "audienceSound" to "high")
        val board = payload("ok" to true, "sound" to "triple", "audienceSound" to "maximum")
        val unknown = payload("sound" to "double", "audienceSound" to "unknown")
        for (style in DartSoundStyle.entries) {
            assertTrue(style.cues(false, board).isEmpty())
            assertTrue(style.cues(false, manual).isEmpty())
            assertEquals(listOf(if (style == sitcom) "maximum" else "triple"), style.cues(true, board))
            assertEquals(if (style == sitcom) listOf("high") else emptyList(), style.cues(true, manual))
            assertEquals(listOf("double"), style.cues(true, unknown))
            for (cue in listOf("bull", "next", "alarm"))
                assertEquals(listOf(cue), style.cues(true, payload("sound" to cue)))
        }
    }

    @Test fun sitcomAddsOneTurnCueAlongsideTheLastHitOrInsteadOfTheBoardBeep() {
        val manual = payload("audienceSound" to "miss", "turnChanged" to true)
        val button = payload("sound" to "next", "turnChanged" to true)
        val handoff = payload("turnChanged" to true)
        for (style in DartSoundStyle.entries) {
            val sitcom = style == DartSoundStyle.Sitcom
            assertEquals(if (sitcom) listOf("miss", "turn") else emptyList(), style.cues(true, manual))
            assertEquals(listOf(if (sitcom) "turn" else "next"), style.cues(true, button))
            assertEquals(if (sitcom) listOf("turn") else emptyList(), style.cues(true, handoff))
            for (input in listOf(manual, button, handoff)) assertTrue(style.cues(false, input).isEmpty())
        }
        assertEquals(listOf("bust"), DartSoundStyle.Sitcom.cues(true,
            payload("sound" to "bust", "audienceSound" to "bust", "turnChanged" to false)))
    }

    @Test fun quoteRotationPlaysEveryClipBeforeRepeatingAndNeverRepeatsAcrossCycles() {
        val rotation = QuoteRotation(Random(42))
        val cycles = List(24) {
            List(3) { rotation.current.also { rotation.advance() } }
        }
        for (cycle in cycles) assertEquals(setOf(1, 2, 3), cycle.toSet())
        assertTrue(cycles.distinct().size > 1)
        for ((last, next) in cycles.zipWithNext()) assertNotEquals(last.last(), next.first())
    }

    @Test fun handoffWaitsForTheFullQuoteUnlessTheNextDartInterruptsIt() = runBlocking {
        fun handoff(impact: Job?) = async(start = CoroutineStart.UNDISPATCHED) {
            awaitSitcomTurn(impact)
        }
        assertTrue(handoff(null).await())
        val line = Job()
        val turn = handoff(line)
        assertFalse(turn.isCompleted)
        line.complete()
        assertTrue(turn.await())

        val interrupted = Job()
        val stale = handoff(interrupted)
        interrupted.cancel()
        assertFalse(stale.await())
    }

    @Test fun everyQuotePreviewHasThreeDistinctPlayableClips() {
        assertEquals(setOf("single", "double", "triple", "bull", "doubleBull", "high", "maximum",
            "miss", "bust", "turn", "legWin", "win"), sitcomSounds.keys)
        val unique = mutableSetOf<Int>()
        for (cue in sitcomSounds.keys) for (variant in 1..3) {
            val samples = checkNotNull(sitcomSamples(cue, variant) { checkNotNull(javaClass.getResourceAsStream("/$it")) })
            assertTrue(cue, samples.any { it.toInt() != 0 })
            assertTrue(cue, unique.add(samples.contentHashCode()))
        }
    }

    @Test fun missingOrMalformedClipsLeaveTheSystemToneFallbackAvailable() {
        for (cue in listOf("next", "alarm", "../win", "win-2")) {
            assertNull(sitcomSamples(cue) { error("Unexpected asset lookup") })
        }
        for (variant in listOf(0, 4)) assertNull(sitcomSamples("win", variant) { error("Unexpected variant") })
        assertNull(sitcomSamples("win") { throw java.io.FileNotFoundException() })
        val clip = checkNotNull(javaClass.getResourceAsStream("/sitcom/win.wav")).use { it.readBytes() }
        assertNull(sitcomSamples("win") { clip.copyOf(20).inputStream() })
        assertNull(sitcomSamples("win") { clip.copyOf(clip.size - 2).inputStream() })
        assertNull(sitcomSamples("win") { clip.copyOf().apply { this[24] = 0 }.inputStream() })
        assertNull(sitcomSamples("win") { ByteArray(500_000).inputStream() })
    }

    @Test fun accentsAreLegibleOnLightDarkAndGameSurfaces() {
        fun contrast(a: Color, b: Color): Float {
            val x = a.luminance() + 0.05f
            val y = b.luminance() + 0.05f
            return maxOf(x, y) / minOf(x, y)
        }
        for (theme in GameTheme.entries) {
            assertTrue(theme.stops.all { contrast(Color.White, it) >= 4.5f })
        }
        val custom = listOf("#ffffff", "#000000", "#ff0010", "#ffff00", "#00278a", "#09ffdd")
        assertEquals(Color(0xFF00278A), scoreColors(false, "#00278a").primary)
        assertEquals(32, (0 until 32).map { profileColor(.42f, it) }.toSet().size)
        for (accent in Accent.entries.map { it.code } + custom) for (dark in listOf(false, true)) for (theme in GameTheme.entries) {
            val colors = scoreColors(dark, accent, theme.code)
            for (background in listOf(colors.primaryContainer, colors.onPrimary, colors.surface, colors.background)) {
                assertTrue("$accent $dark $theme", contrast(colors.primary, background) >= 4.5f)
            }
        }
    }
}
