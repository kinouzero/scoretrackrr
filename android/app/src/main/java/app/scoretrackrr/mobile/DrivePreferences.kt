package app.scoretrackrr.mobile

import android.annotation.SuppressLint
import android.content.SharedPreferences
import org.json.JSONArray
import org.json.JSONException
import org.json.JSONObject

// The rules engine still reads only portable libraries. Drive fingerprints the entire
// envelope so an edit to a favorite or a preference also participates in conflicts.
private const val PREFERENCES = "androidPreferencesV1"

private val choices = mapOf(
    "language" to listOf("", "en", "fr"),
    "theme" to listOf("", "light", "dark"),
    "accent" to Accent.entries.map { it.code },
    "gameTheme" to GameTheme.entries.map { it.code },
    "soundStyle" to DartSoundStyle.entries.map { it.code },
    "speechStyle" to SpeechStyle.entries.map { it.code },
    "speechVoice.en" to VoiceProfile.entries.map { it.code },
    "speechVoice.fr" to VoiceProfile.entries.map { it.code }
)

// Permission-dependent microphone and notification settings stay on this device.
private val switches = mapOf(
    "sound" to true, "haptics" to true, "speechReactions" to true,
    "leftHanded" to false, "quickDarts" to false, "partyTilt" to false, "outdoorMode" to false,
    LiveOption.Speech.key to false, LiveOption.Screen.key to false
)

private fun invalidPreferences(): Nothing = throw DriveFailure(DriveProblem.INVALID)

private fun validateSetup(setup: JSONObject) {
    val order = setup.optJSONArray("order") ?: invalidPreferences()
    if (setup.opt("teams") !is Boolean || order.length() > 256 ||
        (0 until order.length()).any { order.opt(it) !is String }) invalidPreferences()
}

private fun validChoice(key: String, options: List<String>, value: String) =
    value in options || (key == "accent" && value.asColor() != null)

private fun readPreferences(data: JSONObject): Map<String, Any> = buildMap {
    for ((key, options) in choices) {
        val value = data.opt(key) as? String ?: invalidPreferences()
        if (!validChoice(key, options, value)) invalidPreferences()
        put(key, value)
    }
    for (key in switches.keys) put(key, data.opt(key) as? Boolean ?: invalidPreferences())
    val owned = data.getJSONArray("ownedGames")
    put("ownedGames", (0 until owned.length()).map { owned.opt(it) as? String ?: invalidPreferences() }.toSet())
    for (key in data.keys()) {
        when {
            key.startsWith("matchGoal.") -> {
                val goal = data.opt(key) as? Int ?: invalidPreferences()
                if (goal !in 1..100) invalidPreferences()
                put(key, goal)
            }
            key.startsWith("setup.") -> {
                val setup = data.opt(key) as? String ?: invalidPreferences()
                validateSetup(JSONObject(setup))
                put(key, setup)
            }
            key.startsWith("namedSetups.") -> {
                val raw = data.opt(key) as? String ?: invalidPreferences()
                val items = namedSetups(raw)
                if (items.size != JSONArray(raw).length()) invalidPreferences()
                items.forEach { validateSetup(it.second) }
                put(key, raw)
            }
        }
    }
}

internal class DriveSnapshot(val library: String, val preferences: Map<String, Any>? = null) {
    fun wouldReplaceCustomSettings(local: Map<String, Any>): Boolean {
        val incoming = preferences ?: return false
        val defaults = driveSettings(JSONObject(), emptyMap<String, Any>())
        return local.any { (key, value) -> value != defaults[key] && value != incoming[key] }
    }

    companion object {
        fun read(data: String): DriveSnapshot {
            // Existing copies have no wrapper. Pass their original bytes to the engine.
            if (!data.contains(PREFERENCES)) return DriveSnapshot(data)
            try {
                val envelope = JSONObject(data)
                if (!envelope.has(PREFERENCES)) return DriveSnapshot(data)
                val library = envelope.opt("library") as? String ?: invalidPreferences()
                return DriveSnapshot(library, readPreferences(envelope.getJSONObject(PREFERENCES)))
            } catch (_: JSONException) {
                invalidPreferences()
            }
        }
    }
}

private fun setup(raw: Any?): JSONObject? {
    if (raw !is String) return null
    return try { JSONObject(raw) } catch (_: JSONException) { null }
}

// Both directions use the same allowlist and the recipient's actual roster, never
// arbitrary preference keys from Drive. A private deck binding can only come from local.
internal fun driveSettings(
    view: JSONObject, source: Map<String, *>, local: Map<String, *> = emptyMap<String, Any>()
): Map<String, Any?> = buildMap {
    for ((key, options) in choices) {
        val value = source[key] as? String
        put(key, value?.takeIf { validChoice(key, options, it) } ?: options.first())
    }
    for ((key, fallback) in switches) put(key, source[key] as? Boolean ?: fallback)
    val players = view.list("players")
    val teams = view.list("teams")
    val games = view.list("games")
    val owned = source["ownedGames"] as? Set<*> ?: emptySet<String>()
    put("ownedGames", games.map { it.id }.filter { it in owned }.toSortedSet())
    for (player in players) {
        val key = "matchGoal.${player.id}"
        put(key, (source[key] as? Int)?.takeIf { it in 1..100 })
    }
    for (game in games) {
        fun normalize(saved: JSONObject, previous: JSONObject?): JSONObject {
            val grouped = game.optString("teams") == "only" ||
                (game.optString("teams") == "optional" && saved.optBoolean("teams"))
            val options = setupOptions(game) { saved.opt(it) as? String }
            val order = savedLineup(saved, grouped, if (grouped) teams else players, game.lineupLimit(options))
            val result = JSONObject(options.toSortedMap()).put("teams", grouped).put("order", JSONArray(order))
            if (game.id == "times-up") result.put("partyDeck", previous?.opt("partyDeck") as? String)
            return result
        }
        val named = "namedSetups.${game.id}"
        val previous = namedSetups(local[named] as? String).toMap()
        val items = namedSetups(source[named] as? String).map { (name, saved) ->
            name to normalize(saved, previous[name])
        }
        put(named, if (items.isEmpty()) null else encodeSetups(items))
        val single = "setup.${game.id}"
        put(single, setup(source[single])?.let {
            // Quick start mirrors the first favorite. Only older unnamed setups reuse the existing deck.
            normalize(it, items.firstOrNull()?.second ?: setup(local[single])).toString()
        })
    }
}

internal fun driveSnapshot(library: String, view: JSONObject, source: Map<String, *>): String {
    val settings = JSONObject()
    for ((key, value) in driveSettings(view, source).toSortedMap()) {
        if (value != null) settings.put(key, if (value is Set<*>) JSONArray(value) else value)
    }
    return payload("library" to library, PREFERENCES to settings).toString()
}

@SuppressLint("UseKtx") // Only acknowledge the revision after a durable preferences write.
internal fun SharedPreferences.installDriveSettings(view: JSONObject, values: Map<String, Any>) {
    val editor = edit()
    for ((key, value) in driveSettings(view, values, all)) {
        when (value) {
            null -> editor.remove(key)
            is Boolean -> editor.putBoolean(key, value)
            is String -> editor.putString(key, value)
            is Int -> editor.putInt(key, value)
            is Set<*> -> editor.putStringSet(key, value.filterIsInstance<String>().toSet())
        }
    }
    check(editor.commit())
}
