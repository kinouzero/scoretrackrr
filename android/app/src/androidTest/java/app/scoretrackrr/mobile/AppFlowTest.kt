package app.scoretrackrr.mobile

import android.content.Context
import android.content.res.Resources
import android.graphics.PixelFormat
import android.hardware.display.DisplayManager
import android.media.ImageReader
import android.os.Handler
import android.os.Looper
import androidx.annotation.StringRes
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.v2.createEmptyComposeRule
import androidx.test.core.app.ActivityScenario
import androidx.test.core.app.ApplicationProvider
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test

class AppFlowTest {
    @get:Rule val ui = createEmptyComposeRule()
    private val app get() = ApplicationProvider.getApplicationContext<TestApplication>()

    @After fun reset() = app.clearTestLibrary()

    private fun text(@StringRes id: Int, vararg args: Any) = app.getString(id, *args)

    private fun await(matcher: SemanticsMatcher): SemanticsNodeInteraction {
        ui.waitUntil(timeoutMillis = 15_000) {
            ui.onAllNodes(matcher).fetchSemanticsNodes().isNotEmpty()
        }
        return ui.onNode(matcher)
    }

    private fun pageItem(matcher: SemanticsMatcher): SemanticsNodeInteraction {
        ui.onNode(hasScrollToIndexAction()).performScrollToNode(matcher)
        return ui.onNode(matcher).performScrollTo().assertIsDisplayed()
    }

    private fun button(@StringRes id: Int) = hasText(text(id)) and hasClickAction()

    private fun assertFirstGame(name: String) {
        val prefix = text(R.string.favorite) + " · "
        await(hasContentDescription(prefix + name)).assertIsDisplayed()
        ui.onAllNodes(hasContentDescription(prefix, substring = true)).onFirst()
            .assertContentDescriptionEquals(prefix + name)
    }

    private fun section(@StringRes id: Int) =
        SemanticsMatcher.expectValue(SemanticsProperties.Role, Role.RadioButton) and button(id)

    private fun tab(label: String) =
        SemanticsMatcher.expectValue(SemanticsProperties.Role, Role.Tab) and
            (hasText(label) or hasContentDescription(label))

    private fun navigate(@StringRes id: Int) {
        val target = tab(text(id))
        await(target).assertIsDisplayed().performClick()
        await(target and isSelected()).assertIsDisplayed()
    }

    // Narrow windows show a category index. Wide windows keep the same controls in columns.
    private fun setting(@StringRes id: Int, resources: Resources = app.resources) {
        val back = hasText(resources.getString(R.string.back)) and hasClickAction()
        val language = hasText(resources.getString(R.string.language))
        await(hasScrollToIndexAction()).performScrollToIndex(0)
        if (ui.onAllNodes(back).fetchSemanticsNodes().isNotEmpty()) pageItem(back).performClick()
        await(language)
        val category = hasText(resources.getString(id))
        if (ui.onAllNodes(language and hasClickAction()).fetchSemanticsNodes().isNotEmpty()) {
            pageItem(category and hasClickAction()).performClick()
            await(back).assertIsDisplayed()
        }
        pageItem(category and !hasClickAction())
    }

    private fun launch(games: String = text(R.string.games), body: () -> Unit) {
        ActivityScenario.launch(MainActivity::class.java).use {
            await(tab(games)).assertIsDisplayed()
            body()
        }
    }

    @Test fun navigationAndFavoritesPersistAcrossRelaunch() {
        val star = hasContentDescription(text(R.string.favorite) + " · Mölkky")
        val filter = hasContentDescription(text(R.string.favorites))
        launch {
            // The final row must still be reachable above the bottom navigation bar.
            pageItem(hasText("Yams") and hasClickAction()).performClick()
            await(hasText(text(R.string.match_prepare, "Yams"))).assertIsDisplayed()
            navigate(R.string.games)
            pageItem(star).assertIsOff().performClick()
            await(star and isOn())
            pageItem(filter).performClick()
            await(filter and isOn())
            pageItem(star).assertIsOn()
            ui.onNodeWithText("421").assertDoesNotExist()
            ui.onNodeWithText("Yams").assertDoesNotExist()
            navigate(R.string.players)
            await(button(R.string.add_player)).assertIsDisplayed()
            navigate(R.string.stats)
            await(hasText(text(R.string.stats_empty))).assertIsDisplayed()
            navigate(R.string.matches)
            await(hasText(text(R.string.no_matches))).assertIsDisplayed()
            navigate(R.string.settings)
            await(hasText(text(R.string.language))).assertIsDisplayed()
            setting(R.string.drive)
            pageItem(button(R.string.drive_use)).assertIsEnabled()
            pageItem(hasText(text(R.string.drive_off)))
            setting(R.string.about)
            pageItem(button(R.string.about_guide)).assertIsEnabled()
            navigate(R.string.games)
            pageItem(filter).assertIsOn()
        }
        launch {
            pageItem(star).assertIsOn().performClick()
            await(star and isOff())
            pageItem(filter).performClick()
            await(hasText(text(R.string.games_empty))).assertIsDisplayed()
        }
    }

    @Test fun customAccentCanBeEditedCancelledAndRestored() {
        val picker = button(R.string.custom_color)
        val field = hasSetTextAction() and hasAnyAncestor(isDialog())
        launch {
            navigate(R.string.settings)
            setting(R.string.appearance)
            pageItem(picker).performClick()
            await(field).performTextReplacement("abc")
            await(button(R.string.confirm)).assertIsNotEnabled()
            await(field).performTextReplacement("#0c357f")
            await(button(R.string.confirm)).assertIsEnabled().performClick()
            pageItem(picker).assert(hasText("#0C357F")).performClick()
            await(field).performTextReplacement("ffeeff")
            await(button(R.string.cancel)).performClick()
        }
        launch {
            navigate(R.string.settings)
            setting(R.string.appearance)
            pageItem(picker).assert(hasText("#0C357F"))
        }
    }

