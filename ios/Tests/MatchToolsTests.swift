import Foundation

extension EngineTests {
    @MainActor static func verifyMatchTools(root: URL, script: URL) async throws {
        let suite = "match-tools-" + UUID().uuidString
        guard let defaults = UserDefaults(suiteName: suite) else { throw Check("Cannot isolate drafts") }
        defer { defaults.removePersistentDomain(forName: suite) }
        let local = root.appendingPathComponent("match-tools")
        let drafts = ScoreDrafts(defaults: defaults)
        func launch(from url: URL? = nil) async throws -> ScoreStore {
            try await launchStore(
                in: local, script: script, drafts: ScoreDrafts(defaults: defaults), liveScoreURL: url)
        }
        var store = try await launch()
        let (match, input, members) = try visitFixture(store)
        let entry = ScoreDraft(action: "visit", values: ["total": "31"])
        store.saveDraft(entry, for: match)
        do {
            _ = try store.diagnose("TEST")
            throw Check("A diagnostic interrupted the active match")
        } catch EngineFailure.invalid {}

        store = try await launch()
        guard let active = store.library.active, active.id == match.id else {
            throw Check("Cold launch lost the active match")
        }
        try require(store.openMatch == nil, "Cold launch unexpectedly opened the score sheet")
        store.openLiveScore(URL(string: "scoretrackrr://resume?match=untrusted")!)
        try require(store.openMatch == nil, "A URL parameter selected a match")
        store.editing = true
        store.openLiveScore(ScoreActivity.resumeURL)
        try require(store.openMatch == nil, "A Live Activity interrupted an edit")
        store.editing = false
        store.openLiveScore(ScoreActivity.resumeURL)
        try require(
            store.openMatch == match.id && store.draft(for: match) == entry, "Reopening a match lost input")
        let invalid = store.run("score", ["id": match.id, "action": "visit", "values": ["total": "181"]])
        try require(invalid == nil && store.draft(for: match) == entry, "A rejected score cleared the draft")
        guard store.run("pause", ["id": match.id]) != nil else { throw Check("Cannot pause") }
        store = try await launch(from: ScoreActivity.resumeURL)
        try require(
            store.openMatch == nil && store.library.active == nil, "A stale Live Activity resumed a paused match")

        let url = local.appendingPathComponent("Library.json")
        let before = try LibraryFiles.read(url)
        let probe = try store.diagnose("10.0@BTN@4.0@")
        try require(
            probe.button == true
                && probe.hits == [
                    DiagnosticHit(sector: 17, multiplier: 3), DiagnosticHit(sector: 25, multiplier: 2),
                ] && probe.sound == "doubleBull" && probe.view == nil && probe.state == nil,
            "The board probe returned the wrong button, hit, sound or mutation")
        let red = try store.diagnose("RED")
        let test = try store.diagnose("TEST")
        try require(
            red.boardWrites == [Array(repeating: 1, count: 20)] && test.sound == "triple"
                && (test.hits ?? []).isEmpty,
            "LED/preview commands fabricated throws or lost their feedback")
        try require(try LibraryFiles.read(url) == before, "A diagnostic changed the score file")

        guard let resumed = store.run("resume", ["id": match.id])?.view?.match else {
            throw Check("Cannot resume the paused draft")
        }
        try require(store.draft(for: resumed) == entry, "Pause/resume discarded unsubmitted points")
        store = try await launch(from: ScoreActivity.resumeURL)
        try require(
            store.openMatch == match.id && store.draft(for: resumed) == entry, "Cold Live Activity launch lost input")
        guard
            let accepted = store.run(
                "score", ["id": match.id, "action": "visit", "values": entry.values]
            )?.view?.match
        else { throw Check("Cannot submit input") }
        let progress = try store.insights(["action": "chart", "id": match.id])
        let suggestions = try store.insights(["action": "suggest", "members": members, "minutes": 25])
        try require(
            progress.chart?.lines.first?.values == [101, 70] && progress.chart?.turns == [0, 1]
                && suggestions.suggestions?.contains(where: { $0.id == "darts" }) == true
                && store.openMatch == match.id && progress.state == nil,
            "Reading the score timeline lost a visit or changed the active match")
        let audience = store.library.audience(for: store.openMatch)
        try require(
            audience?.players.map(\.score) == ["70", "101"]
                && audience?.players.last?.role == .active
                && store.library.audience(for: nil) == nil
                && store.library.audience(for: "different-match") == nil,
            "The external display must follow the open scorecard only")
        let activity = accepted.remoteMatch(controls: false).liveScore
        let serialized = String(decoding: try JSONEncoder().encode(activity), as: UTF8.self)
        try require(
            activity.scores == ["70", "101"] && activity.turn == 1
                && activity.summary(limit: 2) == "70 · 101" && activity.summary(limit: 1) == "70  +1",
            "A Live Activity lost the scores or the current turn")
        try require(
            !serialized.contains("Alice") && !serialized.contains("Bob") && !serialized.contains(match.id)
                && members.allSatisfy { !serialized.contains($0) },
            "The Lock Screen received private match or player details")
        try require(!drafts.contains(match.id), "Submitting a score left the draft in storage")
        store.saveDraft(entry, for: resumed)
        try require(!drafts.contains(match.id), "A late text update overwrote the current turn")
        drafts.save(entry, for: resumed)
        try require(store.draft(for: accepted) == nil && !drafts.contains(match.id), "Accepted a stale draft")
        store.saveDraft(entry, for: accepted)
        guard let other = store.run("create", input)?.view?.match else {
            throw Check("Cannot start a second game")
        }
        try require(store.draft(for: other) == nil, "A new game inherited another game's draft")
        store.saveDraft(entry, for: other)
        guard let reopened = store.run("resume", ["id": match.id])?.view?.match else {
            throw Check("Cannot switch back to the first game")
        }
        try require(store.draft(for: reopened) == entry, "Automatic pause lost a draft")
        _ = store.run("cancel", ["id": match.id, "revision": reopened.revision])
        try require(
            !drafts.contains(match.id) && drafts.contains(other.id), "Cancellation purged the wrong draft")
        _ = store.run("deleteMatch", ["id": other.id])
        try require(!drafts.contains(other.id), "Deleting a paused match left a draft")
    }
}
