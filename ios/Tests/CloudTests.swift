import Foundation

extension EngineTests {
    @MainActor static func verifyRecoverySync(script: URL, root: URL, state: String) async throws {
        for scenario in ["empty", "previous", "damaged", "invalidLink", "normal"] {
            let folder = root.appendingPathComponent("restore-" + scenario)
            let files = LibraryFiles(root: folder, legacy: folder)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let settings = folder.appendingPathComponent("Cloud.plist")
            let token = try NSKeyedArchiver.archivedData(
                withRootObject: "account" as NSString, requiringSecureCoding: true)
            let revision = digest(Data(state.utf8))
            let saved: [String: Any] = [
                "account": token,
                "checkpoint": ["local": scenario == "invalidLink" ? "" : revision, "remote": revision],
            ]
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
    @MainActor static func verifySyncTransfers(script: URL, root: URL, remote: String) async throws {
        try await verifyCloudRepairs(script: script, root: root, remote: remote)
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
        let first = try await plan(sending: true)
        store.transfer = nil  // SwiftUI dismisses the alert before the confirmation task.
        await store.confirmTransfer(first)
        try require(
            store.cloudLinked && !store.cloudNeedsAttention, "Initial send failed: " + store.cloudMessage)
        let sent = try LibraryFiles.read(current)
        try require(sent.contains("Local"), "Missing player in the uploaded library")
        let checkpoint = try await cloud.checkpoint()
        try require(
            checkpoint?.local == digest(Data(sent.utf8)) && checkpoint?.local == checkpoint?.remote,
            "Saved checkpoint does not match uploaded bytes")

        _ = store.run("player", ["name": "Local edit"])
        try require(store.cloudMessage.isEmpty, "A new edit left an obsolete success message")
        try Data(remote.utf8).write(to: current, options: .atomic)
        await store.autoSync()
        let conflict = try await cloud.status()
        try require(conflict.pause == .conflict && store.cloudNeedsAttention, "Lost the two-device conflict")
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
        try FileManager.default.removeItem(at: previous)
        await store.confirmTransfer(try await plan(sending: false))
        try require(
            store.library.players.count == 2 && !store.cloudNeedsAttention && store.cloudLinked,
            "Manual conflict resolution failed: " + store.cloudMessage)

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
