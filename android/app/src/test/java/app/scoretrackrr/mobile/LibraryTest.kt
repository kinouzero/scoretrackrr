package app.scoretrackrr.mobile

import androidx.compose.ui.unit.dp
import org.junit.Assert.*
import org.junit.Test
import java.time.YearMonth
import java.time.ZoneId

class LibraryTest {
    @Test fun historyKeepsExplicitRematchesOnTheLastVisibleLocalDay() {
        val zone = ZoneId.of("Europe/Paris")
        fun match(id: String, stamp: String, series: String = "") =
            payload("id" to id, "updatedAt" to stamp, "seriesId" to series, "playerNames" to "Ada, Ben")
        val newest = match("c", "2026-12-30T01:00:00.000Z", "a")
        val sameDay = match("b", "2026-12-29T23:30:00Z")
        val previous = match("a", "2026-12-29T21:00:00.000Z", "a")
        val days = historyDays(listOf(newest, sameDay, previous), zone)
        assertEquals(listOf(listOf("c", "a"), listOf("b")), days.values.single().map { group -> group.map { it.id } })
        assertEquals(listOf(30, 29), historyDays(listOf(sameDay, previous), zone).keys.map { it?.dayOfMonth })
    }

    @Test fun teamEditorPreservesPlayOrderAcrossRemovalAndReinsertion() {
        val players = indexedProfiles("ana", "bo", "cam")
        val lineup = teamLineup(listOf("cam", "missing", "ana", "cam", "bo"), players).map { it.id }
        assertEquals(listOf("cam", "ana", "bo"), lineup)
        val withoutAna = toggleMember(lineup, "ana", 3)
        assertEquals(listOf("cam", "bo"), withoutAna)
        val updated = toggleMember(withoutAna, "ana", 3)
        assertEquals(listOf("cam", "bo", "ana"), updated)
        assertEquals(updated, toggleMember(updated, "new", 3))
    }

    @Test fun favoriteLineupKeepsPlayingOrderWithoutMissingProfilesOrCrossingModes() {
        val saved = payload("teams" to true, "order" to listOf("two", "deleted", "two", "one", "three"))
        val profiles = testProfiles("one", "two", "three")
        assertEquals(listOf("two", "one"), savedLineup(saved, true, profiles, 2))
        assertTrue(savedLineup(saved, false, profiles, 3).isEmpty())
    }

    @Test fun keepNavigationClearOfScoringControlsOnShortAndNarrowWindows() {
        assertEquals(NavigationLayout.Bottom, navigationLayout(575.dp, 400.dp))
        assertEquals(NavigationLayout.Icons, navigationLayout(576.dp, 448.dp))
        assertEquals(NavigationLayout.Rail, navigationLayout(576.dp, 449.dp))
        assertEquals(NavigationLayout.Rail, navigationLayout(1119.dp, 800.dp))
        assertEquals(NavigationLayout.Top, navigationLayout(1120.dp, 800.dp))
        assertEquals(NavigationLayout.Icons, navigationLayout(1120.dp, 448.dp))
    }

    @Test fun shortcutsUseAvailableContentWidthAndReflowForLargerText() {
        assertEquals(2, shortcutColumns(292.dp, 1f))
        assertEquals(1, shortcutColumns(372.dp, 1.5f))
        assertEquals(4, shortcutColumns(668.dp, 1f))
        assertEquals(2, shortcutColumns(668.dp, 1.5f))
        assertEquals(4, shortcutColumns(1024.dp, 1.5f))
    }

    @Test fun theGameListReservesResumeForTheActiveMatchAndKeepsThreeOtherMatchesInOrder() {
        fun row(id: String, status: String) = payload("id" to id, "status" to status)
        val active = row("active", "in_progress")
        val others = listOf(row("one", "finished"), row("two", "paused"), row("three", "cancelled"),
            row("four", "finished"))
        val history = GameHistory(others.take(1) + active + others.drop(1))
        assertSame(active, history.active)
        assertEquals(others.take(3), history.recent)
        assertEquals(others.take(3), GameHistory(others).recent)
        val onlyActive = GameHistory(listOf(active))
        assertTrue(onlyActive.hasMatches)
        assertTrue(onlyActive.recent.isEmpty())
        assertFalse(GameHistory(emptyList()).hasMatches)
    }

