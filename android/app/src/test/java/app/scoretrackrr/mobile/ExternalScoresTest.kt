package app.scoretrackrr.mobile

import org.junit.Assert.*
import org.junit.Test

class ExternalScoresTest {
    @Test fun practiceBroadcastsOnlyItsPublicScoreThroughTheLastDart() {
        val session = payload("status" to "active", "source" to "Private training report")
        assertNull(session.audienceBoard(practice = true))
        val side = payload("name" to "You", "score" to "1/21", "role" to "active")
        session.put("audience", payload("players" to listOf(side), "context" to "Target · 2"))
        assertNull(session.audienceBoard())
        val board = checkNotNull(session.audienceBoard(practice = true))
        assertEquals("Target · 2", board.context)
        assertEquals("1/21", board.players.single().score)
        assertFalse(board.toString().contains("Private"))
        for (status in listOf("won", "lost", "draw", "limit", "expired"))
            assertEquals(board, session.put("status", status).audienceBoard(practice = true))
        assertNull(session.put("status", "paused").audienceBoard(practice = true))
    }

    @Test fun onlyAnOpenMatchWithAPublicProjectionCanBePresented() {
        val match = payload("status" to "in_progress", "party" to payload("card" to "Private prompt"),
            "players" to listOf(payload("name" to "Private name", "score" to "123")))
        assertNull(match.audienceBoard())
        val board = payload("title" to "Time’s Up!", "seconds" to 0, "deadline" to 1_800_000_000_000L)
        match.put("audience", board)
        assertNull(match.audienceBoard())
        val members = listOf("Ben", "Ada")
        board.put("players", org.json.JSONArray().put(payload("name" to "Team A", "score" to "25",
            "role" to "active", "memberNames" to members)))
        val result = checkNotNull(match.audienceBoard())
        assertEquals(0, result.seconds)
        assertEquals(1_800_000_000_000L, result.deadline)
        assertEquals(listOf(AudienceSide("Team A", "25", "active", "", "", null, emptyList(), members)), result.players)
        assertEquals(result, match.put("status", "finished").audienceBoard())
        for (status in listOf("paused", "cancelled", "")) assertNull(match.put("status", status).audienceBoard())
    }

    @Test fun aCricketHandoffKeepsTheThrowerAndAllSevenSectors() {
        val marks = listOf(3, 2, 2, 0, 0, 1, 3)
        val side = payload("name" to "A", "score" to "45", "role" to "waiting", "marks" to marks,
            "primary" to "1 leg", "secondary" to "Last 3 · 32 / 13 / 0", "progress" to .5)
        val public = payload("players" to listOf(side), "headline" to "Next player", "highlight" to "T20 · D15")
        val match = payload("status" to "in_progress", "audience" to public)
        val board = checkNotNull(match.audienceBoard())
        assertEquals("Next player", board.headline)
        assertEquals("T20 · D15", board.highlight)
        assertEquals(AudienceSide("A", "45", "waiting", "1 leg", "Last 3 · 32 / 13 / 0", .5f, marks),
            board.players.single())
        assertNull(board.seconds)
    }

    @Test fun theGridUsesTheConnectedScreenAspectRatio() {
        assertEquals(1, audienceColumns(2, 0.75f))
        assertEquals(2, audienceColumns(2, 2.5f))
        assertEquals(3, audienceColumns(6, 2.5f))
        assertTrue(audienceColumns(10, .7f) < audienceColumns(10, 2.5f))
    }
}
