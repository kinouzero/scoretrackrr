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
                waiting.dartsThrown.count == 3 && waiting.canUndo
                    && waiting.dartCorrections?.count == 3
                    && waiting.dartCorrections?[1].correction?.first(where: { $0.id == "multiplier" })?.value == "2",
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
                next.thrower?.id == members[1] && next.entries(for: .idle).map(\.id) == [manual]
                    && next.dartCorrections == nil,
                "Offline handoff did not restore manual scoring for the next player")

            guard kind == "darts" else { continue }
            _ = try call("cancel")
            let series = try scenario.start(
                kind, members: members,
                values: ["entry": "visit", "start": "101", "legs": "2", "sets": "2", "doubleOut": "false"])
            id = series.id
            let scored = try call("score", ["action": "visit", "values": ["total": "101"]])
            let leg = try card(scored)
            try require(scored.audienceSound == "legWin", "Manual visit total lost the winning cheer")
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

    @MainActor static func verifyBoardRematch(script: URL, root: URL) async throws {
        UserDefaults.standard.register(defaults: ["sounds": false])
        for kind in ["darts", "cricket"] {
            let directory = root.appendingPathComponent("board-rematch-" + kind)
            let store = try await launchStore(in: directory, script: script)
            let members = try ["Alice", "Bob"].map { name -> String in
                guard let id = store.run("player", ["name": name])?.savedId else { throw Check("Missing player") }
                return id
            }
            let options = kind == "darts" ? ["entry": "visit", "start": "101"] : [:]
            guard let initial = store.run("create", ["gameId": kind, "members": members, "values": options])?.view?.match
            else { throw Check("Cannot start " + kind) }
            if kind == "cricket" {
                for hits in ["3.4@6.0@1.4@", "OUT@OUT@OUT@", "10.0@11.3@3.1@", "OUT@OUT@OUT@"] {
                    try require(store.run("board", ["id": initial.id, "frame": hits]) != nil, "Cricket setup failed")
                    try require(store.run("score", ["id": initial.id, "action": "handoff"]) != nil, "Cannot advance")
                }
            }

            let board = GranBoard()
            store.attachBoard(board, to: initial)
            board.toggle(initial.id) { _ in nil }
            board.subscribed(to: UUID())
            let obsolete = board.onFrame
            let last = kind == "darts" ? "3.4@3.6@2.3@" : "4.0@8.0@"
            board.receive(Data((last + "10.").utf8))
            guard let final = store.library.match, final.status == "finished" else { throw Check("No result: " + kind) }
            store.detachBoard(board, from: final)
            board.receive(Data("0@BTN@3.4@".utf8))
            try require(board.status == .connected && board.matchID == final.id && board.onFrame == nil
                && store.library.match?.revision == final.revision, "Result screen lost the link or accepted a throw")

            store.rematch(final, board: board)
            guard let next = store.library.match, next.id != final.id, next.status == "in_progress" else {
                throw Check("Missing rematch")
            }
            try require(board.matchID == next.id && board.status == .connected, "Rematch disconnected the board")
            // Split the first hit across both SwiftUI lifecycle callbacks, in either order.
            board.receive(Data("BTN@3.".utf8))
            if kind == "darts" { store.detachBoard(board, from: final) }
            store.attachBoard(board, to: next)
            if kind == "cricket" { store.detachBoard(board, from: final) }
            obsolete?("OUT@")
            store.rematch(final, board: board)
            board.receive(Data("4@".utf8))
            guard let first = store.library.match else { throw Check("Lost the new match") }
            try require(first.id == next.id && first.dartsThrown == ["T20"] && first.thrower?.id == members[1]
                && first.entries(for: board.status).isEmpty, "First rematch hit missed, repeated or credited to the winner")
            try require(kind == "darts" ? first.thrower?.score == "41" : first.thrower?.marks?.contains(3) == true,
                "Incorrect rematch total or Cricket marks")
            store.pause(first, board: board)
            try require(board.status == .idle && board.onFrame == nil, "Pause kept the rematch board reserved")
        }
        try await verifyBoardExit(script: script, root: root)
    }

    @MainActor private static func verifyBoardExit(script: URL, root: URL) async throws {
        let store = try await launchStore(in: root.appendingPathComponent("board-exit"), script: script)
        let (initial, _, members) = try visitFixture(store)
        let board = GranBoard()
        store.attachBoard(board, to: initial)
        guard let final = store.run("score", ["id": initial.id, "action": "visit", "values": ["total": "101"]])?.view?.match
        else { throw Check("No manual result") }
        store.rematch(final, board: board)
        guard let next = store.library.match else { throw Check("Missing manual rematch") }
        store.attachBoard(board, to: next)
        store.detachBoard(board, from: final)
        try require(board.matchID == nil && board.onFrame != nil, "A manual rematch lost its future board callback")
        board.toggle(next.id) { _ in nil }
        board.subscribed(to: UUID())
        board.receive(Data("10.0@4.0@".utf8))
        guard let won = store.library.match, won.status == "finished" else { throw Check("Board did not register a win") }
        store.detachBoard(board, from: won)
        store.foreground = false
        store.detachBoard(board, from: won)
        store.foreground = true
        store.attachBoard(board, to: won)
        try require(board.status == .connected && board.onFrame == nil, "Returning to the result lost the link")
        // The tab bar clears openMatch before the scorecard disappears.
        store.openMatch = nil
        store.area = .games
        store.detachBoard(board, from: won)
        try require(board.matchID == nil && board.status == .idle, "Leaving the result reserved the board")

        let others = ["Camille", "Dani"].compactMap { store.run("player", ["name": $0])?.savedId }
        guard let other = store.run("create", ["gameId": "yams", "tableName": "B", "members": others])?.view?.match,
            let table = store.run("create", ["gameId": "darts", "tableName": "A", "members": members])?.view?.match
        else { throw Check("Cannot start both tables") }
        store.attachBoard(board, to: table)
        board.toggle(table.id) { _ in nil }
        board.subscribed(to: UUID())
        store.closeTable(won.id, board: board)
        try require(board.matchID == table.id && board.onFrame != nil, "A rejected close released the board")
        store.closeTable(other.id, board: board)
        try require(store.openMatch == table.id && store.library.playTables?.count == 1
            && board.matchID == table.id && board.status == .connected && board.onFrame != nil,
            "Freeing an unrelated table interrupted the match")
        store.closeTable(table.id, board: board)
        try require(board.matchID == nil && board.onFrame == nil && store.openMatch == nil && store.library.active == nil,
            "Freeing the active table kept its board reserved")

        guard let dice = store.run("create", ["gameId": "qwixx", "members": members])?.view?.match,
            let result = store.run("score", ["id": dice.id, "action": "score", "values": ["p0_blue": "4"]])?.view?.match
        else { throw Check("Cannot finish Qwixx") }
        store.rematch(result, board: board)
        try require(store.openMatch != dice.id && store.library.active?.gameId == "qwixx" && board.matchID == nil,
            "A manual game could not start a rematch without Bluetooth")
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
                && result?.session?.audience.players.first?.role == .winner
                && result?.sound == "win" && result?.audienceSound == "win"
                && result?.boardWrites?.first?.count == 20,
            "X01 practice did not decode a winning double bull and its feedback")
        let doubles = try scenario.send("dartsLab", [
            "action": "start", "values": ["mode": "bobs27"],
        ]).lab
        guard let saved = doubles?.data, doubles?.session?.target == "D1" else {
            throw Check("Bob’s 27 did not start at double one")
        }
        let first = try scenario.send("dartsLab", [
            "action": "throw", "data": saved, "values": ["sector": "1", "multiplier": "2"],
        ]).lab
        guard let progress = first?.data else { throw Check("Missing double practice progress") }
        let before = try scenario.send("dartsLab", ["action": "stats"]).lab?.reports
        try require(before?.isEmpty == true, "Practice changed the standings")
        let restored = try scenario.send("dartsLab", ["action": "resume", "data": progress]).lab?.session
        try require(
            restored?.mode == "bobs27" && restored?.score == 29 && restored?.hits == 1
                && restored?.visits == 0 && restored?.visitCount == 21 && restored?.target == "D1",
            "The practice session should survive opening the reports")
        let people = try scenario.addPlayers(["Ada", "Ben"])
        let order = String(decoding: try JSONEncoder().encode(people), as: UTF8.self)
        let challenge = try scenario.send("dartsLab", [
            "action": "start", "values": ["mode": "targets", "targets": "202", "players": order],
        ]).lab
        guard let series = challenge?.data else { throw Check("Missing practice challenge") }
        let board = try scenario.send("dartsLab", [
            "action": "board", "data": series, "values": ["frame": "3.6@3.4@3.3@BTN@3.6@3.6@OUT@"],
        ]).lab?.session
        try require(
            board?.table?.players.map(\.name) == ["Ben", "Ada"]
                && board?.table?.players.map(\.attempts) == [3, 3]
                && board?.table?.players.map(\.score) == [2, 1],
            "A target challenge changed the exercise or lost the players’ individual accuracy")
        let game = try scenario.start("darts", members: people, values: ["start": "101", "doubleOut": "true"])
        let alternatives = try scenario.view("match", ["id": game.id, "checkoutPage": 1]).match
        try require(
            game.bestCheckout != nil && game.bestCheckout == game.checkouts.first
                && alternatives?.checkoutPage == 1 && alternatives?.bestCheckout == game.bestCheckout,
            "Viewing a second checkout page replaced the recommendation for the current throw")
        try scenario.send("board", ["id": game.id, "frame": "10.0@4.0@"])
        let report = try scenario.send("dartsLab", ["action": "stats"]).lab?.reports?.first
        try require(
            report?.id == people[0] && report?.ppr == 101 && report?.finishes == 1
                && report?.mpr == nil && report?.distribution[21][1] == 1,
            "The native report lost player-level dart positions or totals")
    }
}
