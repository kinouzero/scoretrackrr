import Foundation

@main
struct EngineTests {
    @MainActor static func main() async {
        do {
            guard CommandLine.arguments.count == 2 else { throw Check("Expected a temporary test directory") }
            let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
            try await runTests(root: root)
            print(
                "JavaScriptCore, profiles, GranBoard, storage, migration, iCloud conflict handling and stats passed."
            )
        } catch {
            FileHandle.standardError.write(Data("Swift test failure: \(error)\n".utf8))
            exit(EXIT_FAILURE)
        }
    }

    @MainActor static func runTests(root: URL) async throws {
        try testStats()
        try testProfileColors()
        let script = URL(fileURLWithPath: "dist/native/scoretrackrr.js")
        try verifyRemoteCommands(script: script)
        try verifyCamera(script: script)
        try verifyNotifications()
        try verifyAudio()
        try verifyReactions(script: script)
        try verifyBoardHandoff(script: script)
        try await verifyBoardRematch(script: script, root: root)
        try verifyYams(script: script)
        try verifyScoreNavigation(script: script)
        try verifyGameCatalog(script: script)
        try await verifyPracticeActivity(script: script, root: root)
        try verifyCompetition(script: script)
        try verifyFinalStandings(script: script)
        try verifyClub(script: script)
        try await verifyProfile(root: root)
        try await verifyPrimaryProfile(root: root, script: script)
        try await verifyHistory(root: root, script: script)
        try await verifyMatchTools(root: root, script: script)
        try await verifyLibraryRoundTrip(script: script, root: root)
    }

    @MainActor static func verifyLibraryRoundTrip(script: URL, root: URL) async throws {
        let scenario = try Scenario(script: script)
        let first = scenario.initial
        try require(first.games.count == 32, "Unexpected game catalog")
        try verifySetup(first.games)
        try require(!first.maySendToCloud(linked: false), "Empty first upload")
        try require(first.maySendToCloud(linked: true), "Explicit deletions must sync")
        let name = "André · '\" \n".trimmingCharacters(in: .whitespacesAndNewlines)
        let created = try scenario.addPlayers([name, "Zoé"])
        let people = try scenario.view()
        let players = people.players
        guard players.count == 2, players.contains(where: { $0.name == name })
        else { throw Check("Player names did not round-trip") }
        try require(people.maySendToCloud(linked: false), "Nonempty first upload")
        let members = players.map(\.id)
        try require(created == members, "New players cannot be appended to the lineup")
        let reversedMembers = Array(members.reversed())
        let result = try scenario.send("team", ["name": "Team", "members": reversedMembers])
        guard let team = result.view?.teams.first, result.savedId == team.id, team.members == reversedMembers
        else { throw Check("The team ignored the order selected in the editor") }
        try scenario.send("team", ["id": team.id, "name": team.name, "members": members])
        try scenario.send("favorite", ["id": "darts"])
        let matchID = try verifyX01(scenario, members: members)
        guard let portable = try scenario.send("export").export else { throw Check("No portable export") }
        let migrated = try await verifyMigration(
            backup: portable, engine: scenario.engine, script: script, root: root,
            matchID: matchID, members: members)
        try verifyDuels(scenario, members: members)
        try await verifyRecoverySync(script: script, root: root, state: migrated)
        try await verifySyncTransfers(script: script, root: root, remote: portable)
        try verifyCloud(legacyBackup: portable, script: script)
    }

    static func verifyScoreNavigation(script: URL) throws {
        let scenario = try Scenario(script: script)
        let members = try scenario.addPlayers(["Ana", "Ben", "Cam"])
        func firstAction(_ game: String) throws -> ScoreAction {
            let created = try scenario.view("create", ["gameId": game, "members": members])
            guard let action = created.match?.actions.first else { throw Check("Missing collective scorecard") }
            return action
        }
        let penalties = try firstAction("6-qui-prend")
        try require(
            penalties.scoreFields(excluding: []) == ["p0", "p1", "p2"],
            "Next must follow the player order on a penalty sheet")
        let sheet = try firstAction("qwixx")
        let visible = sheet.scoreFields(excluding: [1])
        try require(
            visible.count == 10 && visible[4] == "p0_penalties" && visible[5] == "p2_red",
            "Next must go from the last field of one player to the next expanded player")
        try require(sheet.scoreFields(excluding: [0, 1, 2]).isEmpty, "A hidden score must not receive focus")
    }

