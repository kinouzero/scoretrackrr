import Foundation

extension EngineTests {
    static func verifyClub(script: URL) throws {
        let scenario = try Scenario(script: script)
        try scenario.addPlayers(["Alice", "Béa", "Camille", "Danny", "Éric"])
        let ids = try scenario.view().players.map(\.id)
        let group = try scenario.view("friendGroup", ["name": "Friday", "members": ids])
        try require(group.friendGroups?.first?.members == ids, "Group order lost")
        let event = try scenario.view(
            "competition", ["name": "Pairs", "members": ids, "gameId": "petanque", "format": "melee"])
        let next = event.competitions?.first?.next
        try require(next?.round == 1 && next?.pairs?.count == 2 && next?.bye != nil, "Rotating pair preview lost")
        let first = try scenario.view(
            "create", ["tableName": "A", "members": Array(ids.prefix(2)), "gameId": "yams"])
        let second = try scenario.view(
            "create", ["tableName": "B", "members": Array(ids.suffix(2)), "gameId": "qwixx"])
        guard let a = first.match?.id, let b = second.match?.id else { throw Check("Missing table") }
        try require(second.playTables?.count == 2 && second.active?.id == b, "Selected table unavailable")
        let selected = try scenario.view("match", ["id": a])
        try require(selected.active?.id == a, "Selected the wrong active table")
        try require(
            selected.friendGroups?.first?.members == ids && selected.competitions?.first?.next?.round == 1
                && selected.matches.count == 2 && second.active?.id == b,
            "Selecting another table dropped library data or changed the previous view")
        let reopened = try scenario.view("match", ["id": b])
        try require(reopened.active?.id == b && selected.active?.id == a, "Table change leaked across views")
        let closed = try scenario.view("closeTable", ["id": a])
        try require(closed.playTables?.count == 1 && closed.active?.id == b, "Other table paused")
    }