    @Test fun importLocalPackWithDeviceDecoder() {
        val root = java.io.File(app.noBackupFilesDir, "pack-test")
        try {
            val library = SoundPacks(root)
            val bytes = app.assets.open("sitcom/triple.wav").use { it.readBytes() }
            val pack = library.replace("triple", listOf("wav" to bytes), null, "Test")
            assertEquals(pack, library.list().single())
            assertTrue(runCatching {
                library.replace("triple", listOf("wav" to bytes.copyOf(14)), pack, pack.name)
            }.isFailure)
            assertEquals(pack, library.list().single())
        } finally {
            root.deleteRecursively()
        }
    }

    @Test fun searchLongChoicesWithoutLosingThePreviousSelection() {
        launch {
            navigate(R.string.settings)
            setting(R.string.settings_sound_title)
            pageItem(button(R.string.pack_settings)).performClick()
            val games = hasContentDescription(text(R.string.pack_game))
            val search = hasContentDescription(text(R.string.search)) and hasSetTextAction()
            pageItem(games).performClick()
            await(search).performTextReplacement("no match")
            await(hasText(text(R.string.none_found))).assertIsDisplayed()
            await(search).performTextReplacement("molkky")
            await(hasText("Mölkky") and hasClickAction()).performClick()
            await(games and hasStateDescription("Mölkky")).performClick()
            await(search).assert(hasText(""))
            await(hasContentDescription(text(R.string.close)) and hasAnyAncestor(isDialog())).performClick()
            await(games and hasStateDescription("Mölkky")).assertIsDisplayed()
        }
    }

    @Test fun localSoundPackSurvivesRelaunch() {
        val pack = hasContentDescription(text(R.string.pack_label))
        fun openPacks() {
            navigate(R.string.settings)
            setting(R.string.settings_sound_title)
            pageItem(button(R.string.pack_settings)).performClick()
            await(pack)
        }
        launch {
            openPacks()
            pageItem(pack).performClick()
            await(button(R.string.pack_fun)).performClick()
            pageItem(button(R.string.preview_sitcom)).performClick()
        }
        launch {
            openPacks()
            pageItem(pack).assert(hasText(text(R.string.pack_fun)))
            pageItem(pack).performClick()
            await(button(R.string.pack_default)).performClick()
        }
    }

    @Test fun soundStyleAndAccentSurviveRelaunch() {
        val color = hasContentDescription(text(R.string.accent_cyan))
        val gameTheme = hasContentDescription(text(R.string.game_theme))
        val sound = hasContentDescription(text(R.string.sound_style))
        launch {
            navigate(R.string.settings)
            setting(R.string.appearance)
            pageItem(color).performClick()
            pageItem(gameTheme).performClick()
            await(button(R.string.theme_lagoon)).performClick()
            setting(R.string.settings_sound_title)
            pageItem(sound).performClick()
            await(button(R.string.sound_sitcom)).performClick()
            pageItem(hasText(text(R.string.quote_rotation))).assertIsDisplayed()
            for (preview in listOf(R.string.lab_triple, R.string.sound_miss, R.string.sound_bust, R.string.sound_turn)) {
                pageItem(button(R.string.preview_sitcom)).performClick()
                await(button(preview)).performScrollTo().assertIsDisplayed().performClick()
            }
            pageItem(sound).performClick()
            await(button(R.string.sound_crystal)).performClick()
            pageItem(button(R.string.preview_triple)).performClick()
            setting(R.string.live_title)
            pageItem(button(R.string.live_voice)).assertIsDisplayed()
        }
        launch {
            navigate(R.string.settings)
            setting(R.string.appearance)
            pageItem(color).assertIsSelected()
            pageItem(gameTheme).assert(hasStateDescription(text(R.string.theme_lagoon)))
            setting(R.string.settings_sound_title)
            pageItem(sound).assert(hasStateDescription(text(R.string.sound_crystal)))
            pageItem(button(R.string.settings_darts_sound)).performClick()
            ui.onNode(sound).assertDoesNotExist()
        }
    }

    @Test fun audioIsSeparateFromDiagnostics() {
        launch {
            navigate(R.string.settings)
            setting(R.string.settings_sound_title)
            pageItem(button(R.string.pack_settings)).assertIsDisplayed()
            pageItem(button(R.string.silent_mode)).performClick()
            ui.onNode(hasContentDescription(text(R.string.sound_style))).assertDoesNotExist()
            pageItem(button(R.string.silent_mode)).performClick()
            setting(R.string.settings_darts_title)
            pageItem(button(R.string.diag_title)).assertIsDisplayed()
        }
    }

    @Test fun changingLanguageAndThemeUpdatesNavigationAndSurvivesRelaunch() {
        val french = app.resources.configuration.locales[0].language != "fr"
        val other = app.matchResources(if (french) "fr" else "en")
        val otherGames = other.getString(R.string.games)
        val language = text(if (french) R.string.french else R.string.english)
        launch {
            navigate(R.string.settings)
            setting(R.string.appearance)
            pageItem(hasContentDescription(text(R.string.theme_label))).performClick()
            await(button(R.string.dark)).performClick()
            await(hasContentDescription(text(R.string.theme_label)) and hasStateDescription(text(R.string.dark)))
            setting(R.string.language)
            pageItem(hasContentDescription(text(R.string.language_label))).performClick()
            await(hasText(language) and hasClickAction()).performClick()
            await(tab(otherGames)).assertIsDisplayed()
        }
        launch(otherGames) {
            await(tab(other.getString(R.string.settings))).performClick()
            setting(R.string.appearance, other)
            val theme = hasContentDescription(other.getString(R.string.theme_label))
            pageItem(theme).assert(hasStateDescription(other.getString(R.string.dark)))
            await(tab(other.getString(R.string.players))).performClick()
            await(hasText(other.getString(R.string.add_player)) and hasClickAction()).performClick()
            profileFields(other)
        }
    }