    static func verifyX01(_ scenario: Scenario, members: [String]) throws -> String {
        let game = try scenario.view(
            "create",
            [
                "gameId": "darts", "teams": false, "members": members,
                "values": ["start": "101", "legs": "2", "sets": "2", "doubleOut": "false"],
            ])
        guard let match = game.match else { throw Check("Could not start X01") }
        try require(
            !match.options.isEmpty && match.options == game.matches.first?.options,
            "The scorecard and the match list must describe the same options")
        guard let dart = match.actions.first(where: { $0.id == "dart" }) else { throw Check("No dart entry") }
        try require(!match.canUndo && !dart.isReady([:]), "Do not record an implicit 20")
        try require(dart.isReady(["sector": "20", "multiplier": "3"]), "Triple twenty rejected")
        try require(!dart.isReady(["sector": "25", "multiplier": "3"]), "Triple bull was accepted")
        try require(!dart.isReady(["sector": "0", "multiplier": "2"]), "Double miss was accepted")
        try require(dart.isReady(["sector": "0"]), "An explicit miss must be valid")
        try require(
            dart.quickDart(sector: "20", multiplier: "3") == ["sector": "20", "multiplier": "3"]
                && dart.quickDart(sector: "0", multiplier: "1") != nil,
            "Quick entry must record the selected multiplier and accept an explicit miss")
        try require(
            dart.quickDart(sector: "25", multiplier: "3") == nil
                && dart.quickDart(sector: "0", multiplier: "2") == nil
                && dart.quickDart(sector: "21", multiplier: "1") == nil,
            "Quick entry bypassed dart validation")
        let total = ScoreAction(
            id: "visit", label: "",
            fields: [
                Field(
                    id: "total", label: "", type: "number", value: "0", min: 0, max: 180, choices: nil,
                    scoresByCategory: nil)
            ])
        try require(!total.isReady([:]) && !total.isReady(["total": ""]), "Empty visit accepted")
        try require(total.quickDart(sector: "20", multiplier: "1") == nil, "Quick entry on a visit")
        try require(total.isReady(["total": "0"]) && !total.isReady(["total": "181"]), "Visit bounds")

        func hit(_ frame: String) throws -> EngineReply {
            try scenario.send("board", ["id": match.id, "frame": frame])
        }

        try require(try hit("READY").boardWrites?.first?.count == 20, "Missing initial LED frame")
        let triple = try hit("10.0@")
        try require(triple.sound == "triple", "T17 was not recorded")
        try require(
            triple.view?.matches.first?.id == match.id
                && triple.view?.matches.first?.summary != game.matches.first?.summary,
            "A throw must update the match list without changing the prior snapshot")
        do {
            try scenario.send("undo", ["id": match.id, "revision": match.revision])
            throw Check("A confirmation from before the hit removed the new dart")
        } catch EngineFailure.rejected(let reason) {
            try require(!reason.isEmpty, "A stale action needs an explanation")
        }
        let closing = try hit("4.0@")
        try require(closing.view?.match?.actions.map(\.id) == ["nextLeg"], "Wrong leg boundary")
        let next = try hit("BTN@")
        try require(
            next.view?.match?.actions.contains(where: { $0.id == "dart" }) == true,
            "The board button did not start a new leg")
        let bull = try hit("4.0@")
        try require(
            bull.sound == "doubleBull" && bull.boardWrites?.first?.count == 16
                && bull.boardWrites?.first?.first == 0x1f, "Invalid native bull fade command")
        let owner = next.view?.match?.players.first(where: { $0.active })?.id
        let waiting = try hit("OUT@OUT@").view?.match
        try require(
            owner != nil && waiting?.pendingOwner == owner && waiting?.waitForButton?.isEmpty == false,
            "The last thrower must stay visible until the board button is pressed")
        let handedOff = try hit("BTN@").view?.match
        try require(
            handedOff?.pendingOwner == nil && handedOff?.players.first(where: { $0.active })?.id != owner,
            "The board button did not switch the active thrower")
        try scenario.send("pause", ["id": match.id])
        return match.id
    }

