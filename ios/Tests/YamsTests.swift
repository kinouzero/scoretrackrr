import Foundation

extension EngineTests {
    static func verifyYams(script: URL) throws {
        let scenario = try Scenario(script: script)
        let players = try scenario.addPlayers(["Alice", "Bob"])
        let match = try scenario.start(
            "yams", members: players,
            values: ["fixedFourKind": "true", "smallStraight": "19", "largeStraight": "71"])
        guard let manual = match.actions.first(where: { $0.id == "score" }),
            let dice = match.actions.first(where: { $0.id == "dice" }),
            let points = manual.fields.first(where: { $0.id == "points" }),
            let scores = points.scoresByCategory
        else { throw Check("Missing Yams manual score descriptors") }
        try require(points.value.isEmpty && !manual.isReady([:]), "An unselected Yams score scratched a cell")
        try require(manual.isReady(["points": "0"]), "Cannot explicitly score zero on the initial category")
        try require(scores["3"] == [0, 4, 8, 12, 16, 20], "Wrong scores for fours")
        try require(
            scores["7"] == [0, 40] && scores["9"] == [0, 19] && scores["10"] == [0, 71],
            "Manual scores ignored configured Yams rules")
        var input = ["points": "4"]
        manual.selectCategory("0", in: &input)
        try require(input["category"] == "0" && input["points"] == "4",
            "The first category should be selected only after the player taps it")
        manual.selectCategory("3", in: &input)
        try require(input["points"] == nil && !manual.isReady(input), "A new cell inherited a valid score")
        input["points"] = "11"
        try require(!manual.isReady(input), "An impossible total passed validation before preview")
        input["points"] = "12"
        manual.selectCategory("3", in: &input)
        try require(manual.isReady(input), "Tapping the selected cell lost the draft")
        let args: [String: Any] = [
            "id": match.id, "entryRevision": match.entryRevision, "action": manual.id, "values": input,
        ]
        try require(
            try scenario.send("preview", args).preview?.isEmpty == false, "Cannot preview a valid Yams total")
        for category in ["6", "12"] {
            for score in -1...31 {
                let allowed = score == 0 || (5...30).contains(score)
                try require(
                    manual.isReady(["category": category, "points": String(score)]) == allowed,
                    "Incorrect Yams manual range for category \(category) and score \(score)")
            }
        }
        guard let next = try scenario.send("score", args).view?.match,
            let action = next.actions.first(where: { $0.id == "score" })
        else { throw Check("Missing second turn") }
        try require(
            next.entryRevision != match.entryRevision && next.players[1].active && !action.isReady([:]),
            "The next player did not get a fresh Yams draft")
        var roll = ["d1": "4", "d2": "4", "d3": "4", "d4": "2", "d5": "6", "points": "25"]
        dice.selectCategory("3", in: &roll)
        try require(
            roll["points"] == nil && dice.isReady(roll), "Changing cells lost the dice or retained points")
        let assisted = try scenario.send(
            "score",
            [
                "id": next.id, "entryRevision": next.entryRevision, "action": dice.id, "values": roll,
            ])
        guard let again = assisted.view?.match, let repeated = again.actions.first(where: { $0.id == "score" })
        else { throw Check("Missing following Yams turn") }
        try require(
            again.players[0].active && again.players.allSatisfy { $0.grid?[3] == 12 },
            "Manual and assisted scores differ")
        try require(!repeated.isReady(input), "A previously filled cell remained selectable")
        guard var scan = CameraReading.merged([6, 6, 6, 6, 6], expected: 5, into: [:]),
            let assistedAction = again.actions.first(where: { $0.id == "dice" })
        else { throw Check("Cannot scan dice for the next turn") }
        try require(scan["category"] == nil, "Scanning selected the first empty row")
        assistedAction.selectCategory("5", in: &scan)
        let scored = try scenario.view("score", [
            "id": again.id, "entryRevision": again.entryRevision, "action": "dice", "values": scan,
        ])
        guard let cells = scored.match?.players.first?.grid else { throw Check("Missing score grid") }
        try require(cells[0] == nil && cells[5] == 30, "The roll was entered in a different category")
    }
}
