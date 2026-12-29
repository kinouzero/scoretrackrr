package app.scoretrackrr.mobile

import android.content.res.Resources
import androidx.annotation.StringRes
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.v2.createEmptyComposeRule
import androidx.test.core.app.ActivityScenario
import androidx.test.core.app.ApplicationProvider
import org.junit.After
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

    private fun tab(label: String) =
        SemanticsMatcher.expectValue(SemanticsProperties.Role, Role.Tab) and
            (hasText(label) or hasContentDescription(label))

    private fun navigate(@StringRes id: Int) {
        val target = tab(text(id))
        await(target).assertIsDisplayed().performClick()
        await(target and isSelected()).assertIsDisplayed()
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

    @Test fun changingLanguageAndThemeUpdatesNavigationAndSurvivesRelaunch() {
        val french = app.resources.configuration.locales[0].language != "fr"
        val other = app.matchResources(if (french) "fr" else "en")
        val otherGames = other.getString(R.string.games)
        val language = text(if (french) R.string.french else R.string.english)
        launch {
            navigate(R.string.settings)
            pageItem(hasContentDescription(text(R.string.theme_label))).performClick()
            await(button(R.string.dark)).performClick()
            await(hasContentDescription(text(R.string.theme_label)) and hasStateDescription(text(R.string.dark)))
            pageItem(hasContentDescription(text(R.string.language_label))).performClick()
            await(hasText(language) and hasClickAction()).performClick()
            await(tab(otherGames)).assertIsDisplayed()
        }
        launch(otherGames) {
            await(tab(other.getString(R.string.settings))).performClick()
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
        // Only the color swatches are toggles. A player has no separate status to set.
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

    @Test fun emailIsOptionalAndOnlyEnablesGravatarForAValidAddress() {
        val address = "ada@example.test"
        val email = hasSetTextAction() and hasContentDescription(text(R.string.players_email))
        val gravatar = button(R.string.load_gravatar)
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
            save()
            await(edit).performClick()
            await(gravatar).performScrollTo().assertIsDisplayed().assertIsEnabled()
            await(email).performScrollTo()
            await(email).assertTextEquals(address).performTextClearance()
            ui.onNode(gravatar).assertDoesNotExist()
            save()
            await(edit).performClick()
            await(email).assertTextEquals("")
            await(button(R.string.change_photo)).performScrollTo().assertIsDisplayed().assertIsEnabled()
        }
    }

    private fun createTeam(name: String, players: List<String>) {
        await(button(R.string.teams)).performClick()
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
        await(hasContentDescription(text(R.string.score_change, name))).assertIsDisplayed()
        for (person in players) pageItem(hasText(person))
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
            for (name in listOf("Ada", "Ben")) {
                pageItem(hasText(name) and hasClickAction()).performClick()
                await(hasContentDescription(text(R.string.match_remove, name)))
            }
            pageItem(button(R.string.match_create)).assertIsEnabled().performClick()
            await(hasText(text(R.string.match_turn, "Ada")))
            pageItem(button(R.string.undo)).assertIsNotEnabled()
            recordThrow(9)
            score("Ada", 9, "Ben")
            pageItem(button(R.string.undo)).assertIsEnabled().performClick()
            score("Ada", 0, "Ada")
            recordThrow(12)
            score("Ada", 12, "Ben")
            pageItem(button(R.string.pause)).performClick()
            await(button(R.string.resume)).assertIsDisplayed()
        }
        launch {
            navigate(R.string.matches)
            pageItem(button(R.string.resume)).performClick()
            score("Ada", 12, "Ben")
            recordThrow(8)
            score("Ben", 8, "Ada")
        }
    }

    private fun recordThrow(points: Int) {
        val choice = hasText(points.toString()) and hasClickAction()
        pageItem(choice).performClick()
        await(choice and isSelected())
        val submit = (hasText("Record throw") or hasText("Enregistrer le lancer")) and hasClickAction()
        pageItem(submit)
        await(submit and isEnabled()).performClick()
    }

    private fun score(player: String, value: Int, next: String) {
        await(hasText(text(R.string.match_turn, next)))
        pageItem(hasText(value.toString()) and hasAnySibling(hasText(player)))
    }
}