    @MainActor static func verifyMigration(
        backup portable: String, engine: ScoringEngine, script: URL, root: URL, matchID: String, members: [String]
    ) async throws -> String {
        let files = LibraryFiles(root: root.appendingPathComponent("private"), legacy: root)
        let reversedMembers = Array(members.reversed())
        let preset: [String: Any] = [
            "id": "test", "name": "Pétanque", "gameId": "petanque",
            "options": ["mode": "individual", "target": 11, "playerIds": reversedMembers] as [String: Any],
        ]
        let presetData = try JSONSerialization.data(withJSONObject: [preset])
        let legacy: [String: Any] = [
            "version": 1, "deviceId": "ios-synthetic", "backup": portable, "language": "fr",
            "preferences": [
                "scoretrackrr.darts-sound": "false",
                "scoretrackrr.setup-presets.v1": String(decoding: presetData, as: UTF8.self),
            ],
        ]
        let data = try JSONSerialization.data(withJSONObject: legacy)
        try verifyLegacyAlternatives(data: data, engine: engine, base: root, order: reversedMembers)
        let url = root.appendingPathComponent("scoretrackrr-recovery.json")
        try data.write(to: url)
        guard let migrated = try files.open(using: engine, lang: "fr").result.state
        else { throw Check("Migration failed") }
        try files.save(migrated, lastValid: nil)
        try require(try Data(contentsOf: url) == data, "Migration modified the previous app's recovery file")
        try FileManager.default.removeItem(at: url)

        let launch = try await files.launch(script: script, lang: "en")
        let view = launch.library
        let local = launch.state
        guard view.players.count == 2, view.teams.first?.members == members,
            view.games.contains(where: { $0.id == "darts" && $0.favorite }),
            view.matches.first?.status == "paused"
        else { throw Check("Relaunch lost library data") }
        guard let resumed = try launch.engine.run("resume", ["id": matchID], lang: "en").state
        else { throw Check("Could not resume the saved match") }
        try files.save(resumed, lastValid: local)
        let active = try await files.launch(script: script, lang: "en")
        try require(active.library.active?.id == matchID, "An active match was lost during startup")
        try require(active.state == resumed, "The latest save is missing")
        let main = files.root.appendingPathComponent("Library.json")
        try Data("{".utf8).write(to: main, options: .atomic)
        do {
            _ = try await files.launch(script: script, lang: "en")
            throw Check("Invalid data was accepted")
        } catch EngineFailure.rejected {}
        try require(try LibraryFiles.read(main) == "{", "Corrupt data was overwritten on startup")
        let recovered = try await files.launch(script: script, lang: "en", recovering: true)
        try require(recovered.state == local, "The previous save is missing")
        try require(try LibraryFiles.read(main) == local, "Recovery did not restore the last valid file")
        let damaged = try FileManager.default.contentsOfDirectory(
            at: files.root, includingPropertiesForKeys: nil
        )
        .first { $0.lastPathComponent.hasPrefix("Damaged-") }
        guard let damaged else { throw Check("Recovery discarded the unreadable save") }
        try require(try LibraryFiles.read(damaged) == "{", "Recovery altered the original save")
        try await verifyStartup(script: script, base: root, state: resumed)
        return migrated
    }

