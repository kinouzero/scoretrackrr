package app.scoretrackrr.mobile

import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

class LiveTest {
    private fun match(second: String = "Jean-Luc", owner: String = "active", first: String = "Inès") = payload(
        "id" to "game-id", "name" to "301", "gameId" to "darts", "status" to "in_progress",
        "revision" to "r1", "entryRevision" to "e1", "canUndo" to true,
        "players" to listOf(
            payload("id" to "first-id", "name" to first, "score" to "87", "active" to true),
            payload("id" to "second-id", "name" to second, "score" to "137")),
        "remote" to payload("score" to true, "next" to true, "owner" to owner, "min" to 0, "max" to 180)
    )

    @Test fun spokenScoresMatchTheSharedTurnExamples() {
        val cases = checkNotNull(javaClass.getResourceAsStream("/voice.json"))
            .bufferedReader().use { JSONObject(it.readText()) }
        val players = cases.getJSONArray("players")
        val state = match(first = players.getString(0), second = players.getString(1)).remoteMatch(false)
        val scores = cases.getJSONArray("scores")
        assertTrue(scores.length() > 0)
        for (i in 0 until scores.length()) {
            val score = scores.getJSONObject(i)
            val phrase = score.getString("phrase")
            val input = checkNotNull(state.parseVoice(phrase)) { phrase }
            assertEquals(phrase, "score", input.action)
            assertEquals(phrase, score.getInt("points"), input.points)
            assertEquals(phrase, players.getString(0), state.player(input))
        }
        val rejected = cases.getJSONObject("rejected")
        for (language in rejected.keys()) {
            val phrases = rejected.getJSONArray(language)
            for (i in 0 until phrases.length()) {
                val phrase = phrases.getString(i)
                assertNull(phrase, state.parseVoice(phrase))
            }
        }
    }

    @Test fun spokenScoresRespectTheCurrentTurnAndRequireAUniqueFullName() {
        val state = match().remoteMatch(false)
        assertEquals(RemoteInput("score", 87, "first-id"), state.parseVoice("Ajoute quatre-vingt-sept points à Ines."))
        assertEquals(RemoteInput("score", 60, "first-id"), state.parseVoice("add sixty points to INÈS"))
        assertEquals(RemoteInput("score", 180), state.parseVoice("one hundred and eighty"))
        assertEquals(RemoteInput("score", 0), state.parseVoice("Zéro point"))
        assertEquals(RemoteInput("score", 45), state.parseVoice("45"))
        assertNull(state.parseVoice("Ajoute 3 points à Jean-Luc"))
        assertNull(state.parseVoice("8 à In"))
        assertNull(state.parseVoice("0".repeat(170)))
        assertNull(match("Ines").remoteMatch(false).parseVoice("6 points pour Inès"))
    }

    @Test fun gamesWithoutAnActiveTurnRequireASideAndUseTheRulesBounds() {
        val match = match(owner = "required")
        match.getJSONObject("remote").put("min", 1).put("max", 6).put("next", false)
        val state = match.remoteMatch(false)
        assertEquals(RemoteInput("score", 6, "second-id"), state.parseVoice("6 points pour Jean Luc"))
        assertEquals("Jean-Luc", state.player(RemoteInput("score", 6, "second-id")))
        assertNull(state.parseVoice("4"))
        assertNull(state.parseVoice("0 à Inès"))
        assertNull(state.parseVoice("7 à Inès"))
        assertNull(state.parseVoice("Joueur suivant"))
        assertFalse(state.accepts(RemoteInput("score", 1, "unknown")))
    }

    @Test fun connectedBoardsDisableSpokenScoringButPermitUndoAndNext() {
        val state = match().remoteMatch(true)
        assertNull(state.parseVoice("60"))
        assertFalse(state.canScore)
        assertEquals(RemoteInput("undo"), state.parseVoice("annule le dernier score"))
        assertEquals(RemoteInput("next"), state.parseVoice("next player"))
        assertFalse(state.accepts(RemoteInput("undo", 20)))
        assertFalse(state.accepts(RemoteInput("cancel")))
        assertFalse(state.copy(canUndo = false).accepts(RemoteInput("undo")))
        val finished = match().put("status", "finished").remoteMatch(false)
        assertFalse(finished.interactive)
        assertNull(finished.parseVoice("undo"))
    }

    @Test fun voiceCommandsAreBoundToTheTurnAndMatchRevision() {
        val first = match()
        val remote = first.remoteMatch(false)
        assertNotEquals(remote, first.put("entryRevision", "e2").remoteMatch(false))
        assertNotEquals(remote, match().put("revision", "r2").remoteMatch(false))
    }

    @Test fun announcementsReadTheNewScoreThenTheTurnAndOnlyOneCheckout() {
        val first = match()
        val after = match().put("revision", "r2").put("checkouts", JSONArray("""[["T17","D18"],["DB","9"]]"""))
        after.list("players")[0].put("active", false).put("score", "27")
        after.list("players")[1].put("active", true).put("member", "Charlie")
        fun lines(before: JSONObject?, after: JSONObject) = announcedLines(before, after, false) { key, args ->
            when (key) {
                R.string.live_remaining -> args.joinToString(" ")
                R.string.live_remaining_one -> args[0] + " one"
                R.string.live_turn -> "turn " + args[0]
                R.string.live_checkout -> "finish " + args[0]
                R.string.live_double -> "double " + args[0]
                R.string.live_triple -> "triple " + args[0]
                R.string.live_winner -> "winner " + args[0]
                R.string.live_winners -> "winners " + args[0]
                else -> error("Unexpected announcement")
            }
        }
        assertEquals(listOf("Inès 27", "turn Charlie", "finish triple 17, double 18"), lines(first, after))
        assertTrue(lines(after, after).isEmpty())
        assertEquals(listOf("Inès 27"), lines(first, after.put("pendingOwner", "first-id")))
        after.put("status", "finished")
        after.list("players")[1].put("winner", true)
        assertEquals(listOf("Inès 27", "winner Jean-Luc"), lines(first, after))
        after.list("players")[1].put("score", "0")
        after.list("players")[0].put("score", "1")
        assertEquals(listOf("Inès one", "winner Jean-Luc"), lines(first, after))
        after.list("players")[0].put("winner", true).put("score", "0")
        assertEquals(listOf("winners Inès, Jean-Luc"), lines(first, after))
    }

    @Test fun lockScreenUsesOnlyTheActiveSummaryAndStopsWhenPaused() {
        val active = match().put("liveScores", JSONArray(listOf(87, 137))).put("liveDeadline", 9876543210L)
            .put("participants", "Inès · Jean-Luc")
        val paused = match().put("status", "paused")
        val view = payload("matches" to listOf(paused, active))
        assertEquals(LiveScore("game-id", "301", "87  ·  137", 9876543210L), view.notificationState("fr"))
        active.remove("liveDeadline")
        assertEquals(0L, view.notificationState("en")?.deadline)
        active.put("status", "paused")
        assertNull(view.notificationState("en"))
    }
}
