package app.scoretrackrr.mobile

import org.junit.Assert.*
import org.junit.Test

class MatchUsabilityTest {
    @Test fun quickDartsCommitOnlyLegalHitsWithoutChangingTheMultiplier() {
        for (number in 1..20) for (multiplier in 1..3) {
            val sector = number.toString()
            val factor = multiplier.toString()
            assertEquals(mapOf("sector" to sector, "multiplier" to factor), quickDart(sector, factor))
        }
        assertEquals("2", quickDart("25", "2")?.get("multiplier"))
        assertEquals("0", quickDart("0", "1")?.get("sector"))
        assertNull(quickDart("25", "3"))
        assertNull(quickDart("0", "2"))
        for (bad in listOf("", "-1", "21", "00", "x")) assertNull(quickDart(bad, "1"))
        for (bad in listOf("", "01", "0", "4", "x")) assertNull(quickDart("12", bad))
    }

    private fun score(revision: String = "r2", scored: Boolean = true) = payload(
        "id" to "game", "status" to "in_progress", "revision" to revision,
        "draftRevision" to "r2", "canUndo" to true,
        "latestIsScore" to scored
    )

    @Test fun anUndoPromptRequiresANewScoreAndNeverAppearsWhenResumingOrChangingPlayers() {
        assertEquals("r2", score().recentScoreRevision("r1"))
        assertEquals("waiting:r2", score("waiting:r2").recentScoreRevision("r1"))
        assertNull(score().recentScoreRevision("r2"))
        assertNull(score("timer").recentScoreRevision("r2"))
        assertNull(score(scored = false).recentScoreRevision("r1"))
    }

    @Test fun aDelayedUndoCannotUndoAnotherThrowOrCrossABoardHandoff() {
        val revision = score().recentScoreRevision("r1")!!
        assertTrue(score().canUndoScore("game", revision))
        assertFalse(score("r3").canUndoScore("game", revision))
        assertFalse(score("waiting:r2").canUndoScore("game", revision))
        assertFalse(score().canUndoScore("other", revision))
        assertFalse(score().put("canUndo", false).canUndoScore("game", revision))
        assertFalse(score().put("status", "finished").canUndoScore("game", revision))
        assertFalse(null.canUndoScore("game", revision))
    }

    @Test fun numericFocusFollowsTheVisibleOrderAcrossParticipants() {
        val focus = ScoreFocus(listOf("p0_points", "p0_bonus", "p1_points"))
        assertNotNull(focus.requester("p0_points"))
        assertSame(focus.requester("p0_bonus"), focus.next("p0_points"))
        assertSame(focus.requester("p1_points"), focus.next("p0_bonus"))
        assertNull(focus.next("p1_points"))
    }
}