    static func verifyDuels(_ scenario: Scenario, members: [String]) throws {
        func duel(_ ids: [String], teams: Bool) throws -> Library {
            let game = try scenario.start("darts", members: ids, values: ["start": "101"], teams: teams)
            let lineups = game.players.map(\.memberNames)
            try require(
                game.audience?.players.map(\.memberNames) == lineups,
                "The external display lost the team lineups")
            if teams {
                let other = game.players.first { $0.name == "Other" }
                try require(other?.memberNames == ["Chris", "Pat"], "The team lost its playing order")
                let active = game.players.first(where: \.active)
                try require(
                    active?.member != nil && active?.member == active?.memberNames?.first,
                    "The lineup replaced the current thrower")
            } else {
                try require(lineups.allSatisfy { $0 == nil }, "A solo player has a team lineup")
            }
            let result = try scenario.view("board", ["id": game.id, "frame": "10.0@4.0@"])
            try require(result.match?.status == "finished", "Duel did not finish")
            try require(
                result.audience(for: game.id)?.players.first?.role == .winner
                    && result.audience(for: nil) == nil,
                "The winner should remain on the external display until the result is closed")
            return result
        }
        let solo = try duel(members, teams: false)
        try require(solo.stats.first?.opponents?.first?.id == members[1], "Wrong individual opponent")
        let newcomers = try scenario.addPlayers(["Chris", "Pat"])
        let teams = try scenario.view("team", ["name": "Other", "members": newcomers]).teams
        let league = try duel(teams.map(\.id), teams: true)
        try require(league.teamStats.first?.opponents?.first?.wins == 1, "Missing team duel")
        try require(league.stats.first?.opponents?.first?.played == 1, "A teammate was counted as an opponent")
    }

    static func verifyFinalStandings(script: URL) throws {
        let scenario = try Scenario(script: script)
        let members = try scenario.addPlayers(["Ana", "Ben", "Cat", "Dan"])
        let game = try scenario.start("azul", members: members)
        try require(game.scoreRows.map(\.id) == members && game.players.allSatisfy { $0.rank == nil },
            "A live scorecard must keep its seats without previewing a final rank")
        guard let final = try scenario.view("score", [
            "id": game.id, "action": "score",
            "values": [
                "p0_track": "48", "p0_rows": "1", "p1_track": "46", "p1_rows": "2",
                "p2_track": "60", "p2_rows": "1", "p3_track": "60", "p3_rows": "1",
            ],
        ]).match else { throw Check("Missing final Azul scorecard") }
        try require(final.scoreRows.map(\.rankedName) == ["#1 Cat", "#1 Dan", "#3 Ben", "#4 Ana"]
            && final.players.map(\.id) == members,
            "The scorecard and share card must respect ties and tiebreakers without changing seats")
    }