    private fun profileFields(resources: Resources): SemanticsNodeInteraction {
        val name = resources.getString(R.string.players_name)
        val email = resources.getString(R.string.players_email)
        // A visible heading alone does not identify which editable field is focused.
        await(hasSetTextAction() and hasContentDescription(email))
            .assertContentDescriptionEquals(email).assertIsDisplayed()
        val checkbox = SemanticsMatcher.expectValue(SemanticsProperties.Role, Role.Checkbox)
        // Only the color swatches use checkboxes.
        ui.onAllNodes(checkbox and hasAnyAncestor(isDialog()))
            .assertAll(hasContentDescription(resources.getString(R.string.players_color), substring = true))
        return await(hasSetTextAction() and hasContentDescription(name))
            .assertContentDescriptionEquals(name).assertIsDisplayed()
    }

    private fun addPlayer(name: String) {
        await(button(R.string.add_player)).performClick()
        val save = await(button(R.string.players_save)).assertIsNotEnabled()
        profileFields(app.resources).performTextReplacement(name)
        save.assertIsEnabled().performClick()
        await(hasContentDescription(text(R.string.score_change, name))).assertIsDisplayed()
    }

    @Test fun emptyRosterSearchCanBeResetWithoutChangingTheSelectedList() {
        launch {
            navigate(R.string.players)
            addPlayer("Ada")
            val players = section(R.string.players)
            await(players).assertIsSelected()
            val search = hasSetTextAction() and hasContentDescription(text(R.string.roster_search))
            await(search).performTextReplacement("no match")
            pageItem(button(R.string.reset_filters)).performClick()
            await(hasContentDescription(text(R.string.score_change, "Ada"))).assertIsDisplayed()
            await(players).assertIsSelected()
            await(section(R.string.teams)).assertIsNotSelected().performClick()
            await(section(R.string.teams)).assertIsSelected()
            await(button(R.string.teams_add)).assertIsDisplayed()
            await(section(R.string.directory_groups)).performScrollTo().performClick()
            await(section(R.string.directory_groups)).assertIsSelected()
            await(button(R.string.club_add)).assertIsDisplayed()
            await(players).performScrollTo().performClick()
            await(hasContentDescription(text(R.string.score_change, "Ada"))).assertIsDisplayed()
        }
    }

    @Test fun primaryProfileDefaultsToMyStatsAndRespectsManualSelectionAcrossTabs() {
        val owner = hasText(text(R.string.players_me))
        val player = hasContentDescription(text(R.string.player))
        fun toggleProfile() = await(button(R.string.players_primary)).performScrollTo().performClick()
        fun save(name: String) {
            await(button(R.string.players_save)).performClick()
            await(owner and hasText(name)).assertIsDisplayed()
            ui.onAllNodes(owner).assertCountEquals(1)
        }
        fun checkStats(name: String) {
            pageItem(player and hasStateDescription(name))
            pageItem(hasText(text(R.string.stats_empty_player, name)))
        }
        launch {
            navigate(R.string.players)
            await(button(R.string.add_player)).performClick()
            profileFields(app.resources).performTextReplacement("Ada")
            toggleProfile()
            save("Ada")
            addPlayer("Ben")
            navigate(R.string.stats)
            checkStats("Ada")
            pageItem(section(R.string.stats_overview)).assertIsSelected()
            for (id in listOf(R.string.stats_opponents, R.string.stats_progress, R.string.stats_overview)) {
                pageItem(section(id)).performClick()
                await(section(id)).assertIsSelected()
                checkStats("Ada")
            }
            pageItem(button(R.string.stats_ranking)).performClick()
            val allPlayers = player and hasStateDescription(text(R.string.stats_all_players))
            await(allPlayers)
            navigate(R.string.games)
            navigate(R.string.stats)
            await(allPlayers).assertIsDisplayed()
        }
        launch {
            navigate(R.string.stats)
            checkStats("Ada")
            navigate(R.string.players)
            val edit = hasContentDescription(text(R.string.score_change, "Ben"))
            await(edit).performClick()
            toggleProfile()
            await(button(R.string.cancel)).performClick()
            await(owner and hasText("Ada"))
            await(edit).performClick()
            toggleProfile()
            save("Ben")
            navigate(R.string.stats)
            checkStats("Ben")
            pageItem(section(R.string.teams)).performClick()
            await(hasText(text(R.string.stats_no_teams)))
            pageItem(section(R.string.players)).performClick()
            checkStats("Ben")
            navigate(R.string.players)
            await(hasContentDescription(text(R.string.score_delete, "Ben"))).performClick()
            await(button(R.string.confirm)).performClick()
            ui.waitUntil(timeoutMillis = 15_000) { ui.onAllNodes(owner).fetchSemanticsNodes().isEmpty() }
            navigate(R.string.stats)
            await(hasText(text(R.string.stats_empty_hint))).assertIsDisplayed()
        }
    }

    @Test fun mergingThePrimaryPlayerPreservesThePersonalGoalAfterRelaunch() {
        launch {
            navigate(R.string.players)
            await(button(R.string.add_player)).performClick()
            profileFields(app.resources).performTextReplacement("Ada")
            await(button(R.string.players_primary)).performScrollTo().performClick()
            await(button(R.string.players_save)).performClick()
            await(hasText(text(R.string.players_me)) and hasText("Ada"))
            addPlayer("Adele")
            navigate(R.string.stats)
            pageItem(button(R.string.me_progress)).performClick()
            pageItem(hasContentDescription(text(R.string.me_goal) + " +")).performClick()
            await(hasText("0 / 11"))
            navigate(R.string.players)
            pageItem(button(R.string.select)).performClick()
            for (name in listOf("Ada", "Adele")) pageItem(hasText(name) and hasClickAction()).performClick()
            pageItem(section(R.string.players)).performClick()
            pageItem(hasText(text(R.string.selection_count, 2))).assertIsDisplayed()
            pageItem(button(R.string.me_merge)).performClick()
            await(hasContentDescription(text(R.string.me_keep))).performClick()
            await(hasText("Adele") and hasClickAction() and hasAnyAncestor(isPopup())).performClick()
            await(button(R.string.me_merge) and isEnabled() and hasAnyAncestor(isDialog())).performClick()
            await(button(R.string.confirm)).performClick()
            await(hasText(text(R.string.players_me)) and hasText("Adele"))
        }
        launch {
            navigate(R.string.stats)
            pageItem(button(R.string.me_progress)).performClick()
            pageItem(hasText("0 / 11"))
        }
    }

