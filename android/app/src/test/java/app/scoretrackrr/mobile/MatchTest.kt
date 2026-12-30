package app.scoretrackrr.mobile

import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import org.junit.Assert.*
import org.junit.Test

class MatchTest {
    @Test fun anInFlightPreviewCannotQueueTwoSubmissionsOrDropBoardHits() = runBlocking {
        val commands = PendingCommands(this)
        val lock = Mutex(locked = true)
        val accepted = mutableListOf<String>()
        fun submit(name: String, board: Boolean = false) {
            commands.submit(board) {
                lock.withLock { accepted += name }
            }
        }
        submit("first")
        submit("accidental repeat")
        submit("dart-1", board = true)
        submit("dart-2", board = true)
        assertTrue(commands.busy)
        assertTrue(accepted.isEmpty())
        lock.unlock()
        awaitPendingJobs()
        assertFalse(commands.busy)
        submit("correction")
        assertEquals(listOf("first", "dart-1", "dart-2", "correction"), accepted)
    }

    @Test fun cardCountRequiresAnExplicitScoreAndTracksRapidChangesWithinTheRemainingDeck() {
        val points = numberField("points", 0..3)
        val fields = listOf(points)
        val draft = mutableMapOf<String, String>()
        assertFalse(valid(fields, draft))
        repeat(5) { stepCards(points, draft, 1) }
        assertEquals("3", draft["points"])
        repeat(5) { stepCards(points, draft, -1) }
        assertEquals("0", draft["points"])
        assertTrue(valid(fields, draft))
        draft["points"] = "12"
        assertFalse(valid(fields, draft))
        stepCards(points, draft, -1)
        assertEquals("3", draft["points"])
    }

    @Test fun changingTheLegFormatRetainsOnlyCompatibleSets() {
        val settings = mutableMapOf("sets" to "bestOf3")
        settings.chooseLegs("bestOf7", 7)
        assertEquals("bestOf7", settings["legs"])
        assertEquals("bestOf3", settings["sets"])
        settings.chooseLegs("8", 7)
        assertEquals("1", settings["sets"])
        settings["sets"] = "2"
        settings.chooseLegs("1", 7)
        assertEquals("1", settings["sets"])
    }

    @Test fun aDartsSeriesOnlyAcceptsTwoSidesAndEachTeammatePlaysOnce() {
        fun side(vararg members: String) = payload("members" to members.toList())
        val three = listOf(side("p1"), side("p2"), side("p3"))
        for (game in listOf("darts", "cricket")) {
            assertNull(lineupWarning(game, false, false, three))
            assertNull(lineupWarning(game, true, true, three.take(2)))
            assertEquals(R.string.match_series_pair, lineupWarning(game, false, true, three))
            assertEquals(R.string.match_series_pair, lineupWarning(game, true, true, three))
            assertEquals(R.string.match_duplicate,
                lineupWarning(game, true, true, listOf(side("p1", "p2"), side("p2", "p3"))))
        }
        assertEquals(R.string.match_belote, lineupWarning("belote", true, false, three.take(2)))
        assertEquals(R.string.match_times, lineupWarning("times-up", true, false, three))
    }

    @Test fun changingSectorKeepsTheMultiplierOnlyWhenLegal() {
        val draft = mutableMapOf("multiplier" to "3")
        draft.chooseSector("20")
        assertEquals("3", draft["multiplier"])
        draft.chooseSector("25")
        assertEquals("1", draft["multiplier"])
        draft["multiplier"] = "2"
        draft.chooseSector("25")
        assertEquals("2", draft["multiplier"])
        draft.chooseSector("0")
        assertEquals("0", draft["sector"])
        assertEquals("1", draft["multiplier"])
    }

    @Test fun timerIsBoundedByAnAbsoluteDeadline() {
        assertEquals(7, secondsLeft(15_000, 8_100, 10))
        assertEquals(1, secondsLeft(15_000, 14_999, 10))
        assertEquals(0, secondsLeft(15_000, 15_000, 10))
        assertEquals(0, secondsLeft(15_000, 16_600, 10))
        assertEquals(10, secondsLeft(15_000, 0, 10))
        assertEquals(900L, nextTickMillis(15_000, 8_100, 7))
        assertEquals(1L, nextTickMillis(15_000, 14_999, 1))
        assertEquals(1000L, nextTickMillis(15_000, 0, 10))
    }

