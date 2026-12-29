import Foundation

extension EngineTests {
    static func testStats() throws {
        func row(_ id: String) -> Statistic {
            Statistic(
                id: id, name: id, wins: 1, losses: 0, played: 1, draws: 0, recent: nil, opponents: nil)
        }
        func match(
            _ id: String, _ date: String, player: String = "alice", team: Bool = false,
            outcome: String = "wins"
        ) -> MatchResult {
            let side = OutcomeEntry(id: "blue", name: "Blue", outcome: outcome)
            let member = OutcomeEntry(id: player, name: player, outcome: outcome)
            return MatchResult(
                gameId: id, gameName: id, date: date, mode: team ? "team" : "individual",
                players: [member], teams: team ? [side] : [])
        }
        let dart = match("darts", "2026-12-31T23:15:00Z", team: true)
        let dice = match("dice", "2027-01-01T04:30:00.500Z", player: "sam")
        func snapshot(_ result: MatchResult, player: String, teams: [Statistic]) -> Library {
            let game = Game(
                id: result.gameId, name: result.gameName, kind: "test", description: "", favorite: false,
                min: 2, max: 4, teams: "optional", options: [], rules: "", maxLegsPerSet: nil,
                surprisesMax: nil)
            return Library(
                results: [result], byGame: [result.gameId: Ranking(stats: [row(player)], teamStats: teams)],
                games: [game], players: [], teams: [], matches: [], stats: [row(player)], teamStats: teams,
                match: nil)
        }
        let first = snapshot(dart, player: "alice", teams: [row("blue")])
        let previous = StatsFilters(game: "darts", person: "alice")
        let selected = StatsData(library: first, filters: previous)
        try require(
            selected.filters == previous && selected.games.first?.id == "darts",
            "A compatible game filter must preserve the player")
        let next = snapshot(dice, player: "sam", teams: [])
        let replaced = StatsData(library: next, filters: previous)
        try require(
            replaced.filters == StatsFilters() && replaced.rows.first?.id == "sam",
            "A same-size library replacement must clear stale selections")
        let teamOnly = StatsData(library: next, filters: StatsFilters(teams: true, game: "dice"))
        try require(
            teamOnly.filters.game.isEmpty && teamOnly.rows.isEmpty && teamOnly.games.isEmpty,
            "Individual games have no team ranking")

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 3600)!
        let results = [
            dart, dice, match("darts", "2026-12-10T00:00:00.000Z", outcome: "losses"),
            match("dice", "2026-07-12T00:00:00Z"),
            match("dice", "2026-07-31T23:00:00Z", outcome: "draws"),
        ]
        func activity(_ filters: StatsFilters) throws -> StatsActivity {
            let now = try Date.ISO8601FormatStyle().parse("2027-01-31T14:00:00Z")
            return StatsActivity(results, filters: filters, calendar: calendar, now: now)
        }
        let all = try activity(StatsFilters())
        try require(
            all.played == 5 && all.months.map(\.count) == [1, 0, 0, 0, 1, 2],
            "Activity uses six local calendar months and all-time totals")
        let person = try activity(StatsFilters(person: "alice"))
        try require(
            person.played == 4 && person.games.allSatisfy { $0.played == 2 && $0.wins == 1 },
            "Wins by game must include team results and exclude other players")
        let team = try activity(StatsFilters(teams: true, game: "darts", person: "blue"))
        try require(
            team.played == 1 && team.games.first?.wins == 1 && team.months.last?.count == 1,
            "A team filter includes only team matches")
    }
}
