package app.scoretrackrr.mobile

import org.junit.Assert.*
import org.junit.Test

class SetupTest {
    private fun team(prefix: String, size: Int) = payload("members" to List(size) { prefix + it })

    @Test fun nightReplayRotatesOnlyAvailableGamesAndRespectsManualSelection() {
        val games = testProfiles("qwixx", "darts")
        val presets = listOf("petanque", "darts", "qwixx").map { payload("gameId" to it) }
        assertEquals("darts", preferredGame(games, "", presets, 0)?.id)
        assertEquals("qwixx", preferredGame(games, "petanque", presets, 1)?.id)
        assertEquals("darts", preferredGame(games, "darts", presets, 1)?.id)
        assertEquals("darts", preferredGame(games, "", presets, 2)?.id)
        assertEquals("qwixx", preferredGame(games, "", emptyList(), 1)?.id)
        assertNull(preferredGame(emptyList(), "darts", presets, 0))
    }

    @Test fun quickStartRequiresTheSavedLocalDeckToFitTheSyncedCardCount() {
        val game = payload("id" to "times-up", "teams" to "only", "min" to 2, "max" to 4,
            "quickId" to "other-match", "options" to listOf(numberField("cardCount", 1..1000, "40")))
        val players = indexedProfiles("ana", "bo", "cam", "dan")
        val teams = mapOf(
            "blue" to payload("id" to "blue", "members" to listOf("ana", "bo")),
            "red" to payload("id" to "red", "members" to listOf("cam", "dan")))
        val deck = payload("id" to "friday", "count" to 2)
        val saved = payload("teams" to true, "order" to listOf("blue", "red"),
            "partyDeck" to deck.id, "cardCount" to "2")
        val full = quickStart(game, saved, players, teams, listOf(deck))
        assertEquals(mapOf("partyDeck" to deck.id, "cardCount" to "2"), full?.get("values"))
        assertNull(quickStart(game, saved, players, teams))
        saved.put("cardCount", "3")
        assertNull(quickStart(game, saved, players, teams, listOf(deck)))
        saved.remove("partyDeck")
        assertEquals(listOf("blue", "red"), quickStart(game, saved, players, teams)?.get("members"))
    }

    @Test fun tournamentLimitsApplyToEveryPossiblePair() {
        val groups = listOf(team("a", 6), team("b", 6), team("c", 2))
        assertEquals(R.string.match_times, lineupWarning("times-up", true, false, groups))
        assertNull(lineupWarning("times-up", true, false, groups, tournament = true))
        assertEquals(R.string.event_times, lineupWarning("times-up", true, false,
            groups + team("d", 7), tournament = true))
        assertEquals(R.string.event_belote, lineupWarning("belote", true, false, groups, tournament = true))
    }

    @Test fun twoPlayerSkullKingDisablesLootWithoutChangingTheDraftOrOtherSettings() {
        val draft = mapOf("loot" to "true", "rascal" to "true", "advancedCards" to "true")
        val pair = draft + lineupOverrides("skull-king", 2)
        assertEquals(draft + ("loot" to "false"), pair)
        assertEquals("true", draft["loot"])
        for (count in listOf(0, 1, 3, 8)) assertEquals(draft, draft + lineupOverrides("skull-king", count))
        assertTrue(lineupOverrides("darts", 2).isEmpty())
    }

    private fun choice(id: String, vararg choices: String) = payload(
        "id" to id, "type" to "select", "value" to choices.first(),
        "choices" to choices.map { payload("id" to it) }
    )

    @Test fun restoredNumbersUseTheSameIntegerSyntaxAsTheEngine() {
        val number = numberField("n", -10..10, "1")
        fun allowed(text: String) = valid(listOf(number), mapOf("n" to text))
        assertTrue(allowed("-10"))
        assertTrue(allowed("10"))
        for (invalid in listOf("+2", "٢", " 1", "", "11")) assertFalse(invalid, allowed(invalid))
    }

    @Test fun namedSetupsKeepSeparateRulesAndOrderWithoutOverwritingOnInvalidInput() {
        val first = payload("teams" to false, "start" to "301", "order" to listOf("two", "one"))
        val second = payload("teams" to false, "start" to "501", "order" to listOf("one", "two"))
        val raw = encodeSetups(listOf("Friday" to first, "weekend" to second, "friday" to second, "  " to first))
        val setups = namedSetups(raw)
        assertEquals(listOf("Friday", "weekend"), setups.map { it.first })
        assertEquals(listOf("301", "501"), setups.map { it.second.getString("start") })
        val setup = setups.first().second
        val available = testProfiles("one", "two")
        val restored = savedLineup(setup, false, available, 2)
        assertEquals(listOf("two", "one"), restored)
        assertFalse(setup.droppedParticipants(restored))
        assertTrue(setup.droppedParticipants(savedLineup(setup, false, available.take(1), 2)))
        assertTrue(setup.droppedParticipants(savedLineup(setup, false, available, 1)))
        assertTrue(namedSetups("broken").isEmpty())
        assertTrue(namedSetups(encodeSetups(listOf("a".repeat(41) to first))).isEmpty())
        assertEquals(20, namedSetups(encodeSetups(List(23) { "$it" to first })).size)
    }

