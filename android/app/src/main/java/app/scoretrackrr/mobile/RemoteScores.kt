package app.scoretrackrr.mobile

import java.text.Normalizer
import java.util.Locale
import org.json.JSONObject

internal data class RemoteInput(val action: String, val points: Int? = null, val owner: String? = null)

internal data class RemoteSide(val id: String, val name: String, val active: Boolean)

/** Bind a spoken command to the exact turn shown when the microphone was opened. */
internal data class RemoteMatch(
    val id: String, val entry: String, val revision: String, val title: String, val live: Boolean,
    val sides: List<RemoteSide>, val canScore: Boolean, val ownerMode: String, val min: Int, val max: Int,
    val canNext: Boolean, val canUndo: Boolean
) {
    val interactive get() = canScore || canUndo || canNext

    fun accepts(input: RemoteInput): Boolean {
        if (!live) return false
        if (input.action != "score") return input.owner == null && input.points == null &&
            ((input.action == "next" && canNext) || (input.action == "undo" && canUndo))
        if (!canScore || input.points == null || input.points !in min..max) return false
        val owner = sides.find { it.id == input.owner }
        return when (ownerMode) {
            "required" -> owner != null
            "active" -> input.owner == null || owner?.active == true
            else -> input.owner == null
        }
    }

    fun player(input: RemoteInput): String? =
        sides.find { it.id == input.owner }?.name ?: sides.firstOrNull { it.active }?.name
}

internal fun JSONObject.remoteMatch(board: Boolean): RemoteMatch {
    val players = list("players")
    val rules = optJSONObject("remote")
    val live = optString("status") == "in_progress"
    val sides = players.map { RemoteSide(it.id, it.name, it.optBoolean("active")) }
    return RemoteMatch(id, getString("entryRevision"), getString("revision"), name, live,
        sides, live && !board && rules?.optBoolean("score") == true,
        rules?.optString("owner").orEmpty(), rules?.optInt("min") ?: 0, rules?.optInt("max") ?: 0,
        live && rules?.optBoolean("next") == true, live && optBoolean("canUndo"))
}

private val nonSpacing = Regex("\\p{M}+")
private val breaks = Regex("\\s+|(?<=\\p{L})-(?=\\p{L})")
private fun normalized(input: String) = Normalizer.normalize(input.lowercase(Locale.ROOT), Normalizer.Form.NFD)
    .replace(nonSpacing, "").trimStart().trimEnd { it.isWhitespace() || it in ".!?" }.replace(breaks, " ")

// Offline recognizers can return digits or number words. Resolve only complete known phrases.
private val spokenNumbers by lazy {
    val english = "zero one two three four five six seven eight nine ten eleven twelve thirteen fourteen fifteen sixteen seventeen eighteen nineteen".split(" ")
    val french = "zero un deux trois quatre cinq six sept huit neuf dix onze douze treize quatorze quinze seize".split(" ")
    val tens = "twenty thirty forty fifty sixty seventy eighty ninety".split(" ")
    val dizaines = "vingt trente quarante cinquante soixante".split(" ")
    fun en(n: Int): String = when {
        n < 20 -> english[n]
        n < 100 -> tens[n / 10 - 2] + if (n % 10 == 0) "" else " " + en(n % 10)
        n == 100 -> "one hundred"
        else -> "one hundred " + en(n - 100)
    }
    fun fr(n: Int): String = when {
        n < 17 -> french[n]
        n < 20 -> "dix " + french[n - 10]
        n < 70 -> dizaines[n / 10 - 2] + when (n % 10) {
            0 -> ""
            1 -> " et un"
            else -> " " + fr(n % 10)
        }
        n == 71 -> "soixante et onze"
        n < 80 -> "soixante " + fr(n - 60)
        n == 80 -> "quatre vingts"
        n < 100 -> "quatre vingt " + fr(n - 80)
        n == 100 -> "cent"
        else -> "cent " + fr(n - 100)
    }
    buildMap {
        for (n in 0..199) {
            put(en(n), n)
            put(fr(n), n)
            if (n > 100) put("one hundred and " + en(n - 100), n)
        }
        put("quatre vingt", 80)
    }
}

private val scorePhrase = Regex("(?:(?:ajoute|ajouter|marque|add|score) )?(.+?)(?: points?)?(?: (?:a|pour|for|to) (.+))?")

internal fun RemoteMatch.parseVoice(phrase: String): RemoteInput? {
    if (phrase.length !in 1..160) return null
    val text = normalized(phrase)
    val candidate = when (text) {
        "undo", "undo last score", "undo the last score", "annule", "annuler", "annule le dernier score",
        "annuler le dernier score", "annule la derniere saisie" -> RemoteInput("undo")
        "next player", "next", "joueur suivant", "suivant" -> RemoteInput("next")
        else -> {
            val result = scorePhrase.matchEntire(text) ?: return null
            val number = result.groupValues[1]
            val points = number.toIntOrNull() ?: spokenNumbers[number] ?: return null
            val target = result.groupValues[2]
            val owner = if (target.isBlank()) null else {
                sides.singleOrNull { normalized(it.name) == target }?.id ?: return null
            }
            RemoteInput("score", points, owner)
        }
    }
    return candidate.takeIf(::accepts)
}
