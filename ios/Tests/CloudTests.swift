import Foundation

extension EngineTests {
    @MainActor static func verifyRecoverySync(script: URL, root: URL, state: String) async throws {
        for scenario in ["empty", "previous", "damaged", "invalidLink", "normal", "badDate"] {
            let folder = root.appendingPathComponent("restore-" + scenario)
            let files = LibraryFiles(root: folder, legacy: folder)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let settings = folder.appendingPathComponent("Cloud.plist")
            let token = try NSKeyedArchiver.archivedData(
                withRootObject: "account" as NSString, requiringSecureCoding: true)
            let revision = digest(Data(state.utf8))
            var saved: [String: Any] = [
                "account": token,
                "checkpoint": ["local": scenario == "invalidLink" ? "" : revision, "remote": revision],
            ]
            if scenario == "badDate" {
                saved["pause"] = "conflict"
                saved["checkpoint"] = [
                    "local": revision, "remote": revision, "lastTransfer": ["date": "invalid", "sending": true],
                ] as [String: Any]
            }
            try PropertyListSerialization.data(fromPropertyList: saved, format: .binary, options: 0).write(
                to: settings)
            if scenario != "empty" {
                try files.save(scenario == "damaged" ? "{" : state, lastValid: state)
                if scenario == "previous" {
                    try FileManager.default.removeItem(at: folder.appendingPathComponent("Library.json"))
                }
            }
            _ = try await files.launch(script: script, lang: "en", recovering: scenario == "damaged")
            let drive = CloudDrive(root: folder, identity: { "account" as NSString }, container: { nil })
            let status = try await drive.status()
            if scenario == "badDate" {
                try require(
                    status.linked && status.pause == .conflict && status.lastTransfer == nil,
                    "An unreadable display date hid a valid conflict")
                try await drive.prepareRecovery()
                let recovered = try await drive.status()
                try require(!recovered.linked && recovered.pause == .recovered, "Recovery kept a stale link")
                continue
            }
            try require(
                status.enabled && status.linked == (scenario == "normal"),
                "Unexpected automatic sync after startup: " + scenario)
            try require(
                status.pause == (scenario == "normal" ? nil : .recovered), "Recovery warning: \(scenario)")
            let canSync = try await drive.checkpoint() != nil
            try require(canSync == (scenario == "normal"), "Unexpected transfer eligibility: \(scenario)")
        }
    }
}

extension EngineTests {
    @MainActor private static func link(_ store: ScoreStore, sending: Bool) async throws {
        await store.previewTransfer(sending: sending)
        guard let plan = store.transfer else { throw Check(store.cloudMessage) }
        await store.confirmTransfer(plan)
        try require(store.cloudLinked && !store.cloudNeedsAttention, "Could not link the simulated device")
    }