    static func verifyGameCatalog(script: URL) throws {
        let scenario = try Scenario(script: script)
        let fresh = scenario.initial
        let initial = GameCatalog(fresh, search: "", favorites: false)
        try require(
            initial.games.count == fresh.games.count + 1 && initial.active == nil && initial.recent.isEmpty,
            "The starting catalog should work without matches or favorites")
        let drills = GameCatalog(fresh, search: "  ENTRAINEMENT ", favorites: false)
        try require(
            drills.games.map(\.id) == ["darts-practice"] && drills.games.first?.matchGame == nil
                && !fresh.maySendToCloud(linked: false),
            "Practice should be searchable without becoming a competitive game or a cloud edit")
        let starred = try scenario.view("favorite", ["id": "darts-practice"])
        try require(
            GameCatalog(starred, search: "flechettes", favorites: true).games.map(\.id) == ["darts-practice"]
                && starred.maySendToCloud(linked: false),
            "A practice favorite alone should appear in Favorites and enable the first cloud transfer")
        let members = try scenario.addPlayers(["Alice", "Zoé"])
        try scenario.send("favorite", ["id": "petanque"])
        for _ in 0..<4 {
            let match = try scenario.start("yams", members: members)
            try scenario.send("pause", ["id": match.id])
        }
        let library = try scenario.view("create", ["gameId": "yams", "members": members])
        guard let live = library.match else { throw Check("Missing active match") }
        let alphabetical = initial.games.map(\.id)
        let promoted = ["yams"] + alphabetical.filter { $0 != "yams" }
        try require(
            GameCatalog(library, search: "", favorites: false).games.map(\.id) == promoted,
            "The latest game should appear once before the other alphabetically sorted games")
        try require(
            GameCatalog(library, search: "", favorites: true).games.map(\.id)
                == alphabetical.filter { ["petanque", "darts-practice"].contains($0) },
            "A filtered-out game must not disturb the order of favorites")
        let filtered = GameCatalog(library, search: "  PETANQUE ", favorites: true)
        try require(filtered.games.map(\.id) == ["petanque"], "Accent-insensitive favorite search failed")
        try require(
            filtered.active?.id == live.id && filtered.recent.count == 3
                && filtered.recent.map(\.id) == library.matches.filter { $0.id != live.id }.prefix(3).map(\.id),
            "The resume banner and the three most recent matches must stay separate")
        let empty = GameCatalog(library, search: "Yams", favorites: true)
        try require(empty.games.isEmpty && empty.active?.id == live.id, "Filters hid the active match")
        let other = try scenario.start("petanque", members: members)
        let canceled = try scenario.view("cancel", ["id": other.id])
        try require(
            GameCatalog(canceled, search: "", favorites: false, lastPracticeAt: .distantPast)
                .games.map(\.id) == promoted,
            "A canceled match or older practice must not displace the most recently played game")
        let practice = GameCatalog(canceled, search: "", favorites: false, lastPracticeAt: .distantFuture)
        try require(
            practice.games.map(\.id) == ["darts-practice"] + alphabetical.filter { $0 != "darts-practice" },
            "A newer practice should replace the previous first game and keep alphabetical order")
    }

    @MainActor static func verifyPracticeActivity(script: URL, root: URL) async throws {
        let suite = "practice-activity-" + UUID().uuidString
        guard let defaults = UserDefaults(suiteName: suite) else { throw Check("Cannot isolate preferences") }
        defer { defaults.removePersistentDomain(forName: suite) }
        let directory = root.appendingPathComponent("practice-activity")
        let store = try await launchStore(in: directory, script: script, preferences: defaults)
        try require(store.lastPracticeAt == nil, "An empty library must not promote practice")
        store.practiceOpen = true
        guard let data = try store.dartsLab("start", ["mode": "clock"], "").data,
            let started = store.lastPracticeAt else { throw Check("Practice start was not recorded") }
        try require(store.externalScore == nil, "Practice ignored the external display preference")
        defaults.set(true, forKey: "externalScores")
        try require(store.externalScore?.players.first?.score == "0/21", "Missing first practice target")
        _ = try store.dartsLab("resume", [:], data)
        _ = try store.dartsLab("board", ["frame": "READY"], data)
        try require(store.lastPracticeAt == started, "Viewing a session or pairing must not count as play")
        let hit = try store.dartsLab("throw", ["sector": "1", "multiplier": "1"], data)
        try require(store.externalScore?.players.first?.score == "1/21", "Missed a practice hit")
        store.foreground = false
        try require(store.externalScore == nil, "A background session leaked scores")
        store.foreground = true
        try require(store.externalScore == hit.session?.audience, "Practice was not restored on return")
        store.practiceOpen = false
        try require(store.externalScore == nil && store.practiceSession == nil,
            "The closed practice session remained on screen")
        let reopened = try await launchStore(in: directory, script: script, preferences: defaults)
        try require(
            reopened.lastPracticeAt == store.lastPracticeAt && (reopened.lastPracticeAt ?? .distantPast) > started,
            "A new throw must update the practice date and survive relaunch")
    }