    @Test fun malformedOrderEntriesDoNotBlockRestoringTheRemainingLineup() {
        val saved = payload("teams" to "true", "order" to listOf("two", 1, "one", "two"))
        val teams = testProfiles("one", "two", "1")
        assertEquals(listOf("two", "one"), savedLineup(saved, true, teams, 3))
    }

    @Test fun aMatchCanContainAtMost256PlayersAcrossAllTeams() {
        val teams = List(9) { team("$it-", 32) }
        assertNull(lineupWarning("molkky", true, false, teams.take(8)))
        assertNotNull(lineupWarning("molkky", true, false, teams))
    }

    @Test fun migrationKeepsTeamOrderForApplyAndStartsAFreshCorkInTheDisplayedOrder() {
        val teams = testProfiles("ana", "bo", "cam")
        val migration = payload(
            "setups" to payload("cricket" to payload("teams" to "true", "legs" to "bestOf3", "cork" to "3")),
            "orders" to payload("cricket" to listOf("deleted", "cam", "ana", "bo"))
        )
        val saved = migratedSetups(migration).getValue("cricket")
        val game = payload("max" to 16, "maxLegsPerSet" to 7, "options" to listOf(
            choice("legs", "1", "bestOf3", "8"), choice("sets", "1", "bestOf3"),
            numberField("cork", 0..16, "0")
        ))
        val settings = setupOptions(game) { saved.optString(it) }
        assertEquals(mapOf("legs" to "bestOf3", "sets" to "1"), settings)
        val order = savedLineup(saved, true, teams, game.lineupLimit(settings))
        assertEquals(listOf("cam", "ana"), order)
        assertEquals(2, order.corkIndex("ana"))
        assertEquals(1, order.reversed().corkIndex("ana"))
        assertEquals(0, order.corkIndex("deleted"))
        assertEquals(0, listOf("ana").corkIndex("ana"))
        assertTrue(savedLineup(saved, false, teams, game.lineupLimit(settings)).isEmpty())
        val draft = mapOf("sets" to "bestOf3", "legs" to "8", "cork" to "1")
        assertEquals(mapOf("legs" to "8", "sets" to "1"), setupOptions(game, true, draft::get))
    }

    @Test fun switchingToSurprisesRemovesIncompatibleRulesAndAppliesTheExpansionLimit() {
        val game = payload("max" to 10, "surprisesMax" to 8, "options" to listOf(
            choice("expansion", "none", "surprises"),
            payload("id" to "passCards", "type" to "toggle", "value" to "false"),
            payload("id" to "variableRows", "type" to "toggle", "value" to "false")
        ))
        val settings = mutableMapOf("passCards" to "true", "variableRows" to "true", "expansion" to "none")
        assertEquals(10, game.lineupLimit(settings))
        val saved = settings + ("expansion" to "surprises")
        settings.chooseExpansion("surprises")
        assertEquals(setupOptions(game, read = saved::get), settings)
        assertEquals("false", settings["passCards"])
        assertEquals("false", settings["variableRows"])
        assertEquals(8, game.lineupLimit(settings))
        settings.chooseExpansion("none")
        assertEquals(10, game.lineupLimit(settings))
    }

    @Test fun yamsPresetsRestoreCustomScoresEvenWithAnIncompleteDraft() {
        val game = payload("options" to listOf(
            numberField("smallStraight", 1..1000, "30"), numberField("largeStraight", 1..1000, "40")
        ))
        val input = mapOf("smallStraight" to "", "largeStraight" to "55")
        val draft = setupOptions(game, true, input::get).toMutableMap()
        val custom = mutableMapOf<String, String>()
        assertEquals(StraightPreset.Custom, draft.straightPreset())
        assertFalse(valid(game.list("options"), draft))
        StraightPreset.Custom.changeTo(StraightPreset.Short, draft, custom)
        assertEquals(mapOf("smallStraight" to "25", "largeStraight" to "30"), draft)
        assertEquals(StraightPreset.Short, draft.straightPreset())
        StraightPreset.Short.changeTo(StraightPreset.Standard, draft, custom)
        assertEquals(StraightPreset.Standard, draft.straightPreset())
        StraightPreset.Standard.changeTo(StraightPreset.Custom, draft, custom)
        assertEquals(input, draft)
        // A favorite is not a draft. Invalid values fall back to the game defaults.
        assertEquals(input + ("smallStraight" to "30"), setupOptions(game, read = input::get))
    }
}