    @Test fun emailIsOptionalAndOnlyEnablesGravatarForAValidAddress() {
        val address = "ada@example.test"
        val email = hasSetTextAction() and hasContentDescription(text(R.string.players_email))
        val gravatar = button(R.string.load_gravatar)
        val red = hasContentDescription(text(R.string.accent_red), substring = true) and
            hasContentDescription(text(R.string.players_color), substring = true)
        val edit = hasContentDescription(text(R.string.score_change, "Ada"))
        fun save() {
            await(button(R.string.players_save)).assertIsEnabled().performClick()
            ui.waitUntil(timeoutMillis = 15_000) { ui.onAllNodes(isDialog()).fetchSemanticsNodes().isEmpty() }
        }
        launch {
            navigate(R.string.players)
            addPlayer("Ada")
            await(edit).performClick()
            await(email).assertTextEquals("").performTextReplacement("ada")
            ui.onNode(gravatar).assertDoesNotExist()
            await(email).performTextReplacement(address)
            await(gravatar).assertIsEnabled()
            await(red).performScrollTo().assertIsOff().performClick()
            await(red and isOn())
            save()
            await(edit).performClick()
            await(red).performScrollTo().assertIsOn()
            await(gravatar).performScrollTo().assertIsDisplayed().assertIsEnabled()
            await(email).performScrollTo()
            await(email).assertTextEquals(address).performTextClearance()
            ui.onNode(gravatar).assertDoesNotExist()
            save()
            await(edit).performClick()
            await(email).assertTextEquals("")
            await(red).assertIsOn()
            await(button(R.string.change_photo)).performScrollTo().assertIsDisplayed().assertIsEnabled()
        }
    }

    private fun createTeam(name: String, players: List<String>) {
        await(section(R.string.teams)).performClick()
        await(button(R.string.teams_add)).performClick()
        val field = hasSetTextAction() and hasContentDescription(text(R.string.teams_name))
        await(field).performTextReplacement(name)
        val save = await(button(R.string.teams_save)).assertIsNotEnabled()
        for ((index, person) in players.withIndex()) {
            await(hasText(person) and hasClickAction()).performScrollTo().assertIsDisplayed().performClick()
            await(hasText(text(R.string.selection_count, index + 1)))
            await(hasContentDescription(text(R.string.match_remove, person)))
        }
        save.assertIsEnabled().performClick()
        val team = await(hasContentDescription(text(R.string.score_change, name))).assertIsDisplayed()
        for (person in players) team.assert(hasText(person))
    }

    @Test fun teamDrawIncludesOnlyExplicitlySelectedPlayers() {
        fun member(name: String) = await(hasText(name) and hasAnyAncestor(isDialog()) and hasClickAction())
        launch {
            navigate(R.string.players)
            await(button(R.string.add_player)).performClick()
            profileFields(app.resources).performTextReplacement("Ada")
            await(button(R.string.players_primary)).performScrollTo().performClick()
            await(button(R.string.players_save)).performClick()
            await(hasText(text(R.string.players_me)) and hasText("Ada"))
            addPlayer("Ben")
            addPlayer("Cara")

            pageItem(button(R.string.select)).performClick()
            for (name in listOf("Ben", "Cara")) pageItem(hasText(name) and hasClickAction()).performClick()
            pageItem(button(R.string.players_distribute_teams_short)).performClick()
            member("Ada").assertIsOff()
            member("Ben").assertIsOn()
            member("Cara").assertIsOn()
            await(hasContentDescription(text(R.string.cancel)) and hasAnyAncestor(isDialog())).performClick()

            pageItem(section(R.string.teams)).performClick()
            pageItem(button(R.string.teams_random)).performClick()
            for (name in listOf("Ada", "Ben", "Cara")) member(name).assertIsOff()
            await(hasText(text(R.string.selection_count, 0))).assertIsDisplayed()
            val draw = await(button(R.string.teams_draw)).assertIsNotEnabled()
            val save = ui.onNode(button(R.string.teams_save_batch))
            save.assertDoesNotExist()
            await(hasContentDescription(text(R.string.teams_team_size))).performScrollTo().performClick()
            await(hasText("1") and hasAnyAncestor(isPopup())).performClick()
            member("Ben").performScrollTo().performClick()
            member("Cara").performClick()
            await(hasText(text(R.string.selection_count, 2))).assertIsDisplayed()
            draw.assertIsEnabled().assertIsDisplayed().performClick()
            await(hasText(text(R.string.teams_preview))).assertIsDisplayed()
            save.assertIsEnabled()
            draw.assertDoesNotExist()
            await(button(R.string.shuffle)).performClick()
            for (name in listOf("Ben", "Cara")) {
                await(hasText(name) and hasAnyAncestor(isDialog())).performScrollTo().assertIsDisplayed()
            }
            await(button(R.string.play_attendees)).performScrollTo().performClick()
            member("Cara").assertIsOn().performScrollTo().performClick()
            draw.assertIsNotEnabled()
            save.assertDoesNotExist()
            ui.onNode(hasText(text(R.string.teams_preview))).assertDoesNotExist()
            member("Ada").performClick()
            draw.assertIsDisplayed().performClick()
            val first = await(hasContentDescription(text(R.string.teams_generated_label, 1)) and hasSetTextAction())
            first.performTextClearance()
            save.assertIsNotEnabled()
            first.performTextReplacement(text(R.string.teams_generated_name, 1))
            save.assertIsEnabled().performClick()
            for (index in 1..2) {
                val team = text(R.string.teams_generated_name, index)
                await(hasContentDescription(text(R.string.score_change, team))).assert(!hasText("Cara"))
            }
            for (name in listOf("Ada", "Ben")) ui.onAllNodes(hasText(name)).assertCountEquals(1)
        }
    }

