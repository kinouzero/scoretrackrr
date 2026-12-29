package app.scoretrackrr.mobile

import org.junit.Assert.*
import org.junit.Test

class SetupTest {
    private fun team(prefix: String, size: Int) = payload("members" to List(size) { prefix + it })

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