    @MainActor static func verifySyncPreferences(script: URL, root: URL) async throws {
        let suite = "sync-preferences-" + UUID().uuidString
        guard let phoneDefaults = UserDefaults(suiteName: suite + "-phone"),
            let tabletDefaults = UserDefaults(suiteName: suite + "-tablet")
        else { throw Check("Cannot isolate sync preferences") }
        defer {
            phoneDefaults.removePersistentDomain(forName: suite + "-phone")
            tabletDefaults.removePersistentDomain(forName: suite + "-tablet")
        }
        let folder = root.appendingPathComponent("preferences-cloud")
        func open(_ name: String, _ defaults: UserDefaults) async throws -> ScoreStore {
            let local = root.appendingPathComponent("preferences-" + name)
            let cloud = CloudDrive(root: local, identity: { "owner" as NSString }, container: { folder })
            return try await launchStore(in: local, script: script, cloud: cloud, preferences: defaults)
        }
        let phone = try await open("phone", phoneDefaults)
        var tablet = try await open("tablet", tabletDefaults)
        guard let alice = phone.savePlayer(["name": "Alice"], primary: true),
            let bob = phone.savePlayer(["name": "Bob"], primary: false)
        else { throw Check("Cannot create preference owners") }
        phone.language = "fr"
        phone.theme = "dark"
        phone.accent = "red"
        phone.setMatchGoal(23, for: alice)
        let choices = [
            "gameTheme": "lagoon", "dartSoundStyle": "sitcom",
        ]
        let switches = [
            "outdoorMode": true, "leftHanded": true, "haptics": false, "partyTilt": true,
            "liveScores": true, "externalScores": true, "sounds": false,
        ]
        for (key, value) in choices { phoneDefaults.set(value, forKey: key) }
        for (key, value) in switches { phoneDefaults.set(value, forKey: key) }
        phoneDefaults.set(["teams": "false", "target": "11", "unknown": "private"], forKey: "setup.petanque")
        let holiday = NamedSetup(name: "Holiday", options: ["teams": "true", "partyDeck": "travel-deck"], order: [])
        let home = NamedSetup(name: "Home", options: ["teams": "true", "partyDeck": "private-deck"], order: [])
        phoneDefaults.set(holiday.options, forKey: "setup.times-up")
        NamedSetup.write([holiday, home], for: "times-up", defaults: phoneDefaults)
        phoneDefaults.set([bob, "missing", bob, alice], forKey: "setupOrder.petanque")
        phoneDefaults.set(["petanque", "removed", "petanque"], forKey: "ownedGames")
        NamedSetup.write([
            NamedSetup(name: "Park", options: ["target": "11"], order: [bob, bob, alice]),
            NamedSetup(name: "Beach", options: ["target": "13"], order: [alice, bob])
        ], for: "petanque", defaults: phoneDefaults)
        phoneDefaults.set(true, forKey: "spokenScores")
        phoneDefaults.set("male", forKey: "announcer.fr")
        phoneDefaults.set("phone-only", forKey: "privateSetting")
        tabletDefaults.set("tablet-only", forKey: "privateSetting")
        let away = NamedSetup(name: "Away", options: ["partyDeck": "away-deck"], order: [])
        tabletDefaults.set(away.options, forKey: "setup.times-up")
        NamedSetup.write([away], for: "times-up", defaults: tabletDefaults)
        await phone.configureCloud(true)
        await tablet.configureCloud(true)
        try await link(phone, sending: true)
        let snapshot = try LibraryFiles.read(folder.appendingPathComponent("Snapshots/NativeLibrary.json"))
        try require(
            !snapshot.contains("spokenScores") && !snapshot.contains("announcer.fr")
                && !snapshot.contains("primaryPlayerID") && !snapshot.contains("phone-only")
                && !snapshot.contains("private-deck") && !snapshot.contains("travel-deck"),
            "The upload exposed device-only preferences")
        try verifyRetiredVoiceSettings(snapshot)
        try await link(tablet, sending: false)
        try require(
            tablet.language == "fr" && tablet.theme == "dark" && tablet.accent == "red",
            "The live settings did not follow the downloaded preferences")
        for (key, value) in choices {
            try require(tabletDefaults.string(forKey: key) == value, "Lost \(key)")
        }
        for (key, value) in switches {
            try require(tabletDefaults.object(forKey: key) as? Bool == value, "Lost \(key)")
        }
        let game = tablet.library.games.first { $0.id == "petanque" }
        let saved = NamedSetup.read("petanque", defaults: tabletDefaults)
        try require(
            saved.map(\.name) == ["Park", "Beach"] && saved.first?.order == [bob, alice]
                && saved.first?.options["target"] == "11"
                && tabletDefaults.stringArray(forKey: "ownedGames") == ["petanque"],
            "Named setups or the owned game filter were not restored")
        let setup = game?.quickStart(in: tablet.library, defaults: tabletDefaults)
        try require(
            setup?["members"] as? [String] == [bob, alice]
                && (setup?["values"] as? [String: String])?["target"] == "11"
                && tabletDefaults.dictionary(forKey: "setup.petanque")?["unknown"] == nil
                && tablet.matchGoal(for: alice) == 23,
            "The valid setup, lineup or player goal did not round-trip")
        try require(
            tablet.primaryPlayerID == nil && tabletDefaults.string(forKey: "privateSetting") == "tablet-only",
            "A device-only preference was replaced")
        guard tablet.savePlayer(["id": bob, "name": "Bob"], primary: true) == bob else {
            throw Check("Cannot select the tablet owner")
        }

        try require(
            tabletDefaults.dictionary(forKey: "setup.times-up")?["partyDeck"] == nil,
            "The new favorite inherited another preset's private deck")
        let previous = phone.lastCloudTransfer
        phoneDefaults.set("arcade", forKey: "dartSoundStyle")
        try await wait("A preference-only edit did not schedule an upload") {
            !phone.cloudBusy && phone.lastCloudTransfer?.sending == true && phone.lastCloudTransfer != previous
        }
        await tablet.autoSync()
        try require(
            tabletDefaults.string(forKey: "dartSoundStyle") == "arcade" && tablet.primaryPlayerID == bob,
            "A preference-only download was missed or changed the tablet owner")
        tablet.accent = "#1f09ac"
        await tablet.autoSync()
        await phone.autoSync()
        try require(phone.accent == "#1f09ac", "Custom theme color lost in sync")
        // Make Home the tablet favorite. Quick start on the phone should now use its own Home deck.
        let promoted = Array(NamedSetup.read("times-up", defaults: tabletDefaults).reversed())
        NamedSetup.write(promoted, for: "times-up", defaults: tabletDefaults)
        tabletDefaults.set(promoted.first?.options, forKey: "setup.times-up")
        tablet.accent = "cyan"
        NamedSetup.write([], for: "petanque", defaults: tabletDefaults)
        tabletDefaults.removeObject(forKey: "setup.petanque")
        tabletDefaults.removeObject(forKey: "matchGoal." + alice)
        // Board tests register muted audio for the process. Haptics uses the app's own default.
        tabletDefaults.set(true, forKey: "sounds")
        tabletDefaults.removeObject(forKey: "haptics")
        await tablet.autoSync()
        await phone.autoSync()
        try require(phone.accent == "cyan", "Missing reverse sync: " + tablet.cloudMessage + phone.cloudMessage)
        try require(
            phone.primaryPlayerID == alice && phoneDefaults.string(forKey: "privateSetting") == "phone-only",
            "The reverse sync replaced the phone's own settings")
        try require(
            phoneDefaults.dictionary(forKey: "setup.times-up")?["partyDeck"] as? String == "private-deck"
                && tabletDefaults.dictionary(forKey: "setup.times-up")?["partyDeck"] == nil,
            "The local deck selection was lost or copied")
        try require(
            NamedSetup.read("petanque", defaults: phoneDefaults).isEmpty
                && NamedSetup.read("times-up", defaults: phoneDefaults).first?.options["partyDeck"] == "private-deck"
                && phoneDefaults.object(forKey: "setup.petanque") == nil
                && phoneDefaults.object(forKey: "setupOrder.petanque") == nil,
            "A deleted setup left options or a lineup behind")
        try require(phone.matchGoal(for: alice) == 10, "Deleted goal was restored")
        try require(phoneDefaults.bool(forKey: "sounds"), "Enabling sounds did not sync")
        try require(phoneDefaults.bool(forKey: "haptics"), "Resetting haptics did not sync the default")

        let uploaded = tablet.lastCloudTransfer
        tablet.foreground = false
        tablet = try await open("tablet", tabletDefaults)
        await tablet.refreshCloud()
        try require(
            tablet.cloudLinked && !tablet.cloudNeedsAttention && tablet.lastCloudTransfer == uploaded
                && tablet.primaryPlayerID == bob && tablet.accent == "cyan",
            "Relaunch lost preferences or triggered a redundant transfer")

        tablet.foreground = false
        tablet.accent = "gold"
        phone.accent = "pink"
        await phone.autoSync()
        tablet.foreground = true
        await tablet.autoSync()
        try require(
            tablet.cloudNeedsAttention && tablet.accent == "gold" && tablet.lastCloudTransfer == uploaded,
            "Concurrent preferences were silently overwritten")
        await tablet.previewTransfer(sending: false)
        guard let plan = tablet.transfer else { throw Check(tablet.cloudMessage) }
        tabletDefaults.set("crystal", forKey: "dartSoundStyle")
        await tablet.confirmTransfer(plan)
        try require(
            tablet.accent == "gold" && tabletDefaults.string(forKey: "dartSoundStyle") == "crystal"
                && tablet.lastCloudTransfer == uploaded,
            "Confirmation overwrote preferences changed after preview")
    }

