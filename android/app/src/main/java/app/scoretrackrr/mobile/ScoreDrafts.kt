package app.scoretrackrr.mobile

import android.content.SharedPreferences
import androidx.core.content.edit
import org.json.JSONObject

// Drafts are device-local. Only the exact same turn may reopen a partially filled form.
internal data class ScoreDraft(
    val id: String,
    val revision: String,
    val action: String,
    val values: Map<String, Map<String, String>>
) {
    fun encode(): String = payload("id" to id, "revision" to revision, "action" to action,
        "values" to values).toString()

    companion object {
        fun defaults(action: String) = if (action == "visit") mapOf("total" to "") else emptyMap()

        fun edit(previous: ScoreDraft?, id: String, revision: String, action: String, initial: String,
                 fields: Map<String, String>): ScoreDraft? {
            val saved = previous?.takeIf { it.id == id && it.revision == revision }?.values.orEmpty()
            val next = if (fields == defaults(action)) saved - action else saved + (action to fields)
            return if (next.isEmpty() && action == initial) null else ScoreDraft(id, revision, action, next)
        }

        fun decode(text: String, id: String, revision: String): ScoreDraft? = runCatching {
            val row = JSONObject(text)
            if (row.id != id || revision.isBlank() || row.getString("revision") != revision) return null
            val fields = row.getJSONObject("values")
            ScoreDraft(id, revision, row.getString("action"), fields.keys().asSequence().associateWith { key ->
                val data = fields.getJSONObject(key)
                data.keys().asSequence().associateWith { data.get(it) as String }
            })
        }.getOrNull()

        fun restore(text: String, match: JSONObject): ScoreDraft? {
            if (match.optString("status") !in listOf("in_progress", "paused")) return null
            return decode(text, match.id, match.optString("draftRevision"))
        }
    }
}

internal class ScoreDrafts(private val prefs: SharedPreferences) {
    fun clear() = prefs.edit { clear() }

    fun read(match: JSONObject): ScoreDraft? {
        val text = prefs.getString(match.id, null) ?: return null
        return ScoreDraft.restore(text, match)
    }

    fun expire(match: JSONObject) {
        if (prefs.contains(match.id) && read(match) == null) write(match.id, null)
    }

    fun write(id: String, draft: ScoreDraft?) = prefs.edit {
        if (draft == null) remove(id) else putString(id, draft.encode())
    }
}
