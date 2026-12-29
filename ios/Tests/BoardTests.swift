import Foundation

extension EngineTests {
    static func verifyNotifications() throws {
        var packets = BoardInput()
        let start = ContinuousClock.now
        func frames(_ chunk: String, after milliseconds: Int = 0) -> [String] {
            packets.decode(Data(chunk.utf8), at: start + .milliseconds(milliseconds))
        }

        try require(frames("10.").isEmpty, "A partial sector was emitted")
        try require(frames("0@\nOUT@BTN@BTN@") == ["10.0@OUT@BTN@"], "Fragmented or repeated BLE notification")
        try require(
            frames("3.4@3.4@BTN@", after: 100) == ["3.4@3.4@"], "Lost identical darts or repeated button")
        try require(frames("BT").isEmpty, "Premature button")
        packets.discardFragment()
        try require(frames("N@BTN@", after: 420).isEmpty, "A reconnection reset button debounce")
        try require(frames("BTN@", after: 500) == ["BTN@"], "The button stayed locked")
        packets.advanced(at: start + .seconds(1))
        try require(
            frames("BTN@", after: 1200).isEmpty, "A button echo skipped the new leg after manual advancement")
        _ = frames("3.")
        _ = packets.decode(nil)
        try require(frames("4@").isEmpty, "A failed notification fabricated a dart")
        _ = frames("abcdef")
        try require(frames("3.4@OUT@") == ["OUT@"], "An oversized token became a valid dart")
        _ = frames("10.0")
        let long = "@" + String(repeating: "OUT@", count: 63)
        let batch = frames(long)
        try require(
            batch.allSatisfy { $0.utf8.count <= 256 } && batch.joined() == "10.0" + long,
            "Notification batching exceeded the bridge limit or lost hits")
        try require(
            GranBoard.Status.connected.disconnected == .reconnecting, "Unexpected disconnect closed the session"
        )
        try require(GranBoard.Status.finishing.disconnected == .idle, "Board retried after match completion")
    }

    static func verifyBoardHandoff(script: URL) throws {
        try verifyPractice(script: script)
        for kind in ["darts", "cricket"] {
            let scenario = try Scenario(script: script)
            let members = try scenario.addPlayers(["Alice", "Leo"])
            let options = kind == "darts" ? ["entry": "visit"] : [:]
            let initial = try scenario.start(kind, members: members, values: options)
            var id = initial.id
            func call(_ op: String, _ extra: [String: Any] = [:]) throws -> EngineReply {
                var params = extra
                params["id"] = id
                return try scenario.send(op, params)
            }
            func card(_ result: EngineReply) throws -> Match {
                guard let match = result.view?.match else { throw Check("Missing scorecard for " + kind) }
                return match
            }
            let manual = kind == "darts" ? "visit" : "dart"
            try require(initial.entries(for: .idle).map(\.id) == [manual], "Incorrect manual entry")
            try require(initial.entries(for: .connected).isEmpty, "Connected board still accepts manual scores")

            _ = try call("board", ["frame": "3.4@3.6@3.3@"])
            guard let paused = try call("pause").state else { throw Check("No paused library") }
            _ = try call("init", ["state": paused])
            let waiting = try card(call("resume"))
            try require(
                waiting.thrower?.id == members[0] && waiting.nextThrower?.id == members[1],
                "Paused handoff lost the last thrower or the next player")
            try require(
                waiting.dartsThrown.count == 3 && waiting.canUndo,
                "Waiting visit cannot be inspected or corrected")
            for status in [GranBoard.Status.searching, .reconnecting, .connected] {
                try require(
                    waiting.entries(for: status).isEmpty,
                    "\(kind): The board and screen can both advance (\(status))")
            }
            for status in [GranBoard.Status.idle, .failed] {
                try require(
                    waiting.entries(for: status).map(\.id) == ["handoff"],
                    "\(kind): No offline handoff (\(status))")
            }
            let undo = try call("undo", ["revision": waiting.revision])
            let correction = try card(undo)
            try require(
                undo.boardWrites?.first?.count == 20 && correction.dartsThrown.count == 2,
                "Undo did not restore the board and editable visit")
            let corrected = try card(call("board", ["frame": "OUT@"]))
            try require(corrected.pendingOwner == members[0], "Board failed to accept a correction")
            let next = try card(call("score", ["action": "handoff", "entryRevision": corrected.entryRevision]))
            try require(
                next.thrower?.id == members[1] && next.entries(for: .idle).map(\.id) == [manual],
                "Offline handoff did not restore manual scoring for the next player")

            guard kind == "darts" else { continue }
            _ = try call("cancel")
            let series = try scenario.start(
                kind, members: members,
                values: ["entry": "visit", "start": "101", "legs": "2", "sets": "2", "doubleOut": "false"])
            id = series.id
            let leg = try card(call("score", ["action": "visit", "values": ["total": "101"]]))
            try require(
                leg.thrower?.id == members[0] && leg.nextThrower?.id == members[1],
                "The winner of a manual leg was confused with its next starter")
            _ = try call("board", ["frame": "BTN@"])
            _ = try call("score", ["action": "visit", "values": ["total": "0"]])
            let set = try card(call("board", ["frame": "10.0@4.0@"]))
            try require(
                set.thrower?.sets == 1 && set.entries(for: .connected).map(\.id) == ["nextLeg"],
                "A set win did not expose the next set action")
            try require(set.nextThrower?.id == members[0], "The same player should open the next set")
            let started = try card(call("score", ["action": "nextLeg", "entryRevision": set.entryRevision]))
            try require(
                started.thrower?.legs == 0 && started.thrower?.sets == 1 && started.pendingOwner == nil,
                "New set did not reset the leg and handoff")
        }
    }

    private static func verifyPractice(script: URL) throws {
        let scenario = try Scenario(script: script)
        guard
            let memory = try scenario.send(
                "dartsLab",
                [
                    "action": "start", "values": ["mode": "x01", "start": "101", "doubleOut": "true"],
                ]
            ).lab?.data
        else { throw Check("Missing practice restore data") }
        let result = try scenario.send(
            "dartsLab",
            [
                "action": "board", "data": memory, "values": ["frame": "10.0@4.0@"],
            ]
        ).lab
        try require(
            result?.session?.status == "won" && result?.session?.distribution[21][1] == 1
                && result?.sound == "win" && result?.boardWrites?.first?.count == 20,
            "X01 practice did not decode a winning double bull and its feedback")
        let before = try scenario.send("dartsLab", ["action": "stats"]).lab?.reports
        try require(before?.isEmpty == true, "Practice changed the standings")
        let people = try scenario.addPlayers(["Ada", "Ben"])
        let game = try scenario.start("darts", members: people, values: ["start": "101", "doubleOut": "true"])
        try scenario.send("board", ["id": game.id, "frame": "10.0@4.0@"])
        let report = try scenario.send("dartsLab", ["action": "stats"]).lab?.reports?.first
        try require(
            report?.id == people[0] && report?.ppr == 101 && report?.finishes == 1
                && report?.mpr == nil && report?.distribution[21][1] == 1,
            "The native report lost player-level dart positions or totals")
    }
}
