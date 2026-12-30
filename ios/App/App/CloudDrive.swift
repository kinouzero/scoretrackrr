import CryptoKit
import Foundation

func digest(_ data: Data) -> String {
    SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
}

// All file coordination runs off the main actor. Legacy snapshots are read-only.
actor CloudDrive {
    enum Failure: Error { case unavailable, accountChanged, pending, changed, stale, unresolved, missing }
    enum Pause: String, Codable { case recovered, conflict, stale }

    struct LastTransfer: Codable, Equatable {
        let date: Date
        let sending: Bool
    }

    struct Checkpoint: Codable {
        enum Action { case idle, send, receive, acknowledge }

        let local: String
        let remote: String
        let lastTransfer: LastTransfer?

        init(local: String, remote: String, lastTransfer: LastTransfer? = nil) {
            self.local = local
            self.remote = remote
            self.lastTransfer = lastTransfer
        }

        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            local = try values.decode(String.self, forKey: .local)
            remote = try values.decode(String.self, forKey: .remote)
            // A damaged display date must not hide a conflict or prevent recovery from unlinking.
            lastTransfer = try? values.decode(LastTransfer.self, forKey: .lastTransfer)
        }

        var isValid: Bool {
            func isDigest(_ value: String) -> Bool {
                value.utf8.count == 64 && value.allSatisfy { "0123456789abcdef".contains($0) }
            }
            // After a legacy download the native cloud file may not exist yet.
            return isDigest(local) && (remote == "missing" || isDigest(remote))
        }

        // Two devices can edit offline. Never resolve divergent revisions by timestamp.
        func action(local latest: String, remote current: String) throws -> Action {
            if current == remote { return latest == local ? .idle : .send }
            if latest == current { return .acknowledge }
            guard latest == local else { throw Failure.changed }
            guard current != "missing" else { throw Failure.missing }
            return .receive
        }
    }

    private struct Binding: Codable {
        let account: Data
        var checkpoint: Checkpoint?
        var pause: Pause?
    }

    struct Copy {
        let data: String?
        let date: Date?
        let revision: String
    }

    private let files = FileManager.default
    private let library = "NativeLibrary.json"
    private let settings: URL
    private let identity: @Sendable () -> NSObjectProtocol?
    private let container: @Sendable () -> URL?

    init(
        root: URL = LibraryFiles.local.root,
        identity: @escaping @Sendable () -> NSObjectProtocol? = { FileManager.default.ubiquityIdentityToken },
        container: @escaping @Sendable () -> URL? = {
            FileManager.default.url(forUbiquityContainerIdentifier: "iCloud.xyz.scoretrackrr.kinou")
        }
    ) {
        self.settings = root.appendingPathComponent("Cloud.plist")
        self.identity = identity
        self.container = container
    }

    private func save(_ value: Binding) throws {
        try files.createDirectory(at: settings.deletingLastPathComponent(), withIntermediateDirectories: true)
        try PropertyListEncoder().encode(value).write(to: settings, options: .atomic)
        var file = settings
        var attributes = URLResourceValues()
        attributes.isExcludedFromBackup = true
        try file.setResourceValues(attributes)
    }

    // Recovery must also work offline or while the Apple Account is signed out.
    func prepareRecovery() throws {
        let data: Data
        do {
            data = try Data(contentsOf: settings)
        } catch CocoaError.fileNoSuchFile, CocoaError.fileReadNoSuchFile { return }
        guard var value = try? PropertyListDecoder().decode(Binding.self, from: data),
            value.checkpoint != nil
        else { return }
        value.checkpoint = nil
        value.pause = .recovered
        try save(value)
    }

    private func binding() throws -> Binding {
        guard let token = identity() else { throw Failure.unavailable }
        var value = try PropertyListDecoder().decode(Binding.self, from: Data(contentsOf: settings))
        try Self.verifyAccount(value.account, current: token)
        if value.checkpoint?.isValid == false {
            value.checkpoint = nil
            value.pause = .recovered
        }
        return value
    }

    static func verifyAccount(_ account: Data, current: NSObjectProtocol) throws {
        let saved = try NSKeyedUnarchiver.unarchivedObject(
            ofClasses: [type(of: current), NSString.self, NSData.self, NSUUID.self], from: account
        )
        guard current.isEqual(saved) else { throw Failure.accountChanged }
    }

    func status() throws -> (enabled: Bool, linked: Bool, pause: Pause?, lastTransfer: LastTransfer?) {
        guard files.fileExists(atPath: settings.path) else { return (false, false, nil, nil) }
        let current = try binding()
        return (true, current.checkpoint != nil, current.pause, current.checkpoint?.lastTransfer)
    }

    func pauseSync(_ reason: Pause) throws {
        var current = try binding()
        guard current.checkpoint != nil, current.pause == nil else { return }
        current.pause = reason
        try save(current)
    }

    func enable(_ enabled: Bool) throws {
        try Task.checkCancellation()
        if enabled {
            guard let token = identity(), container() != nil else { throw Failure.unavailable }
            let account = try NSKeyedArchiver.archivedData(withRootObject: token, requiringSecureCoding: true)
            guard let current = identity() else { throw Failure.accountChanged }
            try Self.verifyAccount(account, current: current)
            try Task.checkCancellation()
            try save(Binding(account: account))
        } else if files.fileExists(atPath: settings.path) {
            try files.removeItem(at: settings)
        }
    }

    func checkpoint() throws -> Checkpoint? {
        let current = try binding()
        return current.pause == nil ? current.checkpoint : nil
    }

    func acknowledge(local: String, remote: String, transfer: LastTransfer? = nil) throws {
        var current = try binding()
        // Matching revisions can advance the checkpoint without transferring a library.
        current.checkpoint = Checkpoint(
            local: local, remote: remote, lastTransfer: transfer ?? current.checkpoint?.lastTransfer)
        current.pause = nil
        try save(current)
    }

    private func location(create: Bool = false) throws -> URL? {
        _ = try binding()
        guard let root = container() else { throw Failure.unavailable }
        let folder = root.appendingPathComponent("Snapshots", isDirectory: true)
        if try !LibraryFiles.exists(folder) {
            guard create else { return nil }
            try Task.checkCancellation()
            try files.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        // Checking the file alone would follow a symlink in the Snapshots directory.
        let attributes = try files.attributesOfItem(atPath: folder.path)
        guard attributes[.type] as? FileAttributeType == .typeDirectory else { throw EngineFailure.invalid }
        return folder
    }

    private func available(_ url: URL) throws -> Bool {
        let placeholder = url.deletingLastPathComponent().appendingPathComponent(
            "." + url.lastPathComponent + ".icloud")
        if files.fileExists(atPath: placeholder.path) {
            try files.startDownloadingUbiquitousItem(at: url)
            throw Failure.pending
        }
        guard try LibraryFiles.exists(url) else { return false }
        let state = try url.resourceValues(forKeys: [
            .isSymbolicLinkKey,
            .ubiquitousItemDownloadingStatusKey,
            .ubiquitousItemHasUnresolvedConflictsKey,
        ])
        guard state.isSymbolicLink != true else { throw EngineFailure.invalid }
        guard state.ubiquitousItemHasUnresolvedConflicts != true else { throw Failure.unresolved }
        if let status = state.ubiquitousItemDownloadingStatus, status != .current {
            try files.startDownloadingUbiquitousItem(at: url)
            throw Failure.pending
        }
        return true
    }

    private func legacyURL(in folder: URL) throws -> URL? {
        let shared = folder.appendingPathComponent("Library.json")
        if try available(shared) { return shared }
        let entries = try files.contentsOfDirectory(atPath: folder.path)
        let candidates = try entries.compactMap { name -> (url: URL, modified: Date)? in
            let file =
                name.hasPrefix(".") && name.hasSuffix(".icloud")
                ? String(name.dropFirst().dropLast(".icloud".count)) : name
            guard file.hasSuffix(".json"), UUID(uuidString: String(file.dropLast(5))) != nil else { return nil }
            let url = folder.appendingPathComponent(file)
            guard try available(url) else { return nil }
            return (
                url,
                try url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
                    ?? .distantPast
            )
        }
        return candidates.max { $0.modified < $1.modified }?.url
    }

    func read(includeLegacy: Bool = false, allowUnreadable: Bool = false) throws -> Copy {
        try Task.checkCancellation()
        let missing = Copy(data: nil, date: nil, revision: "missing")
        guard let folder = try location() else { return missing }
        var source = folder.appendingPathComponent(library)
        if try !available(source) {
            guard includeLegacy, let old = try legacyURL(in: folder) else { return missing }
            source = old
        }
        var error: NSError?
        var result: Result<Copy, Error>?
        NSFileCoordinator().coordinate(readingItemAt: source, options: [], error: &error) { url in
            result = Result {
                guard try self.location() == folder, url.standardizedFileURL == source.standardizedFileURL,
                    try self.available(url)
                else { throw Failure.stale }
                let bytes = try LibraryFiles.readBytes(url)
                let native = url.lastPathComponent == self.library
                let text = bytes.isEmpty ? nil : String(data: bytes, encoding: .utf8)
                // Only a manual upload may replace unreadable bytes, after explicit confirmation.
                guard text != nil || (native && allowUnreadable) else { throw EngineFailure.invalid }
                let date = try url.resourceValues(forKeys: [.contentModificationDateKey])
                    .contentModificationDate
                try Task.checkCancellation()
                _ = try self.binding()
                return Copy(
                    data: text, date: date, revision: native ? digest(bytes) : "missing")
            }
        }
        guard error == nil, let result else { throw Failure.unavailable }
        return try result.get()
    }

    func write(_ text: String, expected: String) throws -> String {
        try Task.checkCancellation()
        let data = Data(text.utf8)
        guard !data.isEmpty, data.count <= 24 * 1024 * 1024 else { throw EngineFailure.storage }
        guard let folder = try location(create: true) else { throw Failure.unavailable }
        try Task.checkCancellation()
        let destination = folder.appendingPathComponent(library)
        _ = try available(destination)
        var error: NSError?
        var result: Result<Void, Error>?
        NSFileCoordinator().coordinate(writingItemAt: destination, options: .forReplacing, error: &error) {
            url in
            result = Result {
                guard try self.location() == folder, url.standardizedFileURL == destination.standardizedFileURL
                else { throw Failure.stale }
                let revision = try self.available(url) ? digest(try LibraryFiles.readBytes(url)) : "missing"
                guard revision == expected else { throw Failure.stale }
                _ = try self.binding()
                try Task.checkCancellation()
                try data.write(to: url, options: .atomic)
            }
        }
        guard error == nil, let result else { throw Failure.unavailable }
        try result.get()
        return digest(data)
    }
}
