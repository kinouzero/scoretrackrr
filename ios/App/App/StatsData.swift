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

  init(library: Library, filters: StatsFilters) {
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
    selected = rows.first { $0.id == filters.person }
    self.filters = StatsFilters(
      teams: filters.teams, game: ranking == nil ? "" : filters.game, person: selected?.id ?? "")
  }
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
    now: Date = Date()
  ) {
    let start = calendar.dateInterval(of: .month, for: now)?.start ?? now
    var months = (-5...0).compactMap { offset in
      calendar.date(byAdding: .month, value: offset, to: start).map { Month(id: $0) }
    }
    var games = [String: GameTotal]()
    var played = 0
    let seconds = Date.ISO8601FormatStyle()
    let fractional = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
    for result in results where filters.game.isEmpty || filters.game == result.gameId {
      let entries = filters.teams ? result.teams : result.players
      guard !entries.isEmpty else { continue }
      let own = filters.person.isEmpty ? nil : entries.first { $0.id == filters.person }
      guard filters.person.isEmpty || own != nil else { continue }
      played += 1
      let id = result.gameId
      games[id, default: GameTotal(id: id, name: result.gameName)].played += 1
      if own?.outcome == "wins" { games[id]?.wins += 1 }
      let format = result.date.contains(".") ? fractional : seconds
      guard let date = try? format.parse(result.date),
        let first = months.first?.id, date >= first,
        let i = months.lastIndex(where: { $0.id <= date }),
        calendar.isDate(date, equalTo: months[i].id, toGranularity: .month)
      else { continue }
      months[i].count += 1
    }
    self.played = played
    self.months = months
    self.games = games.values.sorted {
      $0.played == $1.played
        ? $0.name.localizedStandardCompare($1.name) == .orderedAscending : $0.played > $1.played
    }
  }
}
