package app.scoretrackrr.mobile

import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test
import java.util.Locale

class FeaturesTest {
    @Test fun compactSavesReuseOnlyTheExpectedPreviousState() {
        val cache = ScorecardCache()
        cache.applyTo(payload("base" to 1, "state" to "a🎯b", "view" to payload()))
        fun update(base: Int, end: Int) = cache.applyTo(payload(
            "base" to base, "view" to payload(),
            "statePatch" to payload("length" to 4, "tail" to "!",
                "spans" to listOf(payload("text" to "É", "start" to 1, "end" to end)))))
        assertThrows(IllegalStateException::class.java) { update(3, 3) }
        assertThrows(IllegalStateException::class.java) { update(2, 6) }
        assertThrows(IllegalStateException::class.java) { update(2, 4) }
        assertEquals("É🎯!", update(2, 3).getString("state"))
    }

    @Test fun liveRowMovesWithoutChangingPreviouslyPublishedMatches() {
        val cache = ScorecardCache()
        val prior = payload("matches" to listOf(payload("id" to "a"), payload("id" to "b")))
        cache.applyTo(payload("base" to 1, "view" to prior))
        fun update(id: String, position: Int) = cache.applyTo(payload(
            "base" to 2, "patch" to payload("match" to payload("id" to "b"),
                "updatedMatch" to payload("id" to id, "summary" to "241"), "position" to position)))
        for ((id, index) in listOf("a" to 0, "missing" to 0, "b" to -1, "b" to 2)) {
            assertThrows(IllegalStateException::class.java) { update(id, index) }
            assertEquals(1, cache.base)
        }
        val rows = update("b", 0).getJSONObject("view").list("matches")
        assertEquals(listOf("b", "a"), rows.map { it.id })
        assertEquals("241", rows.first().getString("summary"))
        assertEquals(listOf("a", "b"), prior.list("matches").map { it.id })
        assertFalse(prior.list("matches").last().has("summary"))
    }

    @Test fun liveUpdatesKeepPublishedScoreboardsAndRefreshLinkedEvents() {
        val cache = ScorecardCache()
        val previous = payload("players" to listOf("Lee"), "matches" to listOf("old"),
            "competitions" to listOf("opening"))
        cache.applyTo(payload("base" to 1, "view" to previous))
        val selected = cache.applyTo(payload("base" to 2, "patch" to payload(
            "match" to payload("id" to "a")))).getJSONObject("view")
        assertFalse(previous.has("match"))
        assertEquals("a", selected.getJSONObject("match").getString("id"))
        assertEquals("Lee", selected.getJSONArray("players").getString(0))
        val update = payload("match" to payload("id" to "b"), "matches" to listOf("new"),
            "competitions" to listOf("final"))
        val latest = cache.applyTo(payload("base" to 3, "patch" to update)).getJSONObject("view")
        assertEquals("old", selected.getJSONArray("matches").getString(0))
        assertEquals("opening", selected.getJSONArray("competitions").getString(0))
        assertEquals("new", latest.getJSONArray("matches").getString(0))
        assertEquals("final", latest.getJSONArray("competitions").getString(0))
        assertThrows(IllegalStateException::class.java) {
            cache.applyTo(payload("base" to 5, "patch" to update))
        }
        assertEquals(3, cache.base)
        cache.applyTo(payload("base" to 6, "view" to payload()))
        assertFalse(cache.applyTo(payload("base" to 7, "patch" to update))
            .getJSONObject("view").has("players"))
    }

    @Test fun quickStartUsesTheWholeSavedOrderOrFallsBackToTheLastAvailableGame() {
        val game = payload("id" to "skull-king", "min" to 2, "max" to 8, "teams" to "none",
            "options" to listOf(payload("id" to "loot", "type" to "toggle", "value" to "true")),
            "quickId" to "last", "quickParticipants" to "Bea · Ana")
        val players = indexedProfiles("ana", "bea", "cam").mapValues { (id, player) ->
            player.put("name", id.replaceFirstChar(Char::uppercase))
        }
        fun launch(vararg ids: String) = quickStart(game,
            payload("order" to ids.toList(), "loot" to "true"), players, emptyMap())
        val pair = launch("cam", "ana")
        assertEquals("Cam · Ana", quickNames(game, requireNotNull(pair), players, emptyMap()))
        assertEquals("Bea · Ana", quickNames(game, requireNotNull(launch("cam", "deleted")), players, emptyMap()))
        assertEquals(listOf("cam", "ana"), pair["members"])
        assertEquals(mapOf("loot" to "false"), pair["values"])
        assertEquals(mapOf("loot" to "true"), launch("bea", "ana", "cam")?.get("values"))
        assertEquals(mapOf("repeatId" to "last"), launch("cam", "ana", "deleted"))
        assertEquals(mapOf("repeatId" to "last"), launch("cam", "ana", "ana"))
        game.remove("quickId")
        assertNull(launch("ana"))
    }

