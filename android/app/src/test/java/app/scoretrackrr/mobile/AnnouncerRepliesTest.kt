package app.scoretrackrr.mobile

import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test
import java.io.IOException

class AnnouncerRepliesTest {
    private fun match(index: Int, waiting: Boolean = false) = payload(
        "id" to "match", "status" to "in_progress", "draftRevision" to "e$index",
        "revision" to if (waiting) "waiting:e$index" else "e$index",
        "pendingOwner" to if (waiting) "Ada" else "",
        "history" to payload("total" to index), "reaction" to "bust"
    )

    @Test fun onlyFreshScoringEventsMayTriggerReplies() {
        val first = match(1)
        val waiting = match(2, true)
        val next = match(2)
        assertEquals(ScoreReaction.Bust, newReaction(first, waiting, "board", ""))
        assertEquals(ScoreReaction.Maximum, newReaction(first, match(2).put("reaction", "maximum"), "score", "visit"))
        assertEquals(ScoreReaction.Victory, newReaction(first,
            match(2).put("reaction", "victory").put("status", "finished"), "remote", "score"))
        assertTrue(isHandoff(waiting, next))
        assertFalse(isHandoff(first, waiting))
        assertNull(newReaction(waiting, next, "board", ""))
        assertNull(newReaction(next, next, "score", "dart"))
        assertNull(newReaction(next, first, "board", ""))
        assertNull(newReaction(first, match(2).put("id", "other"), "score", "dart"))
        assertNull(newReaction(first, match(2).put("reaction", "unexpected"), "board", ""))
        assertNull(newReaction(null, waiting, "score", "dart"))
        for (op in listOf("create", "resume", "rematch", "undo", "correct")) {
            assertNull(op, newReaction(first, waiting, op, ""))
        }
        for (action in listOf("undo", "next", "handoff", "nextLeg")) {
            assertNull(action, newReaction(first, waiting, "remote", action))
        }
    }

    private fun words(key: Int) = when (key) {
        R.string.speech_bust -> "Bust!"
        R.string.speech_maximum -> "180 points!"
        R.string.speech_victory -> "Victory for Camille!"
        R.string.speech_sample -> "180 points. Camille's turn."
        else -> error("Unexpected key")
    }

    @Test fun previewsAndScoresShareOneCatalogAndNeverRepeatTheLastReply() {
        val catalog = checkNotNull(javaClass.getResourceAsStream("/replies.json"))
            .bufferedReader().use { it.readText() }
        var reads = 0
        val replies = AnnouncerReplies { reads++; catalog }
        val text = JSONObject(catalog)
        for (language in listOf("fr", "en")) for (style in SpeechStyle.entries.filter { it.supportsReactions }) {
            var event = ScoreReaction.Maximum
            for (expected in listOf(ScoreReaction.Maximum, ScoreReaction.Bust, ScoreReaction.Victory)) {
                assertEquals(expected, event)
                val options = text.getJSONObject(language).getJSONObject(style.code).getJSONArray(event.code)
                val choices = (0 until options.length()).map(options::getString).toSet()
                assertEquals(3, choices.size)
                val preview = replies.preview(language, style, true, event, ::words)
                val heading = words(event.announcement ?: R.string.speech_victory)
                assertTrue(preview.startsWith("$heading "))
                assertTrue(preview.removePrefix("$heading ") in choices)
                val lines = if (event == ScoreReaction.Bust) emptyList() else listOf("Ada", "Camille to play")
                val message = replies.message(language, style, true, lines, event, ::words)
                val lead = when (event) {
                    ScoreReaction.Maximum -> "180 points! Ada. Camille to play. "
                    ScoreReaction.Bust -> "Bust! "
                    ScoreReaction.Victory -> "Ada. Camille to play. "
                }
                assertTrue(message.startsWith(lead))
                assertTrue(message.removePrefix(lead) in choices)
                assertNotEquals(preview.removePrefix("$heading "), message.removePrefix(lead))
                event = event.nextSample()
            }
            assertEquals(ScoreReaction.Maximum, event)
        }
        assertEquals(1, reads)
    }

    @Test fun missingAssetsAndDisabledReactionsPreserveNormalSpeech() {
        val lines = listOf("Ada", "27 left")
        val disabled = AnnouncerReplies { error("Disabled reactions must not load the catalog") }
        for (style in SpeechStyle.entries) {
            assertEquals("Ada. 27 left", disabled.message("fr", style, !style.supportsReactions,
                lines, ScoreReaction.Maximum, ::words))
            assertEquals(words(R.string.speech_sample), disabled.preview("en", style,
                !style.supportsReactions, ScoreReaction.Bust, ::words))
        }
        for (replies in listOf(AnnouncerReplies { throw IOException() }, AnnouncerReplies { "not JSON" },
            AnnouncerReplies { "{}" })) {
            assertEquals("Ada. 27 left", replies.message("en", SpeechStyle.Calm,
                true, lines, ScoreReaction.Maximum, ::words))
            assertEquals(words(R.string.speech_sample), replies.preview("fr", SpeechStyle.Playful,
                true, ScoreReaction.Bust, ::words))
        }
    }

    @Test fun handoffKeepsAnAnnouncementWhileSpeechIsStartingAndNewScoresReplaceIt() {
        val score = Announcement("180 points!", VoiceProfile.Male, SpeechStyle.Playful, append = false)
        val turn = score.copy(message = "Ada to play", append = true)
        assertEquals("180 points! Ada to play", turn.after(score).message)
        assertEquals(score, score.after(turn))
        for (style in SpeechStyle.entries) assertEquals(score.message, style.delivery(score.message))
        assertEquals("Ada wins!", SpeechStyle.Upbeat.delivery("Ada wins"))
        assertEquals("Ada wins.", SpeechStyle.Natural.delivery("Ada wins"))
    }
}
