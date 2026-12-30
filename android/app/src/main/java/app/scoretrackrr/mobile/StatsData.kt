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
                            zone: ZoneId = ZoneId.systemDefault(), now: YearMonth = YearMonth.now(zone),
                            period: Int? = null, focus: YearMonth? = null): ActivityCounts {
    val size = (period ?: 6).coerceIn(1, 12)
    val months = (size - 1 downTo 0).associate { now.minusMonths(it.toLong()) to 0 }.toMutableMap()
    val games = mutableMapOf<String, GameCount>()
    var total = 0
    for (match in results) {
        val id = match.getString("gameId")
        if (game.isNotBlank() && game != id) continue
        val entries = match.list(if (teams) "teams" else "players")
        val own = entries.find { it.id == selected }
        if (entries.isEmpty() || (selected.isNotBlank() && own == null)) continue
        val month = YearMonth.from(Instant.parse(match.getString("date")).atZone(zone))
        if (month in months) months[month] = months.getValue(month) + 1
        // Keep all bars visible when a single month is selected. General totals remain all-time.
        if (period != null && (month !in months || focus in months && focus != month)) continue
        val current = games[id] ?: GameCount(id, match.getString("gameName"), 0, 0)
        games[id] = current.copy(played = current.played + 1,
            wins = current.wins + if (own?.optString("outcome") == "wins") 1 else 0)
        total++
    }
    return ActivityCounts(total, games.values.sortedWith(compareByDescending<GameCount> { it.played }.thenBy { it.name }), months)
}

internal fun dartsReportChoices(players: List<JSONObject>, selected: JSONObject?) = buildList {
    if (selected != null) add(selected.id to selected.name)
    for (row in players) if (row.id != selected?.id) add(row.id to row.name)
}

internal data class StatsData(
    val games: List<Pair<String, String>>,
    val gameId: String,
    val rows: List<JSONObject>,
    val current: JSONObject?,
    val unrankedPrimary: JSONObject?,
)

internal fun statsData(view: JSONObject, teams: Boolean, game: String, selected: String,
                       primaryId: String? = null): StatsData {
    val scope = if (teams) "teamStats" else "stats"
    val byGame = view.optJSONObject("byGame")
    val games = view.list("games").filter {
        (byGame?.optJSONObject(it.id)?.optJSONArray(scope)?.length() ?: 0) > 0
    }.map { it.id to it.name }.sortedBy { it.second }
    val gameId = game.takeIf { key -> games.any { it.first == key } }.orEmpty()
    val rows = (byGame?.optJSONObject(gameId) ?: view).list(scope)
    // A profile with no results is selectable for all games, never a row in the standings.
    val unranked = if (!teams && gameId.isEmpty() && primaryId != null && rows.none { it.id == primaryId }) {
        view.list("players").find { it.id == primaryId }
    } else null
    val current = rows.find { it.id == selected } ?: unranked?.takeIf { it.id == selected }
    return StatsData(games, gameId, rows, current, unranked)
}