    @Test fun lookupIncludesTeamMembersEvenWhenOnlyTheirTeamNameIsDisplayed() {
        val match = payload("name" to "Pétanque", "participants" to "Bleus · Rouges",
            "playerNames" to "Lucie Clément", "options" to "11 points", "status" to "paused")
        val view = payload("matches" to listOf(match))
        listOf(" petanque ", "bleus", "clement", "11 points").forEach {
            assertEquals(listOf(match), matchingMatches(view, it, "paused"))
        }
        assertTrue(matchingMatches(view, "Lucie", "finished").isEmpty())
    }

    @Test fun gameLookupSearchesNameCategoryAndDescriptionWithoutIgnoringFavorites() {
        val party = payload("name" to "Time’s Up", "kind" to "Ambiance", "description" to "Mimer en équipe",
            "favorite" to true)
        val yams = payload("name" to "Yams", "kind" to "Dés", "description" to "Relancer")
        val games = listOf(party, yams)
        listOf(" time's ", "ambiance", "equipe").forEach {
            assertEquals(listOf(party), matchingGames(games, it, true))
        }
        assertTrue(matchingGames(games, "des", true).isEmpty())
        assertEquals(listOf(yams), matchingGames(games, "des", false))
    }

    @Test fun onlyTheLastPlayedGameMovesAheadOfTheFilteredCatalog() {
        fun game(id: String, favorite: Boolean) = payload("id" to id, "name" to id, "favorite" to favorite)
        val games = listOf(game("azul", true), game("darts-practice", false), game("trio", true), game("yams", false))
        val history = GameHistory(listOf(
            payload("gameId" to "azul", "status" to "cancelled"),
            payload("gameId" to "yams", "status" to "paused", "updatedAt" to "1970-01-01T00:00:02.500Z"),
            payload("gameId" to "trio", "status" to "finished"),
        ))
        fun catalog(time: Long?, search: String = "", favorites: Boolean = false) =
            matchingGames(games, search, favorites, history.lastPlayed(time)).map { it.id }
        assertEquals(listOf("yams", "azul", "darts-practice", "trio"), catalog(null))
        assertEquals(listOf("yams", "azul", "darts-practice"), catalog(2500, "a"))
        assertEquals(listOf("darts-practice", "azul", "trio", "yams"), catalog(2501))
        assertEquals(listOf("azul", "trio"), catalog(2499, favorites = true))
        assertEquals(listOf("azul", "trio"), catalog(2501, favorites = true))
        assertEquals(listOf("yams"), catalog(2501, "y"))
        val cancelledOnly = GameHistory(listOf(payload("gameId" to "trio", "status" to "cancelled")))
        assertNull(cancelledOnly.lastPlayed(null))
        assertEquals("darts-practice", cancelledOnly.lastPlayed(2501))
        assertEquals(games, matchingGames(games, "", false, "unknown"))
    }

    @Test fun teamLookupFindsCurrentMembersAndIgnoresMissingProfiles() {
        val team = payload("name" to "Bleus", "members" to listOf("missing", "alice"))
        val teams = listOf(team)
        val names = mapOf("alice" to "Éloïse", "bob" to "Bob")
        assertEquals(teams, matchingProfiles(teams, " eloise ", names))
        assertTrue(matchingProfiles(teams, "bob", names).isEmpty())
        assertTrue(matchingProfiles(teams, "missing", names).isEmpty())
    }

    @Test fun profileLookupHandlesDiacriticsAndEmail() {
        val row = payload("name" to "Éloïse", "email" to "player@example.org")
        assertEquals(listOf(row), matchingProfiles(listOf(row), "eloise"))
        assertEquals(listOf(row), matchingProfiles(listOf(row), "PLAYER@"))
        assertEquals("ÉL", profileInitials("  Éloïse   Laurent Test"))
    }

