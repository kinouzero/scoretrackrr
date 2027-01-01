package app.scoretrackrr.mobile

import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.luminance
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Job
import kotlinx.coroutines.async
import kotlinx.coroutines.runBlocking
import org.junit.Assert.*
import org.junit.Test
import java.util.Locale
import kotlin.math.abs
import kotlin.random.Random

class AudioSettingsTest {
    @Test fun onlyInstalledOfflineVoicesInTheActiveLanguageCanBeSelected() {
        val first = SpeechVoice("Camille", Locale.FRANCE, 100, network = false, installed = true)
        val second = first.copy(id = "fr-fr-x-xxx-local", quality = 200)
        val voices = localVoices("fr", listOf(
            first, second, first.copy(id = "online", quality = 500, network = true),
            first.copy(id = "pending", installed = false), first.copy(id = "other", locale = Locale.US)
        ))
        assertEquals(listOf(second, first), voices)
        assertNull(first.profile)
        assertEquals(second, voices.selectVoice(VoiceProfile.Female))
        assertEquals(first, voices.selectVoice(VoiceProfile.Male))
        assertEquals(R.string.speech_unknown_profile, voices.voiceNotice(VoiceProfile.Male))
        assertEquals(R.string.live_local_tts, localVoices("en", voices).voiceNotice(VoiceProfile.Female))
    }

    @Test fun explicitMetadataBeatsKnownIdsAndTheBestMatchingVoiceWins() {
        val female = SpeechVoice("fr-fr-x-fra-local", Locale.FRANCE, 100, network = false, installed = true)
        val male = female.copy(id = "fr-fr-x-frd-local", quality = 300)
        val high = female.copy(id = "fr-fr-x-vlf#female_2-local", quality = 250)
        val unknown = female.copy(id = "fr-fr-x-opaque-local", quality = 500)
        val voices = localVoices("fr", listOf(male, high, unknown, female))
        assertEquals(high, voices.selectVoice(VoiceProfile.Female))
        assertEquals(male, voices.selectVoice(VoiceProfile.Male))
        assertNull(voices.voiceNotice(VoiceProfile.Female))
        assertEquals(VoiceProfile.Male, female.copy(features = setOf("gender=male")).profile)
        assertEquals(VoiceProfile.Male, female.copy(id = "fr-fr-x-vlf#male_2-local").profile)
        assertNull(female.copy(id = "en-us-x-tpd-local").profile)
        assertEquals(VoiceProfile.Male, male.copy(id = "en-us-x-tpd-local", locale = Locale.US).profile)
        assertEquals(VoiceProfile.Female, male.copy(id = "en-us-x-sfg-local", locale = Locale.US).profile)
        assertEquals(unknown, listOf(female, unknown).selectVoice(VoiceProfile.Male))
    }

    @Test fun scarceVoicesAndOldPreferencesHaveExplicitFallbacks() {
        val only = SpeechVoice("fr-fr-x-frb-local", Locale.FRANCE, 100, network = false, installed = true)
        for (profile in VoiceProfile.entries) {
            assertEquals(only, listOf(only).selectVoice(profile))
            assertEquals(R.string.speech_only_voice, listOf(only).voiceNotice(profile))
        }
        val same = listOf(only, only.copy(id = "fr-fr-x-frd-local"))
        assertEquals(R.string.speech_other_profile, same.voiceNotice(VoiceProfile.Female))
        assertNotEquals(same.selectVoice(VoiceProfile.Female), same.selectVoice(VoiceProfile.Male))
        assertEquals(VoiceProfile.Female, VoiceProfile.from("fr-ca-x-local"))
        assertEquals(VoiceProfile.Female, VoiceProfile.from(null))
        assertEquals(VoiceProfile.Male, VoiceProfile.from("male"))
        assertEquals(SpeechStyle.Natural, SpeechStyle.from("robot"))
        assertEquals(SpeechStyle.Calm, SpeechStyle.from("calm"))
        assertEquals(listOf("natural", "calm", "upbeat", "playful"), SpeechStyle.entries.map { it.code })
    }

    @Test fun canadianVoicesAreExcludedFromChoicesSavedSelectionsAndEveryStyle() {
        for ((language, preferred, alternate) in listOf(
            Triple("fr", Locale.FRANCE, Locale.forLanguageTag("fr-BE")),
            Triple("en", Locale.US, Locale.UK)
        )) {
            val home = SpeechVoice("home", preferred, 100, network = false, installed = true)
            val other = home.copy(id = "other", locale = alternate, quality = 200)
            val canadian = listOf(
                home.copy(id = "saved", locale = Locale.forLanguageTag("$language-CA"), quality = 500),
                home.copy(id = "variant", locale = Locale.forLanguageTag("$language-Latn-CA-x-local")),
                home.copy(id = "$language-ca-x-test-local", locale = Locale.forLanguageTag(language)),
                home.copy(id = "engine.${language.uppercase(Locale.ROOT)}_CA.default")
            )
            val voices = localVoices(language, canadian + other + home)
            assertEquals(listOf(home, other), voices)
            assertEquals(home, voices.selectVoice(VoiceProfile.from("saved")))
            for (profile in VoiceProfile.entries) {
                assertTrue(voices.selectVoice(profile) in listOf(home, other))
                assertNull(localVoices(language, canadian).selectVoice(profile))
            }
        }
    }

    @Test fun rejectedVoiceFallsBackOnlyToAnAvailableOfflineAlternative() {
        val main = SpeechVoice("main", Locale.FRANCE, 100, network = false, installed = true)
        val backup = main.copy(id = "backup", locale = Locale.forLanguageTag("fr-CH"))
        val canadian = main.copy(id = "saved", locale = Locale.CANADA_FRENCH)
        val candidates = listOf(main, canadian, backup)
        val attempted = mutableListOf<String>()
        assertEquals(backup, candidates.selectVoice(VoiceProfile.Female) {
            attempted += it.id
            it == backup
        })
        assertEquals(listOf("main", "backup"), attempted)
        assertNull(candidates.selectVoice(VoiceProfile.Male) { false })
        assertNull(listOf(canadian).selectVoice(VoiceProfile.Female))
    }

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
        assertEquals(SpeechStyle.Natural, SpeechStyle.from(null))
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