    static func verifyCompetition(script: URL) throws {
        let scenario = try Scenario(script: script, lang: "en")
        let ids = try scenario.addPlayers(["Léa", "Arthur"])
        let room = try scenario.view("competition", ["name": "Friday", "format": "night", "members": ids])
        guard let night = room.competitions?.first, night.next?.ids == ids else {
            throw Check("Missing lineup for game night")
        }
        for (index, voter) in ids.enumerated() {
            let poll = try scenario.view("voteNight", [
                "id": night.id, "expected": 0, "count": index, "owner": voter, "gameId": "qwixx",
            ])
            let vote = poll.competitions?.first?.next?.vote
            try require(vote?.count == index + 1, "Missing game night ballot")
            try require(vote?.results.isEmpty == (index == 0), "Unexpected voting result")
        }
        let playing = try scenario.view("create", ["gameId": "qwixx", "competitionId": night.id, "expected": 0])
        guard let id = playing.match?.id, playing.competitions?.first?.pending == id else {
            throw Check("Missing pending match")
        }
        let final = try scenario.view("score", ["id": id, "action": "score", "values": ["p0_blue": "4"]])
        try require(final.competitions?.first?.table.first?.points == 1, "Game night points incorrect")
        try require(final.byGame["qwixx"]?.stats.first?.form?.bestPoints == 10, "Points record lost")
        guard let game = final.games.first(where: { $0.id == "qwixx" }) else { throw Check("Missing Qwixx") }
        let suite = "app.scoretrackrr.quick." + UUID().uuidString
        guard let defaults = UserDefaults(suiteName: suite) else { throw Check("No preferences") }
        defer { defaults.removePersistentDomain(forName: suite) }
        try require(game.quickStart(in: final, defaults: defaults)?["repeatId"] as? String == id, "No repeat")
        try require(game.quickParticipants == "Léa · Arthur", "Repeat preview changed player order")
        try require(game.quickSettings?.isEmpty == false, "Missing repeat rules")
        defaults.set(["teams": "false"], forKey: "setup.qwixx")
        let order = Array(ids.reversed())
        defaults.set(order, forKey: "setupOrder.qwixx")
        guard let request = game.quickStart(in: final, defaults: defaults) else { throw Check("No setup") }
        try require(request["members"] as? [String] == order, "Saved order ignored")
        try require(game.quickNames(request, in: final) == "Arthur · Léa", "Shortcut preview ignored saved order")
        let preferred = NamedSetup(name: "Friday", options: ["teams": "false"], order: ids)
        let stale = NamedSetup(name: "Weekend", options: ["teams": "false"], order: order + ["missing"])
        NamedSetup.write([preferred, stale], for: game.id, defaults: defaults)
        try require(NamedSetup.read(game.id, defaults: defaults) == [preferred, stale], "Lost a named lineup")
        let named = game.quickStart(in: final, defaults: defaults, preset: preferred)
        try require(named?["members"] as? [String] == ids, "A named setup used the last lineup")
        try require(game.quickStart(in: final, defaults: defaults, preset: stale) == nil,
                    "An invalid named setup started the last match")
        try require(stale.replacingPlayer("missing", with: ids[0]).order == order, "Duplicate after profile merge")
        NamedSetup.write([], for: game.id, defaults: defaults)
        try require(NamedSetup.read(game.id, defaults: defaults).isEmpty, "Could not delete saved setups")
        let other = try scenario.view("create", request)
        try require(other.competitions?.first?.played.count == 1, "Quick start altered game night")
        defaults.set(order + ["missing"], forKey: "setupOrder.qwixx")
        try require(
            game.quickStart(in: final, defaults: defaults)?["repeatId"] as? String == id,
            "The shortcut silently dropped a missing player")
        let replay = try scenario.view("rematch", ["id": id])
        try require(replay.match?.series?.standings.first?.wins == 1, "Missing series score")
        let championship = try scenario.view("competition", [
            "name": "Friends", "format": "championship", "members": ids, "firstDay": 20600, "gameId": "qwixx",
        ])
        let schedule = championship.competitions?.first?.schedule
        try require(schedule?.first?.day == 20600, "The calendar day changed")
        try require(schedule?.first?.fixtures.first?.active == true, "Missing active fixture")
        let tournament = try scenario.view("competition", [
            "name": "Darts", "format": "league", "members": ids, "gameId": "darts",
        ])
        guard let source = tournament.competitions?.first,
              let darts = tournament.games.first(where: { $0.id == "darts" }) else { throw Check("Missing tournament") }
        let rules = ["start": "501", "doubleOut": "true", "legs": "bestOf2", "cork": "2"]
        _ = try scenario.view("create", [
            "competitionId": source.id, "expected": 0, "gameId": darts.id, "values": rules,
        ])
        let duplicate = try scenario.view("competition", [
            "name": "Darts 2", "format": source.format, "members": source.members ?? [],
            "gameId": source.gameId, "repeatId": source.id,
        ])
        guard let copy = duplicate.competitions?.first,
              let preset = copy.next?.presets?.first(where: { $0.gameId == darts.id })
        else { throw Check("No replay settings") }
        let restored = darts.restoredOptions(preset.values)
        try require(copy.played.isEmpty && copy.pending == nil && copy.members == ids
            && restored["cork"] == nil && restored["start"] == "501" && restored["legs"] == "bestOf2"
            && restored["doubleOut"] == "true", "Event replay dropped rules or copied the old cork")

        guard var fixture = night.next else { throw Check("Missing fixture") }
        fixture.presets = ["petanque", "darts", "qwixx"].map { .init(gameId: $0, values: [:]) }
        let choices = [game, darts]
        try require(fixture.preferredGame(in: choices, selected: "", played: 0)?.id == "darts",
                    "Unavailable games changed the first replay choice")
        try require(fixture.preferredGame(in: choices, selected: "petanque", played: 1)?.id == "qwixx",
                    "A stale selection displaced the next available replay game")
        try require(fixture.preferredGame(in: choices, selected: "darts", played: 1)?.id == "darts",
                    "Replay replaced a manual choice")
        try require(fixture.preferredGame(in: [], selected: "darts", played: 0) == nil,
                    "Offered a game outside the collection")
        try verifyPartyShortcut(script: script, defaults: defaults)
    }

    private static func verifyPartyShortcut(script: URL, defaults: UserDefaults) throws {
        let scenario = try Scenario(script: script)
        let players = try scenario.addPlayers(["Ana", "Bo", "Cam", "Dan"])
        try scenario.send("team", ["name": "Blue", "members": Array(players.prefix(2))])
        try scenario.send("team", ["name": "Red", "members": Array(players.suffix(2))])
        let library = try scenario.view("partyDeck", [
            "action": "save", "name": "Friday", "members": ["Moon", "Sun"],
        ])
        guard var game = library.games.first(where: { $0.id == "times-up" }),
              let deck = library.partyDecks?.first else { throw Check("Missing Time’s Up! deck") }
        game.quickId = "other-match"
        defaults.set(library.teams.map(\.id), forKey: "setupOrder.times-up")
        let config = ["teams": "true", "partyDeck": deck.id, "cardCount": "2"]
        defaults.set(config, forKey: "setup.times-up")
        let request = game.quickStart(in: library, defaults: defaults)
        try require((request?["values"] as? [String: String])?["partyDeck"] == deck.id,
                    "A full-size draw lost its deck")
        defaults.set(["teams": "true", "partyDeck": deck.id, "cardCount": "3"], forKey: "setup.times-up")
        try require(game.quickStart(in: library, defaults: defaults) == nil,
                    "A synced setup tried to draw too many cards from the local deck")
        defaults.set(config, forKey: "setup.times-up")
        let deleted = try scenario.view("partyDeck", ["action": "delete", "id": deck.id])
        try require(game.quickStart(in: deleted, defaults: defaults) == nil,
                    "A deleted deck started a different match")
        defaults.set(["teams": "true"], forKey: "setup.times-up")
        try require(game.quickStart(in: deleted, defaults: defaults)?["members"] as? [String] == library.teams.map(\.id),
                    "A setup with physical cards still requires a private deck")
    }