    @Test fun dartsPracticeIsSearchableAndCanBeSavedWithoutCreatingAMatch() {
        val search = hasContentDescription(text(R.string.me_search)) and hasSetTextAction()
        val star = hasContentDescription(text(R.string.favorite) + " · " + text(R.string.lab_title))
        val favorites = hasContentDescription(text(R.string.favorites))
        launch {
            await(search).performTextReplacement(text(R.string.lab_title).searchKey())
            pageItem(star).assertIsOff().performClick()
            await(star and isOn())
        }
        launch {
            await(favorites).performClick()
            await(favorites and isOn())
            await(star).assertIsOn()
            pageItem(button(R.string.lab_title)).performClick()
            await(button(R.string.lab_start))
            await(button(R.string.back)).performClick()
            await(favorites and isOn())
            assertNull(lastDartsPractice(app))
            pageItem(star).performClick()
            await(hasText(text(R.string.games_empty)))
            navigate(R.string.matches)
            await(hasText(text(R.string.no_matches))).assertIsDisplayed()
        }
    }

    @Test fun targetPracticeScoresOnlyTheSelectedRing() {
        launch {
            pageItem(button(R.string.lab_title)).performClick()
            await(hasContentDescription(text(R.string.lab_challenge))).performClick()
            await(button(R.string.lab_targets)).performClick()
            pageItem(button(R.string.lab_start)).assertIsNotEnabled()
            pageItem(button(R.string.lab_double)).performClick()
            val twenty = hasText("20") and hasClickAction()
            pageItem(twenty).performClick()
            pageItem(button(R.string.lab_start)).performClick()
            await(hasText("D20", substring = true))
            pageItem(twenty).performClick()
            pageItem(button(R.string.lab_single)).performClick()
            pageItem(twenty).performClick()
            pageItem(button(R.string.lab_miss)).performClick()
            await(hasText(text(R.string.lab_finished)))
            await(hasText("1/3"))
        }
    }

    @Test fun practiceFollowsThrowsOnAnAttachedDisplayAndClearsOnExit() {
        app.getSharedPreferences("preferences", Context.MODE_PRIVATE).edit()
            .putBoolean(LiveOption.Screen.key, true).apply()
        val manager = app.getSystemService(DisplayManager::class.java)
        launch {
            pageItem(button(R.string.lab_title)).performClick()
            pageItem(button(R.string.lab_start)).performClick()
            await(hasText("0/21"))
            ImageReader.newInstance(960, 540, PixelFormat.RGBA_8888, 2).use { frames ->
                frames.setOnImageAvailableListener({ it.acquireLatestImage()?.close() }, Handler(Looper.getMainLooper()))
                val display = checkNotNull(manager.createVirtualDisplay("Practice", 960, 540, 160, frames.surface,
                    DisplayManager.VIRTUAL_DISPLAY_FLAG_PRESENTATION or DisplayManager.VIRTUAL_DISPLAY_FLAG_OWN_CONTENT_ONLY))
                try {
                    fun both(score: String) = ui.waitUntil(timeoutMillis = 15_000) {
                        ui.onAllNodes(hasText(score)).fetchSemanticsNodes().size == 2
                    }
                    both("0/21")
                    pageItem(hasText("1") and hasClickAction()).performClick()
                    both("1/21")
                    pageItem(button(R.string.back)).performClick()
                    await(tab(text(R.string.games))).assertIsDisplayed()
                    ui.onNode(hasText("1/21")).assertDoesNotExist()
                } finally {
                    display.release()
                }
            }
        }
    }

    @Test fun shanghaiRecordsPracticeHistory() {
        launch {
            pageItem(button(R.string.lab_title)).performClick()
            await(hasContentDescription(text(R.string.lab_challenge))).performClick()
            await(button(R.string.lab_shanghai)).performClick()
            pageItem(button(R.string.lab_start)).performClick()
            val one = hasText("1") and hasClickAction()
            await(one).performScrollTo().performClick()
            pageItem(button(R.string.lab_double)).performClick()
            pageItem(one).performClick()
            pageItem(button(R.string.lab_triple)).performClick()
            pageItem(one).performClick()
            await(hasText(text(R.string.lab_finished)))
            pageItem(button(R.string.lab_finish)).performClick()
            await(button(R.string.lab_start))
            pageItem(hasText(text(R.string.lab_history)))
            pageItem(hasText(text(R.string.lab_sessions) + " · 1") and hasClickAction()).performClick()
        }
    }

    @Test fun dartsReportsKeepTheCurrentPracticeSession() {
        launch {
            pageItem(button(R.string.lab_title)).performClick()
            await(hasContentDescription(text(R.string.lab_challenge))).performClick()
            await(button(R.string.lab_bobs27)).performClick()
            pageItem(button(R.string.lab_start)).performClick()
            await(hasText("27"))
            val started = requireNotNull(lastDartsPractice(app))
            pageItem(hasText("1") and hasClickAction()).performClick()
            await(hasText("29"))
            val thrown = requireNotNull(lastDartsPractice(app))
            assertTrue(thrown > started)
            pageItem(button(R.string.back)).performClick()
            navigate(R.string.stats)
            pageItem(button(R.string.lab_darts)).performClick()
            await(hasText(text(R.string.lab_empty))).assertIsDisplayed()
            await(hasContentDescription(text(R.string.back))).performClick()
            navigate(R.string.games)
            assertFirstGame(text(R.string.lab_title))
            pageItem(button(R.string.lab_title)).performClick()
            await(hasText("29")).assertIsDisplayed()
            assertEquals(thrown, lastDartsPractice(app))
            pageItem(button(R.string.lab_undo)).performClick()
            await(hasText("27"))
            assertTrue(requireNotNull(lastDartsPractice(app)) > thrown)
        }
        launch { assertFirstGame(text(R.string.lab_title)) }
    }

