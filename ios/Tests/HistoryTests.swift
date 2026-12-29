import Foundation

extension EngineTests {
    @MainActor static func verifyHistory(root: URL, script: URL) async throws {
        func time(_ value: String, _ language: String) -> String? {
            let item = HistoryEntry(sequence: 1, kind: "start", label: "", timestamp: value, superseded: false)
            return item.localTime(
                locale: Locale(identifier: language), timeZone: TimeZone(secondsFromGMT: 7200)!)
        }
        let seconds = "2026-03-07T01:02:03Z"
        for language in ["fr_FR", "en_US"] {
            let local = time(seconds, language)
            try require(
                local?.contains("3:02:03") == true && local == time("2026-03-07T01:02:03.456Z", language),
                "History ignored local time or required fractional seconds")
        }
        try require(time(seconds, "fr_FR") != time(seconds, "en_US"), "Ignored history locale")
        try require(time("invalid", "fr_FR") == nil, "Invalid timestamps must not replace the label")

        let local = root.appendingPathComponent("history")
        let store = try await launchStore(in: local, script: script)
        let id = try visitFixture(store).match.id
        @discardableResult
        func send(_ op: String, _ params: [String: Any]) throws -> Match {
            var args = params
            args["id"] = id
            guard let match = store.run(op, args)?.view?.match else { throw Check("History fixture: " + op) }
            return match
        }
        func rejects(_ revision: String, _ page: Int) throws {
            do {
                _ = try store.history(id: id, revision: revision, page: page)
                throw Check("Outdated or invalid history page accepted: \(page)")
            } catch EngineFailure.invalid {}
        }
        let visit: [String: Any] = ["action": "visit", "values": ["total": "12"]]
        let first = try send("score", visit)
        try send("undo", ["revision": first.revision])
        for _ in 0..<9 { try send("score", visit) }
        let current = try send("match", ["checkoutPage": 1])
        let newest = current.history
        try require(
            newest.total == 12 && newest.page == 0 && newest.pages == 2 && newest.entries.count == 10
                && newest.entries.last?.kind == "undo", "Unexpected first page or undo position")
        let file = local.appendingPathComponent("Library.json")
        let before = try LibraryFiles.read(file)
        let older = try store.history(id: id, revision: current.revision, page: 1)
        try require(
            older.entries.map(\.sequence) == [2, 1] && older.entries.last?.kind == "start"
                && older.entries.first?.superseded == true && older.entries.first?.label.contains("12") == true,
            "The original score disappeared after undo or paging")
        try require(try store.history(id: id, revision: current.revision, page: 0) == newest, "Lost first page")
        try rejects(first.revision, 1)
        try rejects(current.revision, -1)
        try rejects(current.revision, 2)
        try require(try LibraryFiles.read(file) == before, "History changed private storage")
        try require(
            current.checkoutPage == 1 && store.library.match?.checkoutPage == 1
                && store.library.match?.entryRevision == current.entryRevision && store.problem == nil,
            "Browsing replaced the current checkout page, score entry, or global error")
        let waiting = try send("board", ["frame": "OUT@OUT@OUT@"])
        try require(waiting.pendingOwner != nil, "Missing physical handoff")
        try rejects(current.revision, 1)
        _ = try store.history(id: id, revision: waiting.revision, page: 1)
        let released = try send("board", ["frame": "BTN@"])
        try require(
            released.pendingOwner == nil && released.history == waiting.history,
            "Browsing history disrupted the physical handoff")
        try rejects(waiting.revision, 0)
    }
}