    @Test fun quickStartDoesNotLaunchIncompleteOrOverlappingTeams() {
        val game = payload("id" to "times-up", "teams" to "only", "min" to 2, "max" to 4)
        val players = indexedProfiles("ana", "bea", "cam", "dan")
        val saved = payload("teams" to true, "order" to listOf("blue", "red"))
        fun teams(members: List<String>) = mapOf(
            "blue" to payload("id" to "blue", "name" to "Wave", "members" to listOf("ana", "bea")),
            "red" to payload("id" to "red", "name" to "Fox", "members" to members))
        fun launch(vararg members: String) = quickStart(game, saved, players, teams(members.toList()))
        assertNull(launch("cam"))
        assertNull(launch("cam", "ana"))
        assertNull(launch("cam", "deleted"))
        val valid = requireNotNull(launch("cam", "dan"))
        assertEquals(true, valid["teams"])
        assertEquals("Wave · Fox", quickNames(game, valid, players, teams(listOf("cam", "dan"))))
    }

    @Test fun profilesKeepRecordsAndTrendsOptionalAndShowDuelsInChronologicalOrder() {
        val form = payload("current" to 0, "best" to 3)
        val row = payload("form" to form, "recent" to listOf("draws", "wins", "losses"))
        assertEquals(PlayerForm(0, 3, null, null), row.playerForm(Locale.US))
        form.put("bestPoints", -2.5).put("trend", 0)
        assertEquals(PlayerForm(0, 3, 0, "-2,5"), row.playerForm(Locale.FRANCE))
        assertEquals(listOf("losses", "wins", "draws"), row.recentOutcomes(5))
        assertEquals(listOf("wins", "draws"), row.recentOutcomes(2))
        assertTrue(payload().recentOutcomes(5).isEmpty())
    }

    private fun match(revision: String, status: String = "in_progress") = payload(
        "id" to "game", "draftRevision" to revision, "revision" to revision, "status" to status
    )

    @Test fun draftsAreBoundToOneMatchAndTurnAndKeepPartialValuesAcrossActions() {
        val draft = ScoreDraft("game", "turn", "score", mapOf(
            "score" to mapOf("category" to "full", "points" to ""),
            "roll" to mapOf("die1" to "3", "die2" to "4")
        ))
        val text = draft.encode()
        assertEquals(draft, ScoreDraft.decode(text, "game", "turn"))
        assertNull(ScoreDraft.decode(text, "another", "turn"))
        assertNull(ScoreDraft.decode(text, "game", "next"))
        assertNull(ScoreDraft.decode("{", "game", "turn"))
        val malformed = JSONObject(text)
        malformed.getJSONObject("values").getJSONObject("roll").put("die2", JSONArray())
        assertNull(ScoreDraft.decode(malformed.toString(), "game", "turn"))
    }

    @Test fun switchingInputModesRetainsBothSetsOfFieldsButClearingTheLastOneDropsTheDraft() {
        fun update(draft: ScoreDraft?, action: String, values: Map<String, String>) =
            ScoreDraft.edit(draft, "game", "turn", action, "visit", values)
        val total = mapOf("total" to "70")
        val dart = mapOf("sector" to "12", "multiplier" to "3")
        val combined = update(update(null, "visit", total), "dart", dart)
        assertEquals(mapOf("visit" to total, "dart" to dart), combined?.values)
        assertEquals("dart", combined?.action)
        val cleared = update(combined, "dart", emptyMap())
        assertEquals(mapOf("visit" to total), cleared?.values)
        assertNull(update(cleared, "visit", mapOf("total" to "")))
    }

    @Test fun clearingTheTotalAndDisablingCheckoutRemovesEvenALegacyVisit() {
        fun edit(draft: ScoreDraft?, fields: Map<String, String>) =
            ScoreDraft.edit(draft, "game", "turn", "visit", "visit", fields)
        var pending: ScoreDraft? = null
        for (fields in listOf(
            mapOf("total" to "", "checkout" to "true"),
            mapOf("total" to "0", "checkout" to "false"),
            mapOf("total" to "60", "checkout" to "false")
        )) {
            pending = requireNotNull(edit(pending, fields))
            assertEquals(fields, pending.values["visit"])
            assertEquals(pending, ScoreDraft.restore(pending.encode(), match("turn")))
        }
        val cleared = mapOf("total" to "", "checkout" to "false")
        assertNull(edit(pending, cleared))
        val legacy = ScoreDraft("game", "turn", "visit", mapOf("visit" to cleared))
        assertNull(ScoreDraft.restore(legacy.encode(), match("turn")))
        val dart = mapOf("sector" to "16")
        val partial = legacy.copy(values = legacy.values + ("dart" to dart))
        assertEquals(mapOf("dart" to dart), ScoreDraft.restore(partial.encode(), match("turn"))?.values)
    }

