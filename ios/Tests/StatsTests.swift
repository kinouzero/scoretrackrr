import Foundation

extension EngineTests {
    @MainActor static func verifyPrimaryProfile(root: URL, script: URL) async throws {
        let suite = "primary-profile-" + UUID().uuidString
        guard let defaults = UserDefaults(suiteName: suite) else { throw Check("Cannot isolate preferences") }
        defer { defaults.removePersistentDomain(forName: suite) }
        let directory = root.appendingPathComponent("primary-profile")
        func open() async throws -> ScoreStore {
            try await launchStore(in: directory, script: script, preferences: defaults)
        }
        var store = try await open()
        let (match, _, members) = try visitFixture(store)
        let alice = members[0]
        let bob = members[1]
        try require(
            store.primaryPlayerID == nil && store.statsFilters == StatsFilters(),
            "Having players must not assign an owner")
        let finish: [String: Any] = ["id": match.id, "action": "visit", "values": ["total": "101"]]
        guard store.run("score", finish)?.view?.match?.status == "finished",
            let before = store.run("export")?.export
        else { throw Check("Could not complete the primary profile fixture") }
        let standings = try store.insights(["action": "season", "gameId": "darts"]).season?.rows
        try require(
            standings?.map(\.rank) == [1, 2] && standings?.map(\.recentChanges) == [[16], [-16]],
            "Missing Elo standings or recent changes")
        let report = try store.insights(["action": "personal", "id": alice]).personal?.dashboard
        let result = try store.insights(["action": "personal", "id": alice, "matchId": match.id]).personal?.debrief
        try require(
            report?.current.wins == 1 && report?.years.first?.summary.favorite == "darts"
                && result?.previous.played == 0 && result?.win == true, "Missing owner reports")
        var setup = SetupLineup()
        setup.seed(alice, teams: true)
        try require(setup.members.isEmpty, "A person cannot be a team")
        setup.switchMode()
        try require(setup.members == [alice], "Owner missing from default lineup")
        setup.seed(bob, teams: false)
        try require(setup.members == [alice], "Owner replaced an explicit lineup")
        try require(
            [1, 2, 3, 4, 5].leftHandedRows(columns: 3) == [3, 2, 1, 5, 4], "Incorrect left-handed keypad")
        let owner = ["id": bob, "name": "Bob"]
        try require(
            store.savePlayer(owner, primary: true) == bob && store.run("export")?.export == before,
            "Changing only the device owner modified the portable library")
        try require(
            store.savePlayer(["id": alice, "name": ""], primary: true) == nil
                && store.primaryPlayerID == bob, "Failed edits must not change the owner")
        store.statsFilters = StatsFilters(person: alice)
        _ = store.savePlayer(owner, primary: true)
        try require(store.statsFilters.person == alice, "Unchanged edits replaced a manual filter")
        guard let duplicate = store.savePlayer(["name": "Robert"], primary: true) else {
            throw Check("Cannot create duplicate")
        }
        let preview = try store.insights(["action": "previewMerge", "id": bob, "owner": duplicate]).merge
        defaults.set([duplicate, alice], forKey: "setupOrder.darts")
        defaults.set(27, forKey: "matchGoal." + duplicate)
        try require(
            preview?.conflict == false && store.run("mergePlayers", ["id": bob, "owner": duplicate]) != nil
                && store.primaryPlayerID == bob && defaults.stringArray(forKey: "setupOrder.darts") == [bob, alice],
            "A merged owner lost the primary profile or its saved lineup")
        store = try await open()
        try require(
            defaults.integer(forKey: "matchGoal." + bob) == 27
                && defaults.object(forKey: "matchGoal." + duplicate) == nil,
            "The 30-day goal should follow a merged player after relaunch")
        guard let second = store.savePlayer(["name": "Bobby"], primary: false) else {
            throw Check("Cannot create another duplicate")
        }
        defaults.set(18, forKey: "matchGoal." + second)
        try require(
            store.run("mergePlayers", ["id": bob, "owner": second]) != nil
                && defaults.integer(forKey: "matchGoal." + bob) == 27
                && defaults.object(forKey: "matchGoal." + second) == nil,
            "Keep an explicitly selected goal when both profiles have one")
        let stats = StatsData(
            library: store.library, filters: store.statsFilters,
            primaryPlayerID: store.primaryPlayerID)
        try require(
            store.primaryPlayerID == bob && stats.selected?.id == bob && stats.selected?.losses == 1
                && stats.rows.first?.id == alice, "Stats should open on the saved player, not the leader")
        guard let newcomer = store.savePlayer(["name": "Carol"], primary: true) else {
            throw Check("New player was not saved")
        }
        let fresh = StatsData(
            library: store.library, filters: store.statsFilters,
            primaryPlayerID: store.primaryPlayerID)
        try require(
            fresh.profile?.id == newcomer && fresh.selected == nil && fresh.rows.count == 2
                && fresh.people.count == 3 && fresh.filters.person == newcomer,
            "A new primary player needs an empty profile without affecting the standings")
        let game = StatsData(
            library: store.library, filters: StatsFilters(game: "darts", person: newcomer),
            primaryPlayerID: newcomer)
        try require(
            game.profile == nil && game.filters.person.isEmpty && game.people.count == 2,
            "A per-game filter should keep showing only players with results")
        try require(
            store.run("replace", ["data": before]) != nil && store.primaryPlayerID == nil
                && store.statsFilters == StatsFilters(), "A replaced library kept an absent owner")
        _ = store.savePlayer(owner, primary: true)
        try require(
            store.run("replace", ["data": before]) != nil && store.primaryPlayerID == bob,
            "A restore containing the same player lost the device preference")
        _ = store.savePlayer(owner, primary: false)
        try require(
            store.primaryPlayerID == nil && store.statsFilters == StatsFilters(),
            "Turning off the option did not restore the standings")
        _ = store.savePlayer(owner, primary: true)
        try require(
            store.run("deletePlayers", ["members": [bob]], at: store.editRevision) != nil
                && store.primaryPlayerID == nil
                && store.library.stats.contains { $0.id == bob }, "Historical results kept the deleted owner active")
        store = try await open()
        try require(
            store.primaryPlayerID == nil && store.statsFilters == StatsFilters(),
            "Deleted owner returned after relaunch")
    }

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
        let sam = Choice(id: "sam", name: "Sam")
        let alice = Choice(id: "alice", name: "alice")
        for players in [[sam], [sam, alice]] {
            try require(
                dartsReportChoices(players, selected: selected.profile) == [alice, sam],
                "Keep the selected player first exactly once, even without a darts report")
            try require(
                dartsReportChoices(players, selected: nil) == players,
                "Without a selected player the report order must not change")
        }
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
        let current = try Date.ISO8601FormatStyle().parse("2027-01-31T14:00:00Z")
        func progress(_ months: Int, focus: Date? = nil) -> StatsActivity {
            StatsActivity(
                results, filters: StatsFilters(person: "alice"), calendar: calendar,
                now: current, period: months, focus: focus)
        }
        let quarter = progress(3)
        let month = progress(3, focus: quarter.months.last?.id)
        try require(
            quarter.months.map(\.count) == [0, 1, 1] && quarter.played == 2
                && month.months.map(\.count) == [0, 1, 1] && month.played == 1
                && month.games.first?.wins == 1,
            "A highlighted local month filters wins and games but leaves the bars intact")
        let year = progress(12)
        try require(
            year.months.count == 12 && year.played == 4 && progress(6).played == 3
                && progress(3, focus: quarter.months.first?.id).games.isEmpty
                && progress(3, focus: year.months.first?.id).played == 2,
            "Empty months and stale selections must not distort period totals")

        // October started at 01:00 in Paraguay. September and November still started at midnight.
        calendar.timeZone = TimeZone(identifier: "America/Asuncion")!
        let autumn = try Date.ISO8601FormatStyle().parse("2023-10-12T14:00:00Z")
        let nearby = [
            match("darts", "2023-09-01T04:30:00.000Z"),
            match("dice", "2023-10-01T04:15:00.000Z"),
            match("darts", "2023-10-02T04:00:00.000Z", outcome: "losses"),
            match("darts", "2023-11-01T03:30:00.000Z"),
        ]
        let overview = StatsActivity(nearby, filters: StatsFilters(), calendar: calendar, now: autumn, period: 3)
        let drilldown = StatsActivity(
            nearby, filters: previous, calendar: calendar, now: autumn, period: 3,
            focus: overview.months.last?.id)
        try require(
            overview.months.map(\.count) == [0, 1, 2] && overview.played == 3
                && drilldown.months.map(\.count) == [0, 1, 1] && drilldown.played == 1
                && drilldown.games.first?.wins == 0,
            "Drilling into a game must keep the correct local month across a midnight clock change")
    }
}