    @Test fun theDrawRequiresAtLeastTwoWholeTeamsAndHonorsBothLimits() {
        assertTrue(validDraw(4, 2))
        assertTrue(validDraw(256, 8))
        assertTrue(validDraw(2, 1))
        assertFalse(validDraw(32, 32))
        assertFalse(validDraw(42, 4))
        assertFalse(validDraw(33, 1))
        assertFalse(validDraw(264, 12))
        assertFalse(validDraw(12, 0))
    }

    @Test fun seedTheOwnerOnlyForAnAvailableSeatAndPreserveExplicitLineups() {
        val people = listOf(payload("id" to "a"), payload("id" to "b"))
        assertEquals(listOf("a"), startingPlayers(emptyList(), false, "a", people, false))
        assertEquals(listOf("b"), startingPlayers(listOf("b"), false, "a", people, false))
        assertTrue(startingPlayers(emptyList(), false, "c", people, false).isEmpty())
        assertTrue(startingPlayers(emptyList(), false, "a", people, true).isEmpty())
        assertTrue(startingPlayers(listOf("team"), true, null, people, false).isEmpty())
    }

    @Test fun primaryProfileIsExplicitAndMustStillExistInTheLocalRoster() {
        val view = payload("players" to testProfiles("ana", "bo"))
        assertNull(view.resolvePrimaryPlayer(null))
        assertNull(view.resolvePrimaryPlayer(null, "ana", false))
        assertEquals("ana", view.resolvePrimaryPlayer(null, "ana", true))
        assertEquals("ana", view.resolvePrimaryPlayer("ana", "bo", false))
        assertEquals("bo", view.resolvePrimaryPlayer("ana", "bo", true))
        assertNull(view.resolvePrimaryPlayer("bo", "bo", false))
        val restored = payload("players" to testProfiles("ana"), "stats" to testProfiles("bo"))
        assertNull(restored.resolvePrimaryPlayer("bo"))
        assertEquals("ana", restored.resolvePrimaryPlayer("ana"))
    }

    @Test fun theUnrankedOwnerIsSelectableWithoutChangingStandingsOrGameAndTeamFilters() {
        val ranked = testProfiles("bo")
        val view = payload(
            "players" to testProfiles("ana", "bo"), "games" to listOf(payload("id" to "darts", "name" to "X01")),
            "stats" to ranked, "byGame" to payload("darts" to payload("stats" to ranked))
        )
        val empty = statsData(view, false, "", "ana", "ana")
        assertEquals("ana", empty.current?.id)
        assertSame(empty.current, empty.unrankedPrimary)
        assertEquals(ranked, empty.rows)
        assertNull(statsData(view, false, "", "", "ana").current)
        assertEquals("bo", statsData(view, false, "", "bo", "ana").current?.id)
        assertNull(statsData(view, true, "", "ana", "ana").current)
        assertNull(statsData(view, false, "darts", "ana", "ana").current)
        assertNull(statsData(view, false, "", "bo", "bo").unrankedPrimary)
        assertEquals("bo", statsData(view, false, "darts", "bo", "bo").current?.id)
    }

    @Test fun dartsReportsKeepTheSelectedPlayerFirstEvenWithoutRecordedThrows() {
        val alice = payload("id" to "alice", "name" to "Alice")
        val sam = payload("id" to "sam", "name" to "Sam")
        for (reports in listOf(listOf(sam), listOf(sam, alice))) {
            assertEquals(listOf("alice" to "Alice", "sam" to "Sam"), dartsReportChoices(reports, alice))
            assertEquals(reports.map { it.id to it.name }, dartsReportChoices(reports, null))
        }
    }