    @MainActor static func verifyStartup(script: URL, base: URL, state: String) async throws {
        let directory = base.appendingPathComponent("startup")
        let files = LibraryFiles(root: directory, legacy: directory)
        let main = directory.appendingPathComponent("Library.json")
        let fresh = try await files.launch(script: script, lang: "fr")
        try require(fresh.library.players.isEmpty, "A new library was not empty")
        try require(try LibraryFiles.read(main) == fresh.state, "An initial launch was not persisted")

        // A broken link must not be mistaken for an unused install or an implicit recovery request.
        let missing = directory.appendingPathComponent("unavailable")
        try files.save(fresh.state, lastValid: state)
        try FileManager.default.removeItem(at: main)
        try FileManager.default.createSymbolicLink(at: main, withDestinationURL: missing)
        do {
            _ = try await files.launch(script: script, lang: "fr")
            throw Check("Startup silently replaced an inaccessible save")
        } catch EngineFailure.invalid, CocoaError.fileReadNoSuchFile, CocoaError.fileNoSuchFile {}
        try require(files.canRestore, "Previous save should be available on explicit request")
        let link = try FileManager.default.destinationOfSymbolicLink(atPath: main.path)
        try require(link == missing.path, "A failed startup changed the inaccessible save")
    }

    static func verifyLegacyAlternatives(data: Data, engine: ScoringEngine, base: URL, order: [String]) throws {
        let suite = "app.scoretrackrr.tests." + UUID().uuidString
        guard let defaults = UserDefaults(suiteName: suite) else { throw Check("Test defaults unavailable") }
        defer { defaults.removePersistentDomain(forName: suite) }
        let legacy = base.appendingPathComponent("interrupted")
        let files = LibraryFiles(root: legacy.appendingPathComponent("private"), legacy: legacy)
        try FileManager.default.createDirectory(at: legacy, withIntermediateDirectories: true)
        let main = legacy.appendingPathComponent("scoretrackrr-recovery.json")
        let previous = legacy.appendingPathComponent("scoretrackrr-recovery.previous")
        let pending = legacy.appendingPathComponent("scoretrackrr-recovery.pending")
        let damaged = Data("{".utf8)
        try damaged.write(to: main)
        try data.write(to: previous)
        try FileManager.default.removeItem(at: main)
        guard var staged = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { throw Check("Invalid migration fixture") }
        staged["language"] = "en"
        let newer = try JSONSerialization.data(withJSONObject: staged)
        try newer.write(to: pending)
        let interrupted = try files.open(using: engine, lang: "en")
        try require(interrupted.original == String(decoding: newer, as: UTF8.self), "Newer staged file lost")
        try FileManager.default.removeItem(at: pending)
        try damaged.write(to: main)
        try require(files.canRestore, "Missing explicit recovery from previous legacy save")
        do {
            _ = try files.open(using: engine, lang: "en")
            throw Check("Skipped corrupt legacy save without asking")
        } catch EngineFailure.rejected {}
        let earlier = try files.open(using: engine, lang: "en", recovering: true)
        try require(earlier.result.view?.players.count == 2, "Could not read the previous legacy save")
        try damaged.write(to: previous)
        try data.write(to: pending)
        let recovery = try files.open(using: engine, lang: "en", recovering: true)
        guard let raw = recovery.original, let state = recovery.result.state else {
            throw Check("No pending save")
        }
        try files.save(state, lastValid: nil, recovering: true)
        for file in [main, previous, pending] {
            try require(try Data(contentsOf: file) == (file == pending ? data : damaged), "Legacy save changed")
        }
        LibraryFiles.migratePreferences(raw, defaults: defaults)
        try require(defaults.object(forKey: "sounds") as? Bool == false, "Lost muted audio preference")
        try require(defaults.string(forKey: "language") == "fr", "Lost language preference")
        guard let migration = recovery.result.migration, migration.orders?["petanque"] == order
        else { throw Check("Lost the legacy setup order") }
        let settings = MigratedSettings(theme: "dark", setups: migration.setups, orders: migration.orders)
        settings.apply(to: defaults)
        try require(defaults.string(forKey: "theme") == "dark", "Lost theme")
        try require(defaults.dictionary(forKey: "setup.petanque")?["target"] as? String == "11", "Lost setup")
        try require(defaults.stringArray(forKey: "setupOrder.petanque") == order, "Lost lineup")
        // Retry migration after the preferences were saved but promotion was interrupted.
        defaults.set("light", forKey: "theme")
        defaults.set(true, forKey: "sounds")
        defaults.set("en", forKey: "language")
        defaults.set(["target": "13"], forKey: "setup.petanque")
        defaults.set(["current"], forKey: "setupOrder.petanque")
        LibraryFiles.migratePreferences(raw, defaults: defaults)
        settings.apply(to: defaults)
        try require(defaults.string(forKey: "theme") == "light", "Overwrote theme")
        try require(defaults.string(forKey: "language") == "en", "Overwrote a new language")
        try require(
            defaults.dictionary(forKey: "setup.petanque")?["target"] as? String == "13", "Overwrote setup")
        try require(defaults.bool(forKey: "sounds"), "Overwrote a new sound preference")
        try require(defaults.stringArray(forKey: "setupOrder.petanque") == ["current"], "Overwrote lineup")
        defaults.removeObject(forKey: "setupOrder.petanque")
        settings.apply(to: defaults)
        try require(defaults.object(forKey: "setupOrder.petanque") == nil, "Mixed old lineup into new settings")
    }