    @Test fun countdownWakesOncePerDisplayedSecondFromAnArbitraryOrigin() {
        var now = 4321L
        val deadline = now + 30_000L
        for (expected in 30 downTo 1) {
            val visible = secondsLeft(deadline, now, 30)
            assertEquals(expected, visible)
            now += nextTickMillis(deadline, now, visible)
        }
        assertEquals(deadline, now)
    }

    @Test fun partialDartsAndButtonsCanShareNotifications() {
        val frames = BoardFrames()
        assertEquals("", frames.accept("11.", 0))
        assertEquals("11.3@3.4@", frames.accept("3@3.4@B", 50))
        assertEquals("BTN@OUT@", frames.accept("TN@\r\nOUT@", 60))
        assertEquals("", frames.accept("garbage", 200))
        assertEquals("8.0@", frames.accept("BTN@8.0@", 800))
    }

    @Test fun ignoresBouncedButtonsButNeverDropsRepeatedDarts() {
        val frames = BoardFrames()
        assertEquals("BTN@", frames.accept("BTN@BTN@", 500))
        assertEquals("3.4@3.4@", frames.accept("BTN@3.4@3.4@", 501))
        assertEquals("", frames.accept("BTN@", 950))
        assertEquals("BTN@", frames.accept("BTN@", 951))
    }

    @Test fun strayFragmentsAndUnknownNotificationsDoNotQueueScoreUpdates() {
        val frames = BoardFrames()
        assertEquals("3.4@OUT@", frames.accept("4@PING@3.4@OK@OUT@", 40))
    }

    private fun dispatchFragments(vararg chunks: String): List<String> = buildList {
        val source = BoardFrames()
        chunks.forEachIndexed { index, chunk -> source.dispatch(chunk, 100L + index, ::add) }
    }

    @Test fun fragmentedNotificationsRespectTheEngineLimitWithoutDroppingDarts() {
        val batches = dispatchFragments("11.", "3@" + "3.4@".repeat(63) + "8.", "0@")
        assertTrue(batches.all { it.length in 1..256 && it.endsWith('@') })
        assertEquals("11.3@" + "3.4@".repeat(63) + "8.0@", batches.joinToString(""))
    }

    @Test fun anOversizedNotificationCannotJoinTwoUnrelatedFragments() {
        val batches = dispatchFragments("11.", "x".repeat(257), "3@OUT@")
        assertEquals(listOf("OUT@"), batches)
    }

    @Test fun reconnectDiscardsIncompleteHitsButKeepsTheButtonDebounce() {
        val source = BoardFrames()
        assertEquals("BTN@", source.accept("BTN@11.", 100))
        source.reconnect()
        assertEquals("OUT@", source.accept("3@BTN@OUT@", 200))
        assertEquals("BTN@", source.accept("BTN@", 600))
        source.advanced(1200)
        assertEquals("3.4@", source.accept("BTN@3.4@", 1260))
    }

    @Test fun backgroundNotificationsAndQueuedHitsCannotCrossForegroundIntervals() {
        val session = BoardSession("match")
        val gate = BoardInput()
        assertFalse(gate.accepts(gate.interval))
        gate.resume()
        val queued = gate.interval
        assertTrue(gate.accepts(queued))
        assertEquals("BTN@", session.frames.accept("BTN@11.", 100))
        gate.pause(session)
        val background = gate.interval
        assertFalse(gate.accepts(queued))
        assertFalse(gate.accepts(background))
        gate.resume()
        assertFalse(gate.accepts(queued))
        assertFalse(gate.accepts(background))
        assertTrue(gate.accepts(gate.interval))
        assertEquals("OUT@", session.frames.accept("3@BTN@OUT@", 200))
        assertEquals("BTN@", session.frames.accept("BTN@", 600))
    }

    @Test fun queuedHitsBelongToOneMatchAndSurviveOnlyAutomaticReconnection() {
        val session = BoardSession("match")
        for (game in listOf("darts", "cricket")) {
            val live = payload("id" to "match", "status" to "in_progress", "gameId" to game)
            session.frames.reconnect()
            assertTrue(session.accepts(session, live))
            assertFalse(session.accepts(null, live))
            assertFalse(session.accepts(BoardSession("match"), live))
            assertFalse(session.accepts(session, live.put("status", "paused")))
            assertFalse(session.accepts(session, live.put("status", "finished")))
            assertFalse(session.accepts(session, live.put("status", "in_progress").put("id", "other")))
        }
        assertFalse(session.accepts(session,
            payload("id" to "match", "status" to "in_progress", "gameId" to "times-up")))
    }