    @Test fun firstEventOpensCreationAndLaterEventsUseTheList() {
        val name = hasSetTextAction() and hasContentDescription(text(R.string.event_name))
        val back = hasContentDescription(text(R.string.back))
        val save = button(R.string.event_save) or hasContentDescription(text(R.string.event_save))
        val format = hasContentDescription(text(R.string.event_format))
        val game = hasContentDescription(text(R.string.stats_game))
        val players = listOf("Camille", "Benjamin")
        val night = text(R.string.event_night) + " 42"
        fun deleteEvent() {
            pageItem(button(R.string.event_delete)).performClick()
            await(button(R.string.confirm)).performClick()
        }
        launch {
            pageItem(button(R.string.event_all)).performClick()
            await(name).assertIsDisplayed()
            await(back).performClick()
            await(button(R.string.event_all))
            navigate(R.string.players)
            players.forEach(::addPlayer)
            navigate(R.string.games)
            pageItem(button(R.string.event_all)).performClick()
            for (type in listOf(R.string.event_night, R.string.event_league, R.string.event_championship)) {
                if (type != R.string.event_night) await(button(R.string.event_new)).performClick()
                val title = text(type) + " 42"
                await(name).performClick().performTextReplacement(title)
                ui.onNode(name).performImeAction()
                if (type != R.string.event_night) {
                    pageItem(format).performClick()
                    await(button(type)).performClick()
                    pageItem(game)
                } else ui.onNode(game).assertDoesNotExist()
                await(save).assertIsNotEnabled()
                for (person in players) {
                    pageItem(hasText(person) and hasClickAction()).performClick()
                    pageItem(hasContentDescription(text(R.string.match_remove, person)))
                }
                pageItem(button(R.string.shuffle)).performClick()
                pageItem(name).assert(hasText(title))
                await(save).assertIsDisplayed().assertIsEnabled().performClick()
                await(hasText(title) and !hasSetTextAction()).assertIsDisplayed()
                if (type == R.string.event_championship) {
                    pageItem(hasText(text(R.string.event_schedule), substring = true))
                }
                if (type == R.string.event_night) await(back).performClick() else deleteEvent()
            }
            await(hasText(night) and hasClickAction()).performClick()
            await(hasText(night) and !hasClickAction())
            pageItem(button(R.string.event_vote_start)).performClick()
            for (person in 1..2) {
                val ballot = hasContentDescription(text(R.string.event_vote) + " " + person + " / 2")
                await(ballot)
                await(hasText(text(R.string.event_vote_confirm))).assertIsNotEnabled()
                pageItem(ballot).performClick()
                await(hasText("421") and hasClickAction()).performClick()
                pageItem(button(R.string.event_vote_confirm)).assertIsEnabled().performClick()
            }
            await(hasText(text(R.string.event_votes)))
            pageItem(hasText(text(R.string.event_play) + " · 421") and hasClickAction())
            deleteEvent()
            await(button(R.string.event_all)).assertIsDisplayed()
        }
    }

    private fun startMatch(game: String, suspense: Boolean = false) {
        navigate(R.string.players)
        addPlayer("Ada")
        addPlayer("Ben")
        navigate(R.string.games)
        pageItem(hasText(game) and hasClickAction()).performClick()
        if (suspense) {
            pageItem(button(R.string.match_setup)).performClick()
            pageItem(hasText("Suspense mode · hide totals") and hasClickAction()).performClick()
            pageItem(button(R.string.match_setup)).performClick()
        }
        for (name in listOf("Ada", "Ben")) {
            pageItem(hasText(name) and hasClickAction()).performClick()
            await(hasContentDescription(text(R.string.match_remove, name)))
        }
        await(button(R.string.match_create) and isEnabled()).performClick()
    }

    @Test fun quickDartRecordsTheSectorOnceAndResetsTheMultiplier() {
        launch {
            startMatch("X01")
            pageItem(button(R.string.match_quick_entry)).performClick()
            pageItem(hasText("Triple") and hasClickAction()).performClick()
            pageItem(hasText("Bull (25)") and hasClickAction()).assertIsNotEnabled()
            pageItem(hasText("20") and hasClickAction()).performClick()
            await(hasText("241"))
            pageItem(hasText("Single") and hasClickAction()).assertIsSelected()
            pageItem(hasText("19") and hasClickAction()).performClick()
            await(hasText("222"))
            await(button(R.string.undo)).assertIsDisplayed().performClick()
            await(hasText("241"))
            val pinnedDart = hasClickAction() and !hasAnyAncestor(hasScrollToIndexAction())
            await(hasText("T20") and pinnedDart).assertIsDisplayed().performClick()
            await(hasText("Double") and hasClickAction() and hasAnyAncestor(isDialog())).performScrollTo().performClick()
            await(button(R.string.correction_save) and isEnabled()).performClick()
            await(hasText("261"))
            await(hasText("D20") and pinnedDart).assertIsDisplayed()
        }
    }

    @Test fun searchRestoresTheNamedSetupAndItsLineup() {
        launch {
            navigate(R.string.players)
            addPlayer("Ada")
            addPlayer("Ben")
            navigate(R.string.games)
            pageItem(hasText("Qwixx") and hasClickAction()).performClick()
            for (name in listOf("Ada", "Ben")) pageItem(hasText(name) and hasClickAction()).performClick()
            await(hasContentDescription(text(R.string.match_save_setup)) and isEnabled()).performClick()
            await(hasSetTextAction() and hasAnyAncestor(isDialog())).performTextReplacement("Midweek")
            await(button(R.string.event_save) and isEnabled()).performClick()
            navigate(R.string.games)
        }
        launch {
            pageItem(hasSetTextAction()).performTextReplacement("Midweek")
            pageItem(hasText("Midweek · Qwixx") and hasClickAction()).performClick()
            await(button(R.string.match_create) and isEnabled()).assertIsDisplayed()
            for (name in listOf("Ada", "Ben"))
                pageItem(hasContentDescription(text(R.string.match_remove, name)))
        }
    }