    static func verifyCloud(legacyBackup: String, script: URL) throws {
        let fresh = try Scenario(script: script, lang: "en")
        let envelope: [String: Any] = ["version": 2, "backup": legacyBackup, "presets": []]
        let bytes = try JSONSerialization.data(withJSONObject: envelope)
        let received = try fresh.send("replace", ["data": String(decoding: bytes, as: UTF8.self)])
        try require(
            received.view?.players.count == 2 && received.view?.matches.first?.status == "paused",
            "An iCloud library from 0.2.0 could not be restored on a new device")
        let first = try fresh.send("export").export
        let again = try fresh.send("export").export
        try require(first != nil && first == again, "Repeated iCloud checks must not change the local revision")
        let snapshot = try fresh.send("snapshot")
        try require(
            snapshot.export == first && snapshot.view == nil, "Sync must serialize without rendering the UI")
        let token = "test account" as NSString
        let identity = try NSKeyedArchiver.archivedData(withRootObject: token, requiringSecureCoding: true)
        try CloudDrive.verifyAccount(identity, current: token)
        do {
            try CloudDrive.verifyAccount(identity, current: "another account" as NSString)
            throw Check("A different iCloud account reused an existing association")
        } catch CloudDrive.Failure.accountChanged {}
        let sync = CloudDrive.Checkpoint(local: "before", remote: "before")
        try require(try sync.action(local: "before", remote: "before") == .idle, "Unchanged library")
        try require(try sync.action(local: "after", remote: "before") == .send, "Local edit")
        try require(try sync.action(local: "before", remote: "after") == .receive, "Remote edit")
        try require(try sync.action(local: "after", remote: "after") == .acknowledge, "Already synced")
        do {
            _ = try sync.action(local: "after", remote: "other")
            throw Check("Diverging iCloud revisions would be overwritten")
        } catch CloudDrive.Failure.changed {}
        do {
            _ = try sync.action(local: "before", remote: "missing")
            throw Check("A removed iCloud file was treated as a valid replacement")
        } catch CloudDrive.Failure.missing {}
    }
}

extension EngineTests {
    static func testProfileColors() throws {
        try require(RGBColor(hex: "#00cFa3")?.hex == "#00cfa3", "Custom color changed")
        for value in ["", "abc", "#abcdef00", "#12345g", "123456", "#+bcdef"] {
            try require(RGBColor(hex: value) == nil, "Invalid accent accepted")
        }
        let frames = (0..<32).map { RGBColor.profile(hue: 0.23, index: $0) }
        try require(Set(frames).count == frames.count, "Draw reused a team color")
        for hex in frames + ["#000000", "#FFFFFF", "#ff0010", "#ffff00"] {
            guard let color = RGBColor(hex: hex) else { throw Check("Invalid profile color") }
            try require(color.readable(dark: false).luminance <= 0.115, "Low light mode contrast")
            try require(color.readable(dark: true).luminance >= 0.50, "Low dark mode contrast")
        }
    }
}