    private static func verifyRetiredVoiceSettings(_ saved: String) throws {
        guard var root = try JSONSerialization.jsonObject(with: Data(saved.utf8)) as? [String: Any],
            var settings = root["iosPreferencesV1"] as? [String: Any],
            var flags = settings["flags"] as? [String: Bool],
            var selections = settings["selections"] as? [String: String]
        else { throw Check("Missing preferences in the voice settings fixture") }
        flags["spokenScores"] = true
        flags["announcementReplies"] = true
        selections["announcer.fr"] = "male"
        selections["announcer.en"] = "female"
        selections["announcementStyle"] = "natural"
        settings["flags"] = flags
        settings["selections"] = selections
        root["iosPreferencesV1"] = settings
        let data = try JSONSerialization.data(withJSONObject: root)
        let restored = try CloudSnapshot(reading: String(decoding: data, as: UTF8.self))
        try require(try restored.encoded() == saved, "Old voice preferences changed the restored snapshot")
    }

    private static func earlierPreferencesHash(_ saved: String) throws -> String {
        guard var root = try JSONSerialization.jsonObject(with: Data(saved.utf8)) as? [String: Any],
            var settings = root["iosPreferencesV1"] as? [String: Any],
            var flags = settings["flags"] as? [String: Bool]
        else { throw Check("Missing preferences in the upgrade fixture") }
        flags.removeValue(forKey: "outdoorMode")
        settings["flags"] = flags
        settings.removeValue(forKey: "namedSetups")
        settings.removeValue(forKey: "ownedGames")
        root["iosPreferencesV1"] = settings
        let data = try JSONSerialization.data(withJSONObject: root)
        let old = try CloudSnapshot(reading: String(decoding: data, as: UTF8.self))
        return digest(Data(try old.encoded().utf8))
    }

