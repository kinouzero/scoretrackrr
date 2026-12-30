import Foundation

// The command-line target exercises the real store without importing SwiftUI.
var appLanguage: String { "en" }

// swift-format-ignore: AlwaysUseLowerCamelCase
func L(_ key: String) -> String { key }

extension EngineTests {
    struct Check: Error, CustomStringConvertible {
        let description: String

        init(_ text: String, file: StaticString = #fileID, line: UInt = #line) {
            description = "\(file):\(line): \(text)"
        }
    }

    static func require(_ result: Bool, _ message: String, file: StaticString = #fileID, line: UInt = #line)
        throws
    {
        if !result { throw Check(message, file: file, line: line) }
    }

    // Keep the JavaScript context isolated per scenario and preserve typed command failures.
    struct Scenario {
        let engine: ScoringEngine
        let initial: Library
        private let language: String

        init(script: URL, lang: String = "fr") throws {
            engine = try ScoringEngine(script: script)
            language = lang
            guard let library = try engine.run("init", [:], lang: lang).view else {
                throw Check("Missing initial library for \(lang)")
            }
            initial = library
        }

        @discardableResult
        func send(_ operation: String, _ input: [String: Any] = [:]) throws -> EngineReply {
            try engine.run(operation, input, lang: language)
        }

        func view(
            _ operation: String = "view", _ input: [String: Any] = [:],
            file: StaticString = #fileID, line: UInt = #line
        ) throws -> Library {
            guard let library = try send(operation, input).view else {
                throw Check("Missing library after \(operation)", file: file, line: line)
            }
            return library
        }

        @discardableResult
        func addPlayers(_ names: [String]) throws -> [String] {
            try names.map { name in
                let result = try send("player", ["name": name])
                guard let id = result.savedId,
                    result.view?.players.contains(where: { $0.id == id && $0.name == name }) == true
                else { throw Check("Player did not round-trip: \(name)") }
                return id
            }
        }

        func start(
            _ game: String, members: [String], values: [String: String]? = nil, teams: Bool? = nil
        ) throws -> Match {
            var input: [String: Any] = ["gameId": game, "members": members]
            if let values { input["values"] = values }
            if let teams { input["teams"] = teams }
            guard let match = try view("create", input).match, match.gameId == game else {
                throw Check("Missing scorecard for \(game)")
            }
            return match
        }
    }

    @MainActor static func wait(
        _ message: String, timeout: Duration = .seconds(10),
        file: StaticString = #fileID, line: UInt = #line, until ready: () -> Bool
    ) async throws {
        let deadline = ContinuousClock.now + timeout
        while !ready() {
            guard ContinuousClock.now < deadline else {
                throw Check("Timed out: \(message)", file: file, line: line)
            }
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    @MainActor static func launchStore(
        in directory: URL, script: URL, cloud: CloudDrive? = nil, drafts: ScoreDrafts = ScoreDrafts(),
        liveScoreURL: URL? = nil, preferences: UserDefaults = .standard
    ) async throws -> ScoreStore {
        let files = LibraryFiles(root: directory, legacy: directory)
        let drive = cloud ?? CloudDrive(root: directory, identity: { nil }, container: { nil })
        let store = ScoreStore(
            files: files, cloud: drive, drafts: drafts, preferences: preferences, script: script)
        if let liveScoreURL { store.openLiveScore(liveScoreURL) }
        store.launch()
        let fixture = directory.lastPathComponent
        try await wait("Opening \(fixture)") { store.opening == nil }
        guard store.loaded else { throw Check("Cannot open \(fixture): \(store.problem ?? "unknown error")") }
        return store
    }

    @MainActor static func visitFixture(_ store: ScoreStore) throws
        -> (match: Match, request: [String: Any], members: [String])
    {
        let members = try ["Alice", "Bob"].map { name -> String in
            guard let id = store.run("player", ["name": name])?.savedId else {
                throw Check("Cannot create \(name) in the X01 fixture")
            }
            return id
        }
        let input: [String: Any] = [
            "gameId": "darts", "members": members, "values": ["entry": "visit", "start": "101"],
        ]
        guard let match = store.run("create", input)?.view?.match else { throw Check("Cannot start X01") }
        return (match, input, members)
    }
}
