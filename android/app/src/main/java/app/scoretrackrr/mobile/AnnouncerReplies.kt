package app.scoretrackrr.mobile

import org.json.JSONException
import org.json.JSONObject
import java.io.IOException

internal enum class ScoreReaction(val code: String, val announcement: Int?) {
    Bust("bust", R.string.speech_bust),
    Maximum("maximum", R.string.speech_maximum),
    Victory("victory", null);

    fun nextSample() = when (this) {
        Maximum -> Bust
        Bust -> Victory
        Victory -> Maximum
    }
}

// A board handoff changes revision from waiting:<id> to <id> without recording a score.
internal fun isHandoff(before: JSONObject?, after: JSONObject): Boolean =
    before != null && before.id == after.id && before.optString("pendingOwner").isNotBlank() &&
        after.optString("pendingOwner").isBlank() && before.optString("draftRevision").isNotBlank() &&
        before.optString("draftRevision") == after.optString("draftRevision")

internal fun newReaction(before: JSONObject?, after: JSONObject, op: String, action: String): ScoreReaction? {
    val event = ScoreReaction.entries.firstOrNull { it.code == after.optString("reaction") } ?: return null
    if (before == null || before.id != after.id || before.optString("status") != "in_progress") return null
    if (op !in setOf("score", "board", "remote") || action in setOf("undo", "next", "handoff", "nextLeg")) return null
    val current = after.optString("draftRevision")
    val previous = before.optString("draftRevision")
    if (current.isBlank() || previous.isBlank() || current == previous) return null
    val recorded = before.optJSONObject("history")?.optInt("total") ?: return null
    val total = after.optJSONObject("history")?.optInt("total") ?: return null
    return event.takeIf { total > recorded }
}

internal fun String.asSentence() = if (isEmpty() || last() in ".!?…") this else "$this."

internal class AnnouncerReplies(load: () -> String) {
    private val catalog by lazy {
        try {
            JSONObject(load())
        } catch (_: IOException) {
            null
        } catch (_: JSONException) {
            null
        }
    }
    private val previous = mutableMapOf<Triple<String, SpeechStyle, ScoreReaction>, String>()

    fun preview(language: String, style: SpeechStyle, enabled: Boolean, event: ScoreReaction, label: (Int) -> String): String {
        if (!enabled || !style.supportsReactions) return label(R.string.speech_sample)
        val lines = if (event == ScoreReaction.Victory) listOf(label(R.string.speech_victory)) else emptyList()
        return message(language, style, true, lines, event, label).ifBlank { label(R.string.speech_sample) }
    }

    fun message(
        language: String, style: SpeechStyle, enabled: Boolean, lines: List<String>,
        event: ScoreReaction?, label: (Int) -> String
    ): String {
        if (!enabled || !style.supportsReactions || event == null) return lines.joinToString(". ")
        val reply = draw(language, style, event) ?: return lines.joinToString(". ")
        return buildList {
            event.announcement?.let { add(label(it)) }
            addAll(lines)
            add(reply)
        }.joinToString(" ") { it.asSentence() }
    }

    private fun draw(language: String, style: SpeechStyle, event: ScoreReaction): String? {
        val phrases = catalog?.optJSONObject(language)?.optJSONObject(style.code)?.optJSONArray(event.code) ?: return null
        val key = Triple(language, style, event)
        val last = previous[key]
        val options = (0 until phrases.length()).mapNotNull { (phrases.opt(it) as? String)?.trim() }
            .filter { it.isNotEmpty() && it != last }
        return options.randomOrNull()?.also { previous[key] = it }
    }
}
