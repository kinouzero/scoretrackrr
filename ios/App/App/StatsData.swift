import Foundation

struct StatsFilters: Hashable {
  var teams = false
  var game = ""
  var person = ""
}

struct StatsData {
  let filters: StatsFilters
  let games: [Choice]
  let rows: [Statistic]
  let selected: Statistic?
  let people: [Choice]
  let profile: Choice?

  init(library: Library, filters: StatsFilters, primaryPlayerID: String? = nil) {
    // A cloud restore can replace every identifier without changing the match count.
    let available = library.byGame.filter {
      filters.teams ? !$0.value.teamStats.isEmpty : !$0.value.stats.isEmpty
    }
    games = library.games.filter { available[$0.id] != nil }.map {
      Choice(id: $0.id, name: $0.name)
    }
    .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    let ranking = available[filters.game]
    rows =
      filters.teams ? (ranking?.teamStats ?? library.teamStats) : (ranking?.stats ?? library.stats)
    // A profile without results can be viewed but must not count in the standings.
    var options = rows.map { Choice(id: $0.id, name: $0.name) }
    if !filters.teams, ranking == nil, let primaryPlayerID,
      !options.contains(where: { $0.id == primaryPlayerID }),
      let player = library.players.first(where: { $0.id == primaryPlayerID })
    {
      options.append(Choice(id: player.id, name: player.name))
    }
    people = options.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    profile = people.first { $0.id == filters.person }
    selected = rows.first { $0.id == filters.person }
    self.filters = StatsFilters(
      teams: filters.teams, game: ranking == nil ? "" : filters.game, person: profile?.id ?? "")
  }
}

func dartsReportChoices(_ players: [Choice], selected: Choice?) -> [Choice] {
  guard let selected else { return players }
  return [selected] + players.filter { $0.id != selected.id }
}

struct StatsActivity {
  struct GameTotal: Identifiable {
    let id: String
    let name: String
    var played = 0
    var wins = 0
  }
  struct Month: Identifiable {
    let id: Date
    var count = 0
  }

  let played: Int
  let games: [GameTotal]
  let months: [Month]

  init(
    _ results: [MatchResult], filters: StatsFilters, calendar: Calendar = .current,
    now: Date = Date(), period: Int? = nil, focus: Date? = nil
  ) {
    // A month may start at 01:00 after a clock change. Resolve every boundary independently.
    let interval = calendar.dateInterval(of: .month, for: now)
    let size = min(12, max(1, period ?? 6))
    var months = ((1 - size)...0).compactMap { offset -> Month? in
      guard let date = calendar.date(byAdding: .month, value: offset, to: now),
        let start = calendar.dateInterval(of: .month, for: date)?.start
      else { return nil }
      return Month(id: start)
    }
    let selection = period == nil ? nil : months.first { $0.id == focus }?.id
    let end = interval?.end ?? now
    var games = [String: GameTotal]()
    var played = 0
    let seconds = Date.ISO8601FormatStyle()
    let fractional = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
    for result in results where filters.game.isEmpty || filters.game == result.gameId {
      let entries = filters.teams ? result.teams : result.players
      guard !entries.isEmpty else { continue }
      let own = filters.person.isEmpty ? nil : entries.first { $0.id == filters.person }
      guard filters.person.isEmpty || own != nil else { continue }
      let format = result.date.contains(".") ? fractional : seconds
      if let date = try? format.parse(result.date), date < end,
        let index = months.lastIndex(where: { $0.id <= date })
      {
        months[index].count += 1
        if let selection, selection != months[index].id { continue }
      } else if period != nil {
        // General totals are all-time. Progress only counts months shown on the chart.
        continue
      }
      played += 1
      let id = result.gameId
      games[id, default: GameTotal(id: id, name: result.gameName)].played += 1
      if own?.outcome == "wins" { games[id]?.wins += 1 }
    }
    self.played = played
    self.months = months
    self.games = games.values.sorted {
      $0.played == $1.played
        ? $0.name.localizedStandardCompare($1.name) == .orderedAscending : $0.played > $1.played
    }
  }
}
