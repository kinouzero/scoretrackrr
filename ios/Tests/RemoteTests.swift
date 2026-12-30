import Foundation

extension EngineTests {
    private struct VoiceCases: Decodable {
        struct Score: Decodable {
            let language, phrase: String
            let points: Int
        }
        let players: [String]
        let scores: [Score]
        let rejected: [String: [String]]
    }

    @MainActor static func verifyRemoteCommands(script: URL) throws {
        let file = URL(fileURLWithPath: "tests/fixtures/mobile/voice.json")
        let cases = try JSONDecoder().decode(VoiceCases.self, from: Data(contentsOf: file))
        let scenario = try Scenario(script: script)
        let ids = try scenario.addPlayers(cases.players)
        guard
            let game = try scenario.send(
                "create",
                [
                    "gameId": "darts", "members": ids,
                    "values": ["entry": "visit", "start": "101"],
                ]
            ).view?.match
        else { throw Check("Cannot start voice scoring fixture") }
        let initial = game.remoteMatch(controls: true)
        var twentyPoints: [String: RemoteAction] = [:]
        for example in cases.scores {
            guard
                let result = SpokenCommand.parse(
                    example.phrase, match: initial, language: example.language),
                result.action == .score, result.points == example.points, result.owner == ids.first,
                initial.accepts(result)
            else { throw Check("Incorrect spoken score: \(example.phrase)") }
            if example.points == 20 { twentyPoints[example.language] = result }
        }
        guard let command = twentyPoints["fr"], command == twentyPoints["en"]
        else { throw Check("Different results in English and French") }
        try require(
            !game.remoteMatch(controls: false).accepts(command), "Disabled controls accepted a score")
        for (language, phrases) in cases.rejected {
            for phrase in phrases {
                try require(
                    SpokenCommand.parse(phrase, match: initial, language: language) == nil,
                    "Accepted invalid voice score: \(phrase)")
            }
        }
        try require(
            SpokenCommand.parse(String(repeating: "1", count: 520), match: initial, language: "en")
                == nil,
            "Accepted oversized voice score")
        let spoken = try scenario.send("remote", command.parameters)
        try require(spoken.audienceSound == "single", "Voice scoring lost its audience effect")
        guard
            let next = spoken.view?.match?.remoteMatch(controls: true),
            let undo = SpokenCommand.parse("Undo last score", match: next, language: "en"),
            let skip = SpokenCommand.parse("Joueur suivant", match: next, language: "fr")
        else { throw Check("Missing actions after entering score") }
        try require(
            next.players[0].score == "81" && next.players[1].active && !next.accepts(command),
            "A stale voice command could affect the next player")
        try require(
            undo.action == .undo && skip.action == .next && undo.parameters["points"] == nil
                && skip.parameters["owner"] == nil, "Unexpected correction parameter")
        do {
            _ = try scenario.send("remote", command.parameters)
            throw Check("Replayed remote command")
        } catch EngineFailure.rejected {}
        let restored = try scenario.send("remote", undo.parameters).view?.match
        try require(restored?.players.first?.score == "101", "Voice undo did not restore the turn")

        guard
            let game = try scenario.send("create", ["gameId": "petanque", "members": ids, "values": [:]])
                .view?.match?.remoteMatch(controls: true)
        else { throw Check("Cannot start partner fixture") }
        try require(
            game.command(.score, points: 2) == nil && game.command(.next) == nil,
            "Missing owner or invalid next action")
        try require(
            SpokenCommand.parse("ajoute 2 points pour Alex", match: game, language: "fr")?.owner
                == ids.last,
            "Cannot choose a player in pétanque")
        let duplicate = RemoteMatch(
            id: game.id, revision: game.revision, title: game.title,
            players: game.players + [.init(id: "duplicate", name: "Zoe", score: "0", active: false)],
            rules: game.rules, canUndo: false, deadline: nil, seconds: nil)
        try require(
            SpokenCommand.parse("2 à Zoé", match: duplicate, language: "fr") == nil,
            "An ambiguous name must be refused")
    }
}