    @MainActor static func verifyPreferenceUpgrade(script: URL, root: URL, remote: String) async throws {
        let suite = "upgrade-" + UUID().uuidString
        guard let defaults = UserDefaults(suiteName: suite) else { throw Check("Cannot isolate preferences") }
        defer { defaults.removePersistentDomain(forName: suite) }
        let folder = root.appendingPathComponent("upgrade-cloud")
        let file = folder.appendingPathComponent("Snapshots/NativeLibrary.json")
        let local = root.appendingPathComponent("upgrade-phone")
        let drive = CloudDrive(root: local, identity: { "owner" as NSString }, container: { folder })
        let store = try await launchStore(in: local, script: script, cloud: drive, preferences: defaults)
        _ = store.run("player", ["name": "Local"])
        store.accent = "emerald"
        await store.configureCloud(true)
        try await link(store, sending: true)
        let saved = try LibraryFiles.read(file)
        let original = try CloudSnapshot(reading: saved)

        // Earlier V1 copies had preferences, but no named setups, collection or outdoor mode.
        let earlier = try earlierPreferencesHash(saved)
        let newer = saved.replacingOccurrences(of: "\"emerald\"", with: "\"pink\"")
        try newer.write(to: file, atomically: true, encoding: .utf8)
        let preset = NamedSetup(name: "Park", options: ["target": "11"], order: [])
        let edits: [String: Any] = [
            "outdoorMode": true, "ownedGames": ["petanque"],
            "namedSetups.petanque": try JSONEncoder().encode([preset]),
        ]
        for (key, value) in edits {
            defaults.set(value, forKey: key)
            try await drive.acknowledge(local: earlier, remote: earlier)
            await store.refreshCloud()
            try require(
                store.cloudNeedsAttention && store.accent == "emerald",
                "The upgrade silently discarded a local change to \(key)")
            defaults.removeObject(forKey: key)
        }
        try await drive.acknowledge(local: earlier, remote: earlier)
        await store.refreshCloud()
        try require(
            !store.cloudNeedsAttention && store.accent == "pink",
            "Default preferences caused a conflict with an earlier V1 checkpoint")
        store.accent = "emerald"

        // A pre-upgrade checkpoint only covered the library. Another device edited it first.
        let old = digest(Data(original.library.utf8))
        try await drive.acknowledge(local: old, remote: old)
        await store.refreshCloud()
        try require(
            store.cloudNeedsAttention && store.accent == "emerald",
            "A library-only checkpoint silently discarded local preferences")

        // A copy without preferences is still safe to retrieve.
        try await drive.acknowledge(local: old, remote: old)
        try remote.write(to: file, atomically: true, encoding: .utf8)
        await store.refreshCloud()
        try require(
            !store.cloudNeedsAttention && store.library.players.count == 2 && store.accent == "emerald",
            "An old checkpoint caused a conflict or a legacy download reset the local accent")
        await store.autoSync()
        try require(try LibraryFiles.read(file) == remote, "A legacy download immediately wrote back")

        store.accent = "gold"
        let invalid = saved.replacingOccurrences(of: "\"emerald\"", with: "\"unexpected\"")
        try invalid.write(to: file, atomically: true, encoding: .utf8)
        await store.previewTransfer(sending: false)
        try require(store.transfer == nil && store.cloudNeedsAttention, "Accepted an invalid preference")
        try saved.write(to: file, atomically: true, encoding: .utf8)
        await store.previewTransfer(sending: false)
        guard let plan = store.transfer, plan.includesPreferences else {
            throw Check("Missing preference replacement preview")
        }
        let previous = local.appendingPathComponent("Library.previous.json")
        try FileManager.default.removeItem(at: previous)
        try FileManager.default.createDirectory(at: previous, withIntermediateDirectories: false)
        await store.confirmTransfer(plan)
        try require(
            store.cloudNeedsAttention && store.library.players.count == 2
                && store.accent == "gold" && defaults.string(forKey: "accent") == "gold",
            "A failed library write partially installed cloud preferences")
    }

