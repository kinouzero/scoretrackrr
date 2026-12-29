package app.scoretrackrr.mobile

import androidx.compose.ui.unit.dp
import org.junit.Assert.*
import org.junit.Test
import java.time.YearMonth
import java.time.ZoneId

class LibraryTest {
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
    }
}
