package app.scoretrackrr.mobile

import org.json.JSONObject
import java.text.NumberFormat
import java.time.Instant
import java.time.YearMonth
import java.time.ZoneId
import java.util.Locale

internal data class PlayerForm(val current: Int, val best: Int, val trend: Int?, val record: String?)

internal fun JSONObject.playerForm(locale: Locale): PlayerForm? {
    val form = optJSONObject("form") ?: return null
    val trend = (form.opt("trend") as? Number)?.toInt()
    val points = (form.opt("bestPoints") as? Number)?.takeIf { it.toDouble().isFinite() }
    return PlayerForm(form.optInt("current"), form.optInt("best"), trend,
        points?.let { NumberFormat.getNumberInstance(locale).format(it) })
}

// The engine sends newest first. Show the sequence in the same direction as the activity chart.
internal fun JSONObject.recentOutcomes(limit: Int) = strings("recent").take(limit)
    .filter { it == "wins" || it == "losses" || it == "draws" }.asReversed()

internal data class GameCount(val id: String, val name: String, val played: Int, val wins: Int)
internal data class ActivityCounts(val played: Int, val games: List<GameCount>, val months: Map<YearMonth, Int>)

internal fun activityCounts(results: List<JSONObject>, teams: Boolean, game: String, selected: String,
                            zone: ZoneId = ZoneId.systemDefault(), now: YearMonth = YearMonth.now(zone)): ActivityCounts {
    val months = (5L downTo 0).associate { now.minusMonths(it) to 0 }.toMutableMap()
    val games = mutableMapOf<String, GameCount>()
    var total = 0
    for (match in results) {
        val id = match.getString("gameId")
        if (game.isNotBlank() && game != id) continue
        val entries = match.list(if (teams) "teams" else "players")
        val own = entries.find { it.id == selected }
        if (entries.isEmpty() || (selected.isNotBlank() && own == null)) continue
        val current = games[id] ?: GameCount(id, match.getString("gameName"), 0, 0)
        games[id] = current.copy(played = current.played + 1,
            wins = current.wins + if (own?.optString("outcome") == "wins") 1 else 0)
        val month = YearMonth.from(Instant.parse(match.getString("date")).atZone(zone))
        if (month in months) months[month] = months.getValue(month) + 1
        total++
    }
    return ActivityCounts(total, games.values.sortedWith(compareByDescending<GameCount> { it.played }.thenBy { it.name }), months)
}

internal data class StatsData(
    val games: List<Pair<String, String>>,
    val gameId: String,
    val rows: List<JSONObject>,
    val current: JSONObject?,
)

internal fun statsData(view: JSONObject, teams: Boolean, game: String, selected: String): StatsData {
    val scope = if (teams) "teamStats" else "stats"
    val byGame = view.optJSONObject("byGame")
    val games = view.list("games").filter {
        (byGame?.optJSONObject(it.id)?.optJSONArray(scope)?.length() ?: 0) > 0
    }.map { it.id to it.name }.sortedBy { it.second }
    val gameId = game.takeIf { key -> games.any { it.first == key } }.orEmpty()
    val rows = (byGame?.optJSONObject(gameId) ?: view).list(scope)
    return StatsData(games, gameId, rows, rows.find { it.id == selected })
}