    @Test fun favoritesShortcutResetsAnAlreadyOpenCatalog() {
        ActivityScenario.launch(MainActivity::class.java).use { activity ->
            await(tab(text(R.string.games)))
            for (name in listOf("421", "Mölkky")) {
                val star = hasContentDescription(text(R.string.favorite) + " · " + name)
                pageItem(star).assertIsOff().performClick()
                await(star and isOn())
            }
            val search = hasSetTextAction()
            pageItem(search).performTextReplacement("Yams")
            await(hasText("Yams") and hasClickAction())
            activity.onActivity {
                it.startActivity(android.content.Intent(it, MainActivity::class.java)
                    .setAction("xyz.scoretrackrr.kinou.OPEN_FAVORITES")
                    .addFlags(android.content.Intent.FLAG_ACTIVITY_SINGLE_TOP))
            }
            await(hasContentDescription(text(R.string.favorites)) and isOn()).assertIsDisplayed()
            pageItem(hasText("421") and hasClickAction())
            pageItem(hasText("Mölkky") and hasClickAction())
            ui.onNode(hasText("Yams")).assertDoesNotExist()
        }
    }

    @Test fun practiceShortcutOpensTrainingWithoutCreatingAMatch() {
        val intent = android.content.Intent(app, MainActivity::class.java).setAction("xyz.scoretrackrr.kinou.OPEN_PRACTICE")
        ActivityScenario.launch<MainActivity>(intent).use { scenario ->
            await(hasContentDescription(text(R.string.lab_challenge))).assertExists()
            ui.onNode(tab(text(R.string.games))).assertDoesNotExist()
            pageItem(button(R.string.lab_start)).performClick()
            await(hasText("0/21"))
            scenario.onActivity { it.onBackPressedDispatcher.onBackPressed() }
            await(hasText(text(R.string.lab_leave))).assertIsDisplayed()
            await(button(R.string.cancel)).performClick()
            pageItem(hasText("1") and hasClickAction()).performClick()
            await(hasText("1/21"))
            pageItem(button(R.string.back)).performClick()
            navigate(R.string.matches)
            await(hasText(text(R.string.no_matches))).assertIsDisplayed()
        }
    }

    @Test fun suspenseRevealsRankingFromLastToFirst() {
        launch {
            startMatch("6 nimmt!", suspense = true)
            pageItem(hasText(text(R.string.totals_hidden)))
            pageItem(hasSetTextAction() and hasContentDescription("Ada", substring = true))
                .performClick().apply {
                    performTextReplacement("70")
                    performImeAction()
                }
            await(isFocused() and hasContentDescription("Ben", substring = true))
                .apply {
                    performTextReplacement("4")
                    performImeAction()
                }
            await(hasText("Record penalties") and hasClickAction()).performClick()
            await(button(R.string.reveal_place)).performClick()
            await(hasText("#2 Ada"))
            ui.onNode(button(R.string.rematch)).assertDoesNotExist()
            await(button(R.string.reveal_winners)).performClick()
            pageItem(button(R.string.rematch))

            // A correction can reopen the match. The next finish must hide the podium again.
            fun correctPenalty(sequence: Int, penalty: String) {
                pageItem(hasContentDescription(text(R.string.correction_title, sequence))).performClick()
                await(hasSetTextAction() and hasContentDescription("Ada", substring = true))
                    .performTextReplacement(penalty)
                await(button(R.string.correction_save) and isEnabled()).performClick()
            }
            correctPenalty(3, "50")
            await(hasText(text(R.string.totals_hidden)))
            correctPenalty(4, "80")
            await(button(R.string.reveal_place)).assertIsDisplayed()
            ui.onNode(button(R.string.rematch)).assertDoesNotExist()
        }
    }

    @Test fun roundFieldsHandOffFocusAndFinishInPlayerOrder() {
        launch {
            startMatch("6 nimmt!")
            pageItem(hasSetTextAction() and hasContentDescription("Ada", substring = true))
                .performClick().apply {
                    performTextReplacement("3")
                    performImeAction()
                }
            await(isFocused() and hasContentDescription("Ben", substring = true))
                .apply {
                    performTextReplacement("7")
                    performImeAction()
                }
            ui.onNode(isFocused() and hasSetTextAction()).assertDoesNotExist()
            ui.onNode(hasText("3") and hasSetTextAction()).assertExists()
            ui.onNode(hasText("7") and hasSetTextAction()).assertExists()
        }
    }

    @Test fun yamsOffersLegalScoresAndHandsOverTheGrid() {
        launch {
            startMatch("Yams")
            val ada = hasContentDescription("Ada Twos") and hasClickAction()
            val ben = hasContentDescription("Ben Twos") and hasClickAction()
            await(ada).performScrollTo().performClick()
            ui.onNode(ben).assertDoesNotExist()
            val points = hasText("4") and hasClickAction()
            await(points).assertIsDisplayed()
            ui.onNode(hasText("3") and hasClickAction()).assertDoesNotExist()
            ui.onNode(points).performClick()
            val save = hasText("Category score") and hasClickAction() and !isSelectable()
            await(save and isEnabled()).assertIsDisplayed().performClick()
            await(ben).performScrollTo().assertIsDisplayed()
            ui.onNode(ada).assertDoesNotExist()
        }
    }