    @MainActor static func verifySyncSelections(script: URL, root: URL) async throws {
        let folder = root.appendingPathComponent("selection-cloud")
        func device(_ name: String) async throws -> ScoreStore {
            let local = root.appendingPathComponent(name)
            let cloud = CloudDrive(root: local, identity: { "owner" as NSString }, container: { folder })
            let store = try await launchStore(in: local, script: script, cloud: cloud)
            await store.configureCloud(true)
            return store
        }
        let first = try await device("selection-phone")
        let second = try await device("selection-tablet")
        let (match, input, members) = try visitFixture(first)
        let id = ["id": match.id]
        guard first.run("pause", id) != nil,
            let team = first.run("team", ["name": "Team", "members": members])?.savedId
        else { throw Check("Cannot prepare the paused match and team") }
        try await link(first, sending: true)
        try await link(second, sending: false)
        let selected = first.editRevision
        try require(second.run("resume", id) != nil, "Cannot resume the shared match")
        let win = second.run("score", ["id": match.id, "action": "visit", "values": ["total": "101"]])
        try require(win?.view?.match?.status == "finished", "Cannot finish the shared match")
        second.openMatch = nil
        await second.autoSync()
        await first.autoSync()
        try require(first.library.matches.first?.status == "finished", "Result was not received")
        let current = first.editRevision
        try require(!first.validateSelection(selected), "An obsolete dialog remained valid")
        try require(
            first.run("deleteMatch", id) == nil
                && first.run("deleteMatch", id, at: selected) == nil
                && first.run("cancel", id, at: selected) == nil
                && first.run("deleteTeam", ["id": team], at: selected) == nil
                && first.run("deletePlayers", ["members": members], at: selected) == nil
                && first.problem != nil && first.editRevision == current,
            "A stale action changed the newly received library")
        await first.autoSync()
        await second.autoSync()
        try require(second.library.matches.first?.status == "finished", "The stale action propagated")

        _ = first.run("view")
        try require(
            first.run("deleteMatch", id, at: current) != nil && first.library.matches.isEmpty,
            "Refreshing the view invalidated a current confirmation")
        guard let next = first.run("create", input)?.view?.match else { throw Check("Missing new match") }
        try require(
            first.run("cancel", ["id": next.id], at: first.editRevision) != nil
                && first.run("deleteTeam", ["id": team], at: first.editRevision) != nil
                && first.run("deletePlayers", ["members": members], at: first.editRevision) != nil,
            "A fresh confirmation was rejected")
    }

    @MainActor static func verifyCloudReconnect(script: URL, root: URL) async throws {
        let local = root.appendingPathComponent("reconnect-device")
        let folder = root.appendingPathComponent("reconnect-cloud")
        let account = root.appendingPathComponent("reconnect-identity")
        let cloud = CloudDrive(
            root: local,
            identity: { try? NSString(contentsOf: account, encoding: String.Encoding.utf8.rawValue) },
            container: { folder })
        let owner = Data("owner".utf8)
        try owner.write(to: account)
        let first = try await launchStore(in: local, script: script, cloud: cloud)
        _ = first.run("player", ["name": "Alice"])
        await first.configureCloud(true)
        await first.previewTransfer(sending: true)
        guard let plan = first.transfer else { throw Check(first.cloudMessage) }
        await first.confirmTransfer(plan)
        let initial = try await cloud.read().data
        try FileManager.default.removeItem(at: account)
        let store = try await launchStore(in: local, script: script, cloud: cloud)
        await store.refreshCloud()
        try require(!store.cloudLinked && store.cloudNeedsAttention, "Missing identity ignored")
        _ = store.run("player", ["name": "Bob"])
        await store.autoSync()
        try owner.write(to: account)
        await store.autoSync()
        let uploaded = try await cloud.read().data
        try require(
            store.cloudLinked && !store.cloudNeedsAttention && uploaded?.contains("Bob") == true,
            "The original account required a restart after a transient outage")

        let file = folder.appendingPathComponent("Snapshots/NativeLibrary.json")
        try Data("other".utf8).write(to: account, options: .atomic)
        store.accountChanged()
        _ = store.run("player", ["name": "Charlie"])
        await store.autoSync()
        try require(
            !store.cloudLinked && store.cloudNeedsAttention && (try LibraryFiles.read(file)) == uploaded,
            "A different account received local changes")
        try owner.write(to: account, options: .atomic)
        store.accountChanged()
        try initial?.write(to: file, atomically: true, encoding: .utf8)
        await store.autoSync()
        let status = try await cloud.status()
        try require(
            status.pause == .conflict && store.library.players.count == 3
                && (try LibraryFiles.read(file)) == initial,
            "Reconnection silently resolved a two-device conflict")
    }