    private static func verifyLiteralTranslations() throws {
        let app = URL(fileURLWithPath: "ios/App/App", isDirectory: true)
        guard let files = FileManager.default.enumerator(at: app, includingPropertiesForKeys: nil)
        else { throw Check("Cannot read iOS app sources") }
        var keys = Set<String>()
        for case let file as URL in files where file.pathExtension == "swift" {
            let source = try String(contentsOf: file, encoding: .utf8)
            for call in source.matches(of: #/\bL\(\s*"([^"\\]+)"\s*\)/#) {
                keys.insert(String(call.1))
            }
        }
        try require(!keys.isEmpty, "No literal localization calls found")
        for locale in ["en", "fr"] {
            let url = app.appendingPathComponent("\(locale).lproj/Localizable.strings")
            let data = try Data(contentsOf: url)
            let table = try PropertyListSerialization.propertyList(from: data, format: nil)
            guard let strings = table as? [String: String] else { throw Check("Invalid \(locale) catalog") }
            let missing = keys.filter { strings[$0]?.isEmpty != false }
            try require(missing.isEmpty, "Missing \(locale) translations: \(missing.sorted())")
        }
    }

    static func verifySetup(_ games: [Game]) throws {
        try verifyLiteralTranslations()
        for gameID in ["darts", "cricket"] {
            guard let game = games.first(where: { $0.id == gameID }) else {
                throw Check("Missing darts game")
            }
            try require(game.allowsSets(["legs": "bestOf2"]), "Best-of series must allow sets")
            try require(!game.allowsSets(["legs": "1"]), "Single-leg games must not offer sets")
            let invalid = game.restoredOptions(["cork": "1", "legs": "invalid", "sets": "2"])
            try require(invalid.isEmpty, "Invalid preset or stale cork was restored")
            let long = game.restoredOptions(["legs": "bestOf8", "sets": "2"])
            try require(long == ["legs": "bestOf8"], "Too many legs in a set")
            let series = ["legs": "bestOf2", "sets": "2", "startingRule": "loser"]
            try require(game.participantLimit(series) == 2, "A series can only have two sides")
            try require(game.restoredOptions(series) == series, "Valid match settings dropped")
            var single = series
            single["legs"] = "1"
            try require(game.activeOptions(single) == ["legs": "1"], "Stale multi-leg settings")
        }
        guard let six = games.first(where: { $0.id == "6-qui-prend" }),
            let timer = games.first(where: { $0.id == "times-up" })
        else { throw Check("Missing setup metadata") }
        let regular = ["passCards": "true", "variableRows": "true"]
        var surprises = regular
        surprises["expansion"] = "surprises"
        try require(
            six.participantLimit(regular) == 10 && six.restoredOptions(regular) == regular,
            "Unexpected 6 nimmt! settings")
        try require(
            six.participantLimit(surprises) == 8
                && six.restoredOptions(surprises) == [
                    "expansion": "surprises", "passCards": "false", "variableRows": "false",
                ],
            "Incompatible 6 nimmt! expansion or player limit")
        let invalid = timer.restoredOptions(["durationSeconds": "0", "cardCount": "1001", "unknown": "200"])
        try require(invalid.isEmpty, "Invalid values restored into timer fields")
        let deck = PartyDeck(id: "party", name: "Friday", count: 42)
        try require(!deck.exceedsDrawLimit("42"), "Drawing all 42 cards must be allowed")
        try require(deck.exceedsDrawLimit("43"), "Drawing 43 cards from a 42-card deck must be blocked")
        var lineup = SetupLineup()
        lineup.apply(["missing", "b", "b", "a", "c"], available: ["a", "b", "c"], limit: 2)
        try require(lineup.adjusted && lineup.members == ["b", "a"], "Invalid favorite or lost order")
        lineup.corkWinner = "b"
        lineup.members.reverse()
        try require(lineup.corkWinner == "b", "Reordering changed the cork winner")
        lineup.members.removeFirst()
        try require(lineup.corkWinner.isEmpty, "Hidden stale cork after returning to one player")
        lineup.add("a", limit: 2)
        lineup.add("c", limit: 2)
        try require(lineup.members == ["b", "a"] && !lineup.adjusted, "New player exceeded the limit")
        lineup.corkWinner = "a"
        lineup.switchMode()
        lineup.add("team", limit: 2)
        lineup.add("team", limit: 2)
        lineup.add(nil, limit: 2)
        try require(lineup.members == ["team"] && lineup.corkWinner.isEmpty, "Mixed teams and players")
        lineup.switchMode()
        try require(lineup.members == ["b", "a"], "Changing mode lost the player order")
        lineup.corkWinner = "b"
        lineup.apply(["a", "b"], available: ["a", "b"], limit: 2)
        try require(!lineup.adjusted && lineup.corkWinner.isEmpty, "Restoring a favorite reused the cork")
    }
}