    @Test fun standingsKeepValidSelectionsAndClearIncompatibleFiltersAfterARefresh() {
        val alice = payload("id" to "alice")
        val sam = payload("id" to "sam")
        val game = payload("id" to "darts", "name" to "X01")
        fun view(id: String, player: org.json.JSONObject) = payload(
            "games" to listOf(game, payload("id" to "dice", "name" to "Dice")),
            "stats" to listOf(player), "byGame" to payload(id to payload("stats" to listOf(player)))
        )
        val original = view("darts", alice)
        val filtered = statsData(original, false, "darts", "alice")
        assertEquals("alice", filtered.current?.id)
        assertEquals("darts", filtered.gameId)
        assertNull(statsData(original, false, "darts", "sam").current)
        val replaced = statsData(view("dice", sam), false, "darts", "alice")
        assertNull(replaced.current)
        assertEquals("", replaced.gameId)
        assertEquals("sam", replaced.rows.single().id)
        val team = statsData(original, true, "darts", "alice")
        assertTrue(team.games.isEmpty() && team.rows.isEmpty())
        assertEquals("", team.gameId)
    }

    @Test fun monthlyChartFiltersByParticipantAndUsesLocalCalendarBoundaries() {
        val winner = payload("id" to "alice", "outcome" to "wins")
        val loser = payload("id" to "leo", "outcome" to "losses")
        val side = payload("id" to "blue", "outcome" to "wins")
        val matches = listOf(
            payload("gameId" to "darts", "gameName" to "X01", "date" to "2026-11-30T23:30:00Z",
                "players" to listOf(winner, loser), "teams" to listOf(side)),
            payload("gameId" to "yams", "gameName" to "Yams", "date" to "2026-09-11T04:05:00Z",
                "players" to listOf(loser)),
            payload("gameId" to "darts", "gameName" to "X01", "date" to "2025-12-01T04:05:00Z",
                "players" to listOf(winner, loser))
        )
        val zone = ZoneId.of("Europe/Paris")
        val now = YearMonth.of(2026, 12)
        val alice = activityCounts(matches, false, "", "alice", zone, now)
        assertEquals(2, alice.played)
        assertEquals(listOf(0,0,0,0,0,1), alice.months.values.toList())
        assertEquals(listOf(GameCount("darts", "X01", 2, 2)), alice.games)
        assertEquals(1, activityCounts(matches, true, "", "", zone, now).played)
        assertEquals(1, activityCounts(matches, false, "yams", "leo", zone, now).played)
        fun progress(period: Int, focus: YearMonth? = null) =
            activityCounts(matches, false, "", "leo", zone, now, period, focus)
        val year = progress(12)
        assertEquals(12, year.months.size)
        assertEquals(2, year.played)
        assertEquals(1, progress(3).played)
        val month = progress(12, now.minusMonths(3))
        assertEquals(year.months, month.months)
        assertEquals(listOf(GameCount("yams", "Yams", 1, 0)), month.games)
        assertTrue(progress(3, now.minusMonths(1)).games.isEmpty())
        assertEquals(1, progress(3, now.minusMonths(3)).played)
        assertEquals(1, activityCounts(matches, true, "", "blue", zone, now, 3, now).games.single().wins)
    }

    @Test fun gameDrilldownKeepsTheLocalMonthAcrossAMidnightClockChange() {
        fun result(game: String, date: String, outcome: String = "wins") =
            payload("gameId" to game, "gameName" to game, "date" to date,
                "players" to listOf(payload("id" to "alice", "outcome" to outcome)))
        val results = listOf(
            result("darts", "2023-09-01T04:30:00.000Z"),
            result("dice", "2023-10-01T04:15:00.000Z"),
            result("darts", "2023-10-02T04:00:00.000Z", "losses"),
            result("darts", "2023-11-01T03:30:00.000Z")
        )
        val zone = ZoneId.of("America/Asuncion")
        val now = YearMonth.of(2023, 10)
        val overview = activityCounts(results, false, "", "", zone, now, 3)
        val drilldown = activityCounts(results, false, "darts", "alice", zone, now, 3, overview.months.keys.last())
        assertEquals(listOf(0, 1, 2), overview.months.values.toList())
        assertEquals(3, overview.played)
        assertEquals(listOf(0, 1, 1), drilldown.months.values.toList())
        assertEquals(1, drilldown.played)
        assertEquals(0, drilldown.games.single().wins)
    }
}
