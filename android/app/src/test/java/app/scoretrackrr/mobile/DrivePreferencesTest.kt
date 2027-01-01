package app.scoretrackrr.mobile

import kotlinx.coroutines.runBlocking
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

class DrivePreferencesTest {
    private val library = playerLibrary("Ada")

    @Test fun customAccentSurvivesDriveRestore() {
        val settings = mapOf("accent" to "#0dc89e")
        val copy = DriveSnapshot.read(driveSnapshot(library, view, settings))
        assertEquals("#0dc89e", driveSettings(view, requireNotNull(copy.preferences))["accent"])
        for (bad in listOf("#abcd", "#11223344", "#zzzzzz", "123456", "#-23456")) {
            assertEquals("blue", driveSettings(view, mapOf("accent" to bad))["accent"])
        }
    }

    private val game = payload("id" to "times-up", "teams" to "only", "max" to 2,
        "options" to listOf(payload("id" to "timer", "type" to "select", "value" to "30",
            "choices" to listOf(payload("id" to "30"), payload("id" to "60")))))
    private val view = payload("players" to listOf(payload("id" to "p")),
        "teams" to listOf("a", "b", "c").map { payload("id" to it) }, "games" to listOf(game))

    private fun preset(deck: String) = payload("teams" to true, "timer" to "60",
        "partyDeck" to deck, "order" to listOf("p", "a", "a", "b", "c"))

    private fun preferences(deck: String) = mapOf(
        "language" to "fr", "accent" to "red", "sound" to false, "outdoorMode" to true,
        "speechVoice.fr" to "male", "matchGoal.p" to 15, "matchGoal.gone" to 12,
        "setup.times-up" to preset(deck).toString(),
        "namedSetups.times-up" to encodeSetups(listOf("Friends" to preset(deck))),
        "ownedGames" to setOf("times-up", "missing"),
        "drive.checkpoint" to "private", "primaryPlayerId" to "p", "voiceInput" to true
    )

    @Test fun roundTripUsesOnlyPortableSettingsAndKnownTeamsAndPreservesLocalDecks() {
        val settings = preferences("source-deck")
        val data = driveSnapshot(library, view, settings)
        val copy = DriveSnapshot.read(data)
        assertEquals(library, copy.library)
        assertFalse(data.contains("source-deck"))
        val values = requireNotNull(copy.preferences)
        assertTrue(listOf("matchGoal.gone", "primaryPlayerId", "drive.checkpoint", "voiceInput", "speechVoice.fr", "spokenScores").none(values::containsKey))
        val legacy = JSONObject(data)
        legacy.getJSONObject("androidPreferencesV1").put("spokenScores", true).put("speechVoice.fr", "male")
        assertEquals(values, DriveSnapshot.read(legacy.toString()).preferences)
        val restored = driveSettings(view, values, preferences("destination-deck"))
        for (key in listOf("language", "accent", "sound", "matchGoal.p", "outdoorMode")) {
            assertEquals(key, settings[key], restored[key])
        }
        assertEquals(setOf("times-up"), restored["ownedGames"])
        val named = namedSetups(restored["namedSetups.times-up"] as String).single()
        assertEquals("Friends", named.first)
        for (setup in listOf(JSONObject(restored["setup.times-up"] as String), named.second)) {
            assertEquals(listOf("a", "b"), setup.strings("order"))
            assertEquals("60", setup.getString("timer"))
            assertEquals("destination-deck", setup.getString("partyDeck"))
        }
        assertEquals(data, driveSnapshot(library, view, restored))
        assertEquals(data, driveSnapshot(library, view, settings.entries.reversed().associate { it.toPair() }))
    }