    @Test fun rematchIgnoresOldNotificationsAndCountsTheFirstDartForBothDartsGames() {
        for (game in listOf("darts", "cricket")) {
            fun match(id: String, status: String) = payload("id" to id, "status" to status, "gameId" to game)
            val live = match("one", "in_progress")
            val result = match("one", "finished")
            val rematch = match("two", "in_progress")
            val first = BoardSession("one")
            val gate = BoardInput()
            gate.resume()
            assertSame(first, first.after("score", "one", live, live))
            assertEquals("", first.frames.accept("11.", 100))
            val held = checkNotNull(first.after("board", "one", live, result))
            assertTrue(held.awaitingRematch)
            assertFalse(held.accepts(held, result))
            assertSame(held, held.after("match", "one", result, result))
            val queued = gate.interval
            val next = checkNotNull(held.after("rematch", "one", result, rematch))
            gate.changeSession()
            assertFalse(gate.accepts(queued))
            assertTrue(gate.accepts(gate.interval))
            assertFalse(first.accepts(next, live))
            assertFalse(held.accepts(next, rematch))
            assertTrue(next.accepts(next, rematch))
            assertEquals("3.4@", next.frames.accept("3.4@", 101))
            assertSame(next, next.after("board", "two", rematch, rematch))
        }
    }

    @Test fun leavingResultsOrStartingAnUnrelatedTableReleasesTheBoard() {
        fun match(id: String, status: String, game: String = "darts") =
            payload("id" to id, "status" to status, "gameId" to game)
        val source = BoardSession("one")
        val live = match("one", "in_progress")
        val result = match("one", "finished")
        val other = match("other", "in_progress")
        val held = checkNotNull(source.after("board", "one", live, result))
        assertNull(source.after("pause", "one", live, match("one", "paused")))
        assertNull(source.after("cancel", "one", live, null))
        assertNull(source.after("closeTable", "one", live, null))
        assertNull(source.after("rematch", "one", live, other))
        assertNull(held.after("view", "", result, null))
        assertNull(held.after("match", "other", result, other))
        assertNull(held.after("create", "", result, other))
        assertNull(held.after("rematch", "other", result, other))
        assertNull(held.after("rematch", "one", other, live))
        assertNull(held.after("rematch", "one", result, match("two", "paused")))
        assertNull(held.after("rematch", "one", result, match("two", "in_progress", "cricket")))
        val corrected = checkNotNull(held.after("undo", "one", result, live))
        assertTrue(corrected.accepts(corrected, live))
        assertFalse(source.accepts(corrected, live))
        val gate = BoardInput()
        gate.resume()
        gate.pause(held)
        gate.changeSession()
        assertNull(gate.interval)
    }

    @Test fun boardHandoffsKeepTheLastThrowerAndRespectTheNextLegStarter() {
        val players = listOf(payload("id" to "a"), payload("id" to "b", "active" to true))
        val open = dartsTurn(payload(), players, connected = true)
        assertEquals("b", open.focus?.id)
        assertEquals("a", open.upcoming?.id)
        assertFalse(open.completed)
        val lastLeg = dartsTurn(payload("lastThrower" to "b"), players, connected = true)
        assertTrue(lastLeg.completed)
        assertFalse(lastLeg.waitForButton)
        assertEquals("b", lastLeg.focus?.id)
        assertEquals("b", lastLeg.upcoming?.id)
        val visit = payload("pendingOwner" to "a", "lastThrower" to "a")
        val waiting = dartsTurn(visit, players, connected = true)
        assertEquals("a", waiting.focus?.id)
        assertEquals("b", waiting.upcoming?.id)
        assertTrue(waiting.waitForButton)
        assertEquals(waiting.copy(waitForButton = false), dartsTurn(visit, players, connected = false))
        val actions = listOf("handoff", "nextLeg", "dart", "visit")
        assertEquals(listOf("nextLeg"), actions.filterNot { it.manualBoardAction() })
    }
}