    @MainActor static func verifySyncTransfers(script: URL, root: URL, remote: String) async throws {
        try await verifyCloudRepairs(script: script, root: root, remote: remote)
        try await verifySyncPreferences(script: script, root: root)
        try await verifyPreferenceUpgrade(script: script, root: root, remote: remote)
        try await verifySyncSelections(script: script, root: root)
        try await verifyCloudReconnect(script: script, root: root)
        let local = root.appendingPathComponent("device")
        let folder = root.appendingPathComponent("cloud")
        let current = folder.appendingPathComponent("Snapshots/NativeLibrary.json")
        let account = root.appendingPathComponent("account")
        try Data("first".utf8).write(to: account)
        // Suspend exactly the next container lookup until the simulated interruption.
        let suspendNext = DispatchSemaphore(value: 0)
        let entered = DispatchSemaphore(value: 0)
        let resume = DispatchSemaphore(value: 0)
        let cloud = CloudDrive(
            root: local,
            identity: {
                try? NSString(contentsOf: account, encoding: String.Encoding.utf8.rawValue)
            },
            container: {
                if suspendNext.wait(timeout: .now()) == .success {
                    entered.signal()
                    guard resume.wait(timeout: .now() + 10) == .success else { return nil }
                }
                return folder
            })
        func stalled(_ work: @escaping @MainActor () async -> Void) async throws -> Task<Void, Never> {
            suspendNext.signal()
            let task = Task { await work() }
            do {
                try await wait("Expected a suspended file operation", timeout: .seconds(5)) {
                    entered.wait(timeout: .now()) == .success
                }
                return task
            } catch {
                task.cancel()
                resume.signal()
                throw error
            }
        }
        let store = try await launchStore(in: local, script: script, cloud: cloud)
        _ = store.run("player", ["name": "Local"])
        await store.configureCloud(true)
        try require(store.cloudEnabled && !store.cloudLinked, "Link should require an explicit first transfer")
        func plan(sending: Bool) async throws -> Transfer {
            await store.previewTransfer(sending: sending)
            guard let plan = store.transfer else { throw Check("Missing transfer plan: " + store.cloudMessage) }
            return plan
        }

        let canceled = try await plan(sending: true)
        try require(
            canceled.newCopy && canceled.remote == nil && canceled.local.players == 1,
            "First upload should preview the local library only")
        store.cancelTransfer(canceled)
        await store.confirmTransfer(canceled)
        let staleLink = try await plan(sending: true)
        await store.configureCloud(false)
        await store.configureCloud(true)
        await store.confirmTransfer(staleLink)
        try require(!FileManager.default.fileExists(atPath: current.path), "Canceled preview was reused")
        for background in [true, false] {
            let waiting = try await plan(sending: true)
            let task = try await stalled { await store.confirmTransfer(waiting) }
            try require(store.cloudBusy, "Transfer not marked busy")
            if background { store.foreground = false } else { task.cancel() }
            resume.signal()
            await task.value
            store.foreground = true
            try require(!FileManager.default.fileExists(atPath: current.path), "Canceled upload reached disk")
            try require(!store.cloudBusy && !store.cloudLinked, "Interrupted upload linked the device")
        }
        let beforeEdit = try await plan(sending: true)
        let uploading = try await stalled { await store.confirmTransfer(beforeEdit) }
        try require(store.run("favorite", ["id": "darts"]) != nil, "Could not edit before upload")
        resume.signal()
        await uploading.value
        try require(!FileManager.default.fileExists(atPath: current.path), "Uploaded an out-of-date library")
        try require(store.lastCloudTransfer == nil, "A preview or canceled send set a sync date")
        let first = try await plan(sending: true)
        store.transfer = nil  // SwiftUI dismisses the alert before the confirmation task.
        await store.confirmTransfer(first)
        try require(
            store.cloudLinked && !store.cloudNeedsAttention, "Initial send failed: " + store.cloudMessage)
        let sent = try LibraryFiles.read(current)
        try require(sent.contains("Local"), "Missing player in the uploaded library")
        let checkpoint = try await cloud.checkpoint()
        guard let upload = store.lastCloudTransfer, upload.sending, checkpoint?.lastTransfer == upload
        else { throw Check("Upload time was not persisted with the verified revision") }
        await store.refreshCloud()
        try require(store.lastCloudTransfer == upload, "An idle check moved the upload time")
        try require(
            checkpoint?.local == digest(Data(sent.utf8)) && checkpoint?.local == checkpoint?.remote,
            "Saved checkpoint does not match uploaded bytes")

        _ = store.run("player", ["name": "Local edit"])
        try require(store.cloudMessage.isEmpty, "A new edit left an obsolete success message")
        try Data(remote.utf8).write(to: current, options: .atomic)
        await store.autoSync()
        let conflict = try await cloud.status()
        try require(conflict.pause == .conflict && store.cloudNeedsAttention, "Lost the two-device conflict")
        try require(conflict.lastTransfer == upload, "A conflict moved the last successful transfer")
        try require(try LibraryFiles.read(current) == remote, "Conflicting remote library overwritten")
        try Data(sent.utf8).write(to: current, options: .atomic)
        await store.refreshCloud()
        try require(try LibraryFiles.read(current) == sent, "Unconfirmed conflict resolution")

        let outdated = try await plan(sending: true)
        try Data(remote.utf8).write(to: current, options: .atomic)
        await store.confirmTransfer(outdated)
        try require(try LibraryFiles.read(current) == remote, "A stale upload replaced the remote edit")
        let changed = try await plan(sending: false)
        try require(
            changed.remote?.players == 2 && changed.local.players == 2 && !changed.newCopy,
            "Retrieve preview should show both libraries")
        _ = store.run("player", ["name": "Another edit"])
        await store.confirmTransfer(changed)
        try require(store.library.players.count == 3, "A stale download replaced an unconfirmed local edit")

        try Data("{".utf8).write(to: current, options: .atomic)
        await store.previewTransfer(sending: false)
        try require(store.transfer == nil, "An invalid copy must fail before offering to replace local data")
        let repair = try await plan(sending: true)
        try require(
            !repair.newCopy && repair.remote == nil && repair.local.players == 3,
            "A corrupted copy was presented as an empty cloud")
        store.cancelTransfer(repair)
        try require(
            store.cloudNeedsAttention && store.library.players.count == 3 && store.problem == nil,
            "Invalid cloud content changed the library or obscured the error")
        try Data(remote.utf8).write(to: current, options: .atomic)
        let previous = local.appendingPathComponent("Library.previous.json")
        try FileManager.default.removeItem(at: previous)
        try FileManager.default.createDirectory(at: previous, withIntermediateDirectories: false)
        await store.confirmTransfer(try await plan(sending: false))
        try require(
            store.cloudNeedsAttention && store.run("view")?.view?.players.count == 3,
            "A failed disk write leaked into the scoring session")
        try require(store.lastCloudTransfer == upload, "Failed installation was reported as a successful sync")
        try FileManager.default.removeItem(at: previous)
        await store.confirmTransfer(try await plan(sending: false))
        try require(
            store.library.players.count == 2 && !store.cloudNeedsAttention && store.cloudLinked,
            "Manual conflict resolution failed: " + store.cloudMessage)
        let received = try await cloud.status().lastTransfer
        try require(
            received?.sending == false && received == store.lastCloudTransfer,
            "The confirmed download did not replace the persisted upload time")

        try Data(sent.utf8).write(to: current, options: .atomic)
        let pulling = try await stalled { await store.autoSync() }
        store.editing = true
        resume.signal()
        await pulling.value
        try require(
            store.library.players.count == 2 && !store.cloudNeedsAttention,
            "An automatic receive interrupted a local editor")
        store.editing = false
        await store.autoSync()
        try require(store.library.players.count == 1, "The next eligible sync missed the remote edit")
        try Data(remote.utf8).write(to: current, options: .atomic)
        let refreshing = try await stalled { await store.refreshCloud() }
        await store.configureCloud(false)
        try require(store.cloudEnabled && store.cloudBusy, "A concurrent action replaced a running sync")
        store.accountChanged()
        resume.signal()
        await refreshing.value
        try require(store.lastCloudTransfer == nil, "The previous account's transfer remained visible")
        try require(
            !store.cloudEnabled && store.cloudNeedsAttention && store.library.players.count == 1,
            "Late sync overrode account change or replaced the local library")
        await store.configureCloud(true)
        try FileManager.default.removeItem(at: current)
        let missing = folder.appendingPathComponent("unavailable")
        try FileManager.default.createSymbolicLink(at: current, withDestinationURL: missing)
        await store.previewTransfer(sending: true)
        try require(
            store.transfer == nil && store.cloudNeedsAttention,
            "An inaccessible cloud library was treated as a first upload")
        try FileManager.default.removeItem(at: current)
        try Data(remote.utf8).write(to: current, options: .atomic)
        let previousAccount = try await plan(sending: true)
        try Data("second".utf8).write(to: account, options: .atomic)
        await store.confirmTransfer(previousAccount)
        try require(
            !store.cloudEnabled && !store.cloudLinked && store.transfer == nil && store.cloudNeedsAttention,
            "Changed Apple Account reused previous approval")
        try require(try LibraryFiles.read(current) == remote, "Sent data to another Apple Account")
    }
}