    @Test fun teamRostersStayVisibleThroughTurnsAndOutdoorMode() {
        launch {
            navigate(R.string.players)
            val teams = listOf("North" to listOf("Ada", "Ben"), "South" to listOf("Cara", "Dan"))
            teams.flatMap { it.second }.forEach(::addPlayer)
            for ((team, members) in teams) createTeam(team, members)
            navigate(R.string.games)
            pageItem(hasText("Mölkky") and hasClickAction()).performClick()
            pageItem(button(R.string.match_setup)).performClick()
            pageItem(button(R.string.mode_team)).performClick()
            for ((team, _) in teams) {
                pageItem(hasText(team) and hasClickAction()).performClick()
                await(hasContentDescription(text(R.string.match_remove, team)))
            }
            await(button(R.string.match_create) and isEnabled()).performClick()
            fun checkTeams(team: String, member: String) {
                await(hasText(text(R.string.match_turn, team) + " · " + member)).assertIsDisplayed()
                for ((name, members) in teams) {
                    pageItem(hasText(members.joinToString(" · ")) and hasAnySibling(hasText(name)))
                }
            }
            checkTeams("North", "Ada")
            pageItem(button(R.string.outdoor_mode)).performClick()
            recordThrow(9)
            checkTeams("South", "Cara")
            recordThrow(3)
            checkTeams("North", "Ben")
        }
    }

    @Test fun playersScoreUndoAndResume() {
        launch {
            navigate(R.string.players)
            addPlayer("Ada")
            addPlayer("Ben")
            createTeam("Duo", listOf("Ada", "Ben"))
            navigate(R.string.games)
            pageItem(hasText("Mölkky") and hasClickAction()).performClick()
            await(button(R.string.match_create)).assertIsNotEnabled()
            val setup = button(R.string.match_setup)
            val teams = button(R.string.mode_team)
            pageItem(setup)
            ui.onNode(teams).assertDoesNotExist()
            pageItem(setup).performClick()
            pageItem(teams).assertIsEnabled()
            pageItem(setup).performClick()
            ui.onNode(teams).assertDoesNotExist()
            for (name in listOf("Ada", "Ben")) {
                pageItem(hasText(name) and hasClickAction()).performClick()
                await(hasContentDescription(text(R.string.match_remove, name)))
                await(button(R.string.match_create)).assertIsDisplayed()
            }
            await(button(R.string.match_create)).assertIsDisplayed().assertIsEnabled().performClick()
            await(hasText(text(R.string.match_turn, "Ada")))
            pageItem(hasText(text(R.string.state_active)))
            pageItem(button(R.string.match_undo_score)).assertIsNotEnabled()
            await(hasContentDescription(text(R.string.match_show_nav))).performClick()
            await(hasContentDescription(text(R.string.match_hide_nav))).performClick()
            recordThrow(9)
            score("Ada", 9, "Ben")
            await(button(R.string.undo)).assertIsDisplayed().assertIsEnabled().performClick()
            score("Ada", 0, "Ada")
            recordThrow(12)
            score("Ada", 12, "Ben")
            pageItem(button(R.string.pause)).performClick()
            await(button(R.string.resume)).assertIsDisplayed()
            navigate(R.string.games)
            assertFirstGame("Mölkky")
        }
        launch {
            assertFirstGame("Mölkky")
            navigate(R.string.matches)
            pageItem(button(R.string.resume)).performClick()
            score("Ada", 12, "Ben")
            pageItem(hasText(text(R.string.back_in_play)))
            pageItem(button(R.string.outdoor_mode)).performClick()
            ui.onNode(button(R.string.outdoor_mode)).assertIsSelected()
            pageItem(button(R.string.outdoor_mode)).performClick()
            recordThrow(8)
            ui.onNode(hasText(text(R.string.back_in_play))).assertDoesNotExist()
            score("Ben", 8, "Ada")
            pageItem(hasText(text(R.string.match_history)))
            pageItem(hasContentDescription(text(R.string.match_expand_history))).performClick()
            pageItem(hasContentDescription(text(R.string.match_collapse_history))).performClick()
            pageItem(button(R.string.match_undo_score)).assertIsEnabled().performClick()
            score("Ben", 0, "Ben")
            pageItem(button(R.string.pause)).performClick()
            await(button(R.string.resume))
            verifyHistoryActions()
        }
    }

    private fun verifyHistoryActions() {
        val filter = hasContentDescription(text(R.string.history_status))
        fun select(@StringRes status: Int) {
            pageItem(filter).performClick()
            await(button(status) and hasAnyAncestor(isPopup())).performClick()
            await(filter and hasStateDescription(text(status)))
        }
        pageItem(filter).assert(hasStateDescription(text(R.string.history_all)))
        select(R.string.state_finished)
        pageItem(button(R.string.reset_filters))
        ui.onNode(button(R.string.resume)).assertDoesNotExist()
        select(R.string.state_paused)
        pageItem(button(R.string.resume)).assertIsEnabled()
        val actions = hasContentDescription(text(R.string.history_actions))
        pageItem(actions).performClick()
        await(button(R.string.cancel_match) and hasAnyAncestor(isPopup())).performClick()
        await(hasText(text(R.string.cancel_warning))).assertIsDisplayed()
        await(button(R.string.confirm)).performClick()
        await(button(R.string.reset_filters)).performClick()
        pageItem(filter).assert(hasStateDescription(text(R.string.history_all)))
        pageItem(hasText(text(R.string.state_cancelled)))
        pageItem(button(R.string.view)).assertIsEnabled()
        ui.onNode(button(R.string.resume)).assertDoesNotExist()
        pageItem(actions).performClick()
        await(hasAnyAncestor(isPopup()) and hasText(text(R.string.score_delete, "Mölkky")))
        ui.onNode(button(R.string.cancel_match)).assertDoesNotExist()
        ui.onNode(button(R.string.rematch)).assertDoesNotExist()
    }

    private fun recordThrow(points: Int) {
        val choice = hasText(points.toString()) and hasClickAction()
        pageItem(choice).performClick()
        await(choice and isSelected())
        val submit = (hasText("Record throw") or hasText("Enregistrer le lancer")) and hasClickAction()
        await(submit and isEnabled()).assertIsDisplayed().performClick()
    }

    private fun score(player: String, value: Int, next: String) {
        await(hasText(text(R.string.match_turn, next)))
        pageItem(hasText(value.toString()) and hasAnySibling(hasText(player)))
    }
}