    @Test fun quickStartUsesOnlyTheLocalDeckOfThePromotedPreset() {
        val incoming = driveSnapshot(library, view, preferences("remote"))
        val settings = requireNotNull(DriveSnapshot.read(incoming).preferences)
        val away = "Away" to preset("away-deck")
        for (deck in listOf("friends-deck", null)) {
            val presets = listOfNotNull(away, deck?.let { "Friends" to preset(it) })
            val local = mapOf("setup.times-up" to away.second.toString(),
                "namedSetups.times-up" to encodeSetups(presets))
            val restored = driveSettings(view, settings, local)
            val quick = JSONObject(restored["setup.times-up"] as String)
            assertEquals(deck, quick.opt("partyDeck"))
            assertEquals(incoming, driveSnapshot(library, view, restored))
        }
    }

    @Test fun removedPreferencesClearSavedSetupsAndGoalsWithoutApplyingUnknownKeys() {
        val copy = DriveSnapshot.read(driveSnapshot(library, view, emptyMap<String, Any>()))
        val incoming = requireNotNull(copy.preferences) + mapOf(
            "drive.enabled" to false, "setup.unknown" to "{}", "matchGoal.unknown" to 20)
        val values = driveSettings(view, incoming, preferences("local"))
        for (key in listOf("namedSetups.times-up", "setup.times-up", "matchGoal.p")) {
            assertTrue(values.containsKey(key))
            assertNull(values[key])
        }
        assertTrue(listOf("drive.enabled", "setup.unknown", "matchGoal.unknown").none(values::containsKey))
    }

    @Test fun comparisonInspectsOnlyTheLibraryAndDistinguishesOlderCopies() = runBlocking {
        val file = DriveFile("f", "1", "2026-01-01T10:00:00Z", emptySet(), null)
        val cloud = DriveLibrary("account", listOf(file))
        suspend fun inspect(request: JSONObject): JSONObject {
            if (request.has("data")) assertEquals(library, request.getString("data"))
            return payload("ok" to true, "overview" to payload(
                "players" to 1, "teams" to 0, "matches" to 0, "favorites" to 0))
        }
        fun plan(data: String, send: Boolean = false) = DrivePlan(send, cloud, "local", null, data)
        val wrapped = driveSnapshot(library, view, preferences("remote"))
        assertTrue(compareLibraries(plan(wrapped), ::inspect).includesPreferences)
        assertFalse(compareLibraries(plan(library), ::inspect).includesPreferences)
        val broken = JSONObject(wrapped).put("androidPreferencesV1", false).toString()
        assertDriveFailure(DriveProblem.INVALID) { compareLibraries(plan(broken), ::inspect) }
        assertTrue(compareLibraries(plan(broken, send = true), ::inspect).plan.repair)
    }

    @Test fun malformedSettingsCannotReplaceTheLibrary() = runBlocking {
        for ((key, bad) in mapOf("accent" to "unknown", "matchGoal.p" to 0, "sound" to "yes",
            "namedSetups.times-up" to "[{}]", "setup.times-up" to "{}")) {
            val root = JSONObject(driveSnapshot(library, view, preferences("remote")))
            root.getJSONObject("androidPreferencesV1").put(key, bad)
            val result = DriveResult("account", "original", "revision", root.toString())
            assertDriveFailure(DriveProblem.INVALID) {
                applyDriveDownload(result, "local", { "local" }, { error("must not replace") }, { error("must not save") })
            }
        }
    }

    @Test fun restoreChecksTheInstalledPreferencesAndLeavesLegacyCopiesAlone() = runBlocking {
        val incoming = driveSnapshot(library, view, preferences("source"))
        for (data in listOf(incoming, library)) {
            var local: Map<String, *> = mapOf("accent" to "coral")
            fun snapshot() = driveSnapshot(library, view, local)
            val before = snapshot()
            val result = DriveResult("account", "original", "revision", data)
            val (_, checkpoint) = applyDriveDownload(result, before, { snapshot() }, { request ->
                assertEquals(library, request.getString("data"))
                payload("ok" to true, "state" to "private", "view" to view)
            }, save = {}, installSettings = { updated, values ->
                if (values != null) local = driveSettings(updated, values, local)
            })
            assertEquals(if (data == library) before else incoming, snapshot())
            assertEquals(digest(snapshot().toByteArray()), JSONObject(checkpoint).getString("local"))
        }
    }
}