extension EngineTests {
    @MainActor static func verifyCloudRepairs(script: URL, root: URL, remote: String) async throws {
        let local = root.appendingPathComponent("repair-device")
        let folder = root.appendingPathComponent("repair-cloud")
        let snapshots = folder.appendingPathComponent("Snapshots")
        let current = snapshots.appendingPathComponent("NativeLibrary.json")
        func drive() -> CloudDrive {
            CloudDrive(root: local, identity: { "test account" as NSString }, container: { folder })
        }
        func launch() async throws -> ScoreStore {
            let store = try await launchStore(in: local, script: script, cloud: drive())
            await store.refreshCloud()
            return store
        }
        try FileManager.default.createDirectory(at: snapshots, withIntermediateDirectories: true)
        let store = try await launch()
        _ = store.run("player", ["name": "Local"])
        await store.configureCloud(true)
        for bytes in [Data(), Data([0xff, 0xee])] {
            try bytes.write(to: current, options: .atomic)
            await store.autoSync()
            await store.previewTransfer(sending: false)
            try require(
                store.transfer == nil && store.library.players.count == 1 && store.cloudNeedsAttention,
                "Unreadable cloud file was treated as a valid download")
            await store.previewTransfer(sending: true)
            guard let plan = store.transfer else { throw Check("Cannot repair an unreadable cloud file") }
            try require(
                !plan.newCopy && plan.remote == nil && plan.snapshot.revision == digest(bytes),
                "An unreadable cloud file was presented as absent")
            try require(try Data(contentsOf: current) == bytes, "Preview overwrote a damaged cloud file")
            await store.confirmTransfer(plan)
            try require(store.cloudLinked && !store.cloudNeedsAttention, "Confirmed cloud repair failed")
            try require(try LibraryFiles.read(current).contains("Local"), "Did not restore a valid snapshot")
        }

        // A second device repairs the same file before our confirmation. A restart must not
        // implicitly accept its replacement in the opposite direction.
        try Data().write(to: current, options: .atomic)
        await store.previewTransfer(sending: true)
        guard let old = store.transfer else { throw Check("Missing stale repair plan") }
        try Data(remote.utf8).write(to: current, options: .atomic)
        await store.confirmTransfer(old)
        try require(try await drive().status().pause == .stale, "Stale upload did not pause automatic sync")
        let reopened = try await launch()
        await reopened.autoSync()
        try require(
            reopened.cloudNeedsAttention && reopened.library.players.count == 1,
            "Relaunch reversed a stale upload without asking")
        try require(try LibraryFiles.read(current) == remote, "Stale confirmation replaced a newer file")
        await reopened.previewTransfer(sending: false)
        guard let chosen = reopened.transfer else { throw Check("Fresh confirmation unavailable") }
        await reopened.confirmTransfer(chosen)
        try require(
            reopened.library.players.count == 2 && !reopened.cloudNeedsAttention,
            "Fresh confirmation did not resume automatic sync")
        try require(try await drive().status().pause == nil, "Successful sync kept a stale checkpoint")

        await reopened.previewTransfer(sending: false)
        guard let prior = reopened.transfer else { throw Check("Missing download plan") }
        _ = reopened.run("player", ["name": "Local edit"])
        await reopened.confirmTransfer(prior)
        await reopened.autoSync()
        try require(try await drive().status().pause == .stale, "Stale download did not pause automatic sync")
        try require(try LibraryFiles.read(current) == remote, "Automatic upload reversed a stale download")

        // A repair preview may only inspect a bounded, regular file.
        let oversized = try FileHandle(forWritingTo: current)
        try oversized.truncate(atOffset: 24 * 1024 * 1024 + 1)
        try oversized.close()
        do {
            _ = try await drive().read(allowUnreadable: true)
            throw Check("Manual upload bypassed the size limit")
        } catch EngineFailure.invalid {}
        try Data(remote.utf8).write(to: current, options: .atomic)

        // Even a manually approved upload cannot follow a directory link.
        let other = root.appendingPathComponent("other-folder")
        try FileManager.default.moveItem(at: snapshots, to: other)
        try FileManager.default.createSymbolicLink(at: snapshots, withDestinationURL: other)
        do {
            _ = try await drive().read(allowUnreadable: true)
            throw Check("Read an unrelated directory through a cloud symlink")
        } catch EngineFailure.invalid {}
        do {
            _ = try await drive().write("wrong", expected: digest(Data(remote.utf8)))
            throw Check("Wrote through a cloud directory symlink")
        } catch EngineFailure.invalid {}
        let outside = other.appendingPathComponent("NativeLibrary.json")
        try require(try LibraryFiles.read(outside) == remote, "Replaced the unrelated cloud file")
    }
}