    @Test fun draftsAreDiscardedAfterCountedActionsOrEndingTheMatch() {
        val draft = ScoreDraft("game", "turn", "score", mapOf("score" to mapOf("points" to "0")))
        val text = draft.encode()
        assertEquals(draft, ScoreDraft.restore(text, match("turn").put("revision", "timer")))
        assertEquals(draft, ScoreDraft.restore(text, match("turn", "paused").put("revision", "pause")))
        assertNull(ScoreDraft.restore(text, match("next")))
        assertNull(ScoreDraft.restore(text, match("turn", "cancelled")))
        assertNull(ScoreDraft.restore(text, match("turn", "finished")))
    }

    @Test fun finalScorecardAndShareUseTiebreakersAndLeaveSeatsIntact() {
        fun row(name: String, rank: Int) = payload("name" to name, "rank" to rank,
            "score" to if (rank == 1) "62" else "50", "winner" to (rank == 1))
        val seats = listOf(row("Ana", 4), row("Ben", 3), row("Cat", 1), row("Dan", 1))
        val game = match("end").put("players", JSONArray(seats))
        assertEquals(seats, game.scoreRows())
        game.put("status", "finished")
        val expected = listOf("#1 Cat", "#1 Dan", "#3 Ben", "#4 Ana")
        assertEquals(expected, game.scoreRows().map { it.rankedName })
        assertEquals(expected, resultRows(game).map { it.name })
        assertEquals(seats, game.list("players"))
    }

    @Test fun resultCardPreservesOfficialWinnersInsteadOfInferringRankingFromScores() {
        fun player(name: String, score: String, winner: Boolean = false) =
            payload("name" to name, "winner" to winner, "score" to score, "photo" to "private")
        val rows = listOf(player("A", "19"), player("B", "-4", true),
            player("C", "83"), player("D", "-4", true))
        val end = match("end", "finished").put("players", JSONArray(rows))
        val card = resultRows(end)
        assertEquals(listOf("B", "D", "A", "C"), card.map { it.name })
        assertEquals(ResultRow("B", "-4", true, null, null), card.first())
        assertFalse(card.toString().contains("private"))
        rows[1].put("sets", 1).put("legs", 0)
        assertEquals(ResultRow("B", "-4", true, 0, 1), resultRows(end.put("gameId", "cricket")).first())
    }

    @Test fun notificationShowsAnonymousTotalsOnlyAndIgnoresInactiveMatches() {
        val inactive = match("old", "paused").put("name", "Pétanque")
        val active = match("turn").put("name", "Cricket").put("participants", "A · B").put("summary", "A 24")
        active.put("liveScores", JSONArray(listOf(24, "private", -1.5)))
        assertNull(payload("matches" to listOf(inactive)).notificationState("en"))
        val view = payload("matches" to listOf(inactive, active))
        assertEquals(LiveScore("game", "Cricket", "24  ·  -1,5", 0), view.notificationState("fr"))
        assertEquals(LiveScore("game", "Cricket", "24  ·  -1.5", 0), view.notificationState("en"))
        active.put("status", "finished")
        assertNull(view.notificationState("en"))
    }

    @Test fun multipleTablesShowTheSelectedMatchOnTheLockScreen() {
        val first = payload("id" to "a", "name" to "301", "status" to "in_progress")
        val second = payload("id" to "b", "name" to "Yams", "status" to "in_progress")
        val view = payload("match" to payload("id" to "b"), "matches" to listOf(first, second))
        assertEquals("b", view.notificationState("en")?.id)
        assertEquals("Yams", view.notificationState("en")?.title)
        second.put("status", "paused")
        assertEquals("a", view.notificationState("en")?.id)
    }

    @Test fun hapticsDoNotFireForReadsOrRepeatedNotifications() {
        val before = match("1")
        assertNull(scoreFeedback("match", null, before))
        assertNull(scoreFeedback("board", before, match("1")))
        assertEquals(Feedback.Confirm, scoreFeedback("score", before, match("2")))
        assertEquals(Feedback.Victory, scoreFeedback("board", before, match("2", "finished")))
    }

    @Test fun diagnosticsCountActualSegmentsAndPhysicalButtonPressesOnly() {
        val first = payload("sector" to 20, "multiplier" to 3)
        val bull = payload("sector" to 25, "multiplier" to 2)
        val report = BoardReport().receive(payload("hits" to listOf(first, bull)))
            .receive(payload("button" to true))
            .receive(payload("sound" to "triple", "hits" to emptyList<Any>()))
        assertEquals(BoardReport(2, 1, 25, 2), report)
        assertEquals(BoardReport(3, 1, 0, 1), report.receive(payload("hits" to listOf(
            payload("sector" to 0, "multiplier" to 1)))))
    }
}
