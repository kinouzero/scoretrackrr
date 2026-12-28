import Capacitor
import CryptoKit
import Foundation

// Automatic transfers only use the shared library. UUID-named legacy files
// remain available for the initial manual selection.
@objc(CloudSyncPlugin)
final class CloudSyncPlugin: CAPPlugin, CAPBridgedPlugin {
    let identifier = "CloudSyncPlugin"
    let jsName = "CloudSync"
    let pluginMethods: [CAPPluginMethod] = ["status", "configure", "read", "write"].map {
        CAPPluginMethod(name: $0, returnType: CAPPluginReturnPromise)
    }

    private let queue = DispatchQueue(label: "app.scoretrackrr.mobile.cloud", qos: .utility)
    private let files = FileManager.default
    private let limit = 24 * 1024 * 1024
    private let container = "iCloud.app.scoretrackrr.mobile"
    private let library = "Library.json"
    private enum Failure: Error { case unavailable, pending, invalid, conflict, unresolved }

    private var settings: URL {
        files.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("ScoretrackrrCloud.plist")
    }

    private struct Binding: Codable {
        let account: Data
        var enabled: Bool
        var id: UUID?
    }

    private func binding() throws -> Binding? {
        guard files.fileExists(atPath: settings.path) else { return nil }
        return try PropertyListDecoder().decode(Binding.self, from: Data(contentsOf: settings))
    }

    private func save(_ value: Binding) throws {
        try files.createDirectory(at: settings.deletingLastPathComponent(), withIntermediateDirectories: true)
        try PropertyListEncoder().encode(value).write(to: settings, options: .atomic)
        var local = settings
        var attributes = URLResourceValues()
        attributes.isExcludedFromBackup = true
        try local.setResourceValues(attributes)
    }

    private func status(of binding: Binding?) throws -> [String: Any] {
        guard var value = binding, value.enabled, try accountMatches(value) else {
            return ["enabled": false]
        }
        // Migrate existing bindings without exposing the Apple identity to the web view.
        let id = value.id ?? UUID()
        if value.id == nil {
            value.id = id
            try save(value)
        }
        return ["enabled": true, "bindingId": id.uuidString]
    }

    private func accountMatches(_ binding: Binding) throws -> Bool {
        guard let token = files.ubiquityIdentityToken else { return false }
        let previous = try NSKeyedUnarchiver.unarchivedObject(
            ofClasses: [type(of: token), NSString.self, NSData.self, NSUUID.self],
            from: binding.account
        )
        return token.isEqual(previous)
    }

    private func perform(_ call: CAPPluginCall, _ operation: @escaping () throws -> [String: Any]) {
        queue.async {
            do {
                call.resolve(try operation())
            } catch Failure.pending {
                call.reject("Waiting for iCloud Drive", "PENDING")
            } catch Failure.conflict {
                call.reject("The iCloud copy has changed", "CONFLICT")
            } catch Failure.unresolved {
                call.reject("iCloud Drive has unresolved file versions", "UNRESOLVED")
            } catch {
                call.reject("Cannot access Scoretrackrr in iCloud Drive", "UNAVAILABLE")
            }
        }
    }

    @objc func status(_ call: CAPPluginCall) {
        perform(call) { [self] in
            try status(of: binding())
        }
    }

    @objc func configure(_ call: CAPPluginCall) {
        perform(call) { [self] in
            let previous = try binding()
            if call.getBool("enabled") == true {
                guard let token = files.ubiquityIdentityToken else { throw Failure.unavailable }
                guard files.url(forUbiquityContainerIdentifier: container) != nil else {
                    throw Failure.unavailable
                }
                if let previous, previous.enabled, try accountMatches(previous) {
                    return try status(of: previous)
                }
                let identity = try NSKeyedArchiver.archivedData(withRootObject: token, requiringSecureCoding: true)
                let value = Binding(account: identity, enabled: true, id: UUID())
                try save(value)
                return try status(of: value)
            }
            if var value = previous {
                value.enabled = false
                value.id = nil
                try save(value)
            }
            return ["enabled": false]
        }
    }

    private func location() throws -> URL {
        guard let value = try binding(), value.enabled, try accountMatches(value),
              let root = files.url(forUbiquityContainerIdentifier: container) else {
            throw Failure.unavailable
        }
        return root.appendingPathComponent("Snapshots", isDirectory: true)
    }

    @discardableResult
    private func checkAvailability(_ url: URL) throws -> Bool {
        let placeholder = url.deletingLastPathComponent().appendingPathComponent("." + url.lastPathComponent + ".icloud")
        if files.fileExists(atPath: placeholder.path) {
            try files.startDownloadingUbiquitousItem(at: url)
            throw Failure.pending
        }
        guard files.fileExists(atPath: url.path) else { return false }
        let state = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey,
                                                     .ubiquitousItemDownloadingStatusKey,
                                                     .ubiquitousItemHasUnresolvedConflictsKey])
        guard state.ubiquitousItemHasUnresolvedConflicts != true else { throw Failure.unresolved }
        if let status = state.ubiquitousItemDownloadingStatus, status != .current {
            try files.startDownloadingUbiquitousItem(at: url)
            throw Failure.pending
        }
        guard state.isRegularFile == true, state.isSymbolicLink != true else { throw Failure.invalid }
        return true
    }

    private func revision(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private func contents(_ url: URL, remainingBytes: Int) throws -> Data {
        let metadata = try url.resourceValues(forKeys: [.fileSizeKey])
        guard let size = metadata.fileSize, size > 0, size <= min(limit, remainingBytes) else {
            throw Failure.invalid
        }
        let data = try Data(contentsOf: url)
        guard data.count == size else { throw Failure.invalid }
        return data
    }

    private func snapshot(_ url: URL, remainingBytes: inout Int,
                          knownRevision: String? = nil) throws -> (copy: [String: String]?, revision: String?) {
        guard try checkAvailability(url) else { return (nil, nil) }
        var error: NSError?
        var result: Result<([String: String]?, String?), Error>?
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &error) { item in
            result = Result {
                guard try self.checkAvailability(item) else { throw Failure.pending }
                let data = try self.contents(item, remainingBytes: remainingBytes)
                remainingBytes -= data.count
                let revision = url.lastPathComponent == self.library ? self.revision(data) : nil
                // Skip UTF-8 conversion and the bridge payload on unchanged foreground checks.
                if let knownRevision, revision == knownRevision { return (nil, revision) }
                guard let text = String(data: data, encoding: .utf8),
                      let date = try item.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
                else { throw Failure.invalid }
                return (["snapshot": text, "modifiedAt": ISO8601DateFormatter().string(from: date)], revision)
            }
        }
        guard error == nil, let result else { throw Failure.invalid }
        return try result.get()
    }

    @objc func read(_ call: CAPPluginCall) {
        perform(call) { [self] in
            let folder = try location()
            guard files.fileExists(atPath: folder.path) else { return ["snapshots": []] }
            let knownRevision = call.getString("knownRevision")
            let shared = folder.appendingPathComponent(library)
            var remainingBytes = 3 * limit
            // A pending shared copy must take precedence over old per-device files.
            let current = try snapshot(shared, remainingBytes: &remainingBytes, knownRevision: knownRevision)
            if let revision = current.revision {
                guard try location() == folder else { throw Failure.unavailable }
                return ["snapshots": current.copy.map { [$0] } ?? [], "revision": revision]
            }
            guard knownRevision == nil else { return ["snapshots": []] }
            let entries = try files.contentsOfDirectory(atPath: folder.path)
            let names = Set(entries.map { name in
                name.hasPrefix(".") && name.hasSuffix(".icloud")
                    ? String(name.dropFirst().dropLast(".icloud".count)) : name
            })
            let snapshots = try names.sorted().compactMap { name -> [String: String]? in
                guard name.hasSuffix(".json"), UUID(uuidString: String(name.dropLast(".json".count))) != nil
                else { return nil }
                return try snapshot(folder.appendingPathComponent(name), remainingBytes: &remainingBytes).copy
            }
            guard try location() == folder else { throw Failure.unavailable }
            return ["snapshots": snapshots]
        }
    }

    @objc func write(_ call: CAPPluginCall) {
        perform(call) { [self] in
            let folder = try location()
            guard let data = call.getString("snapshot")?.data(using: .utf8),
                  !data.isEmpty, data.count <= limit else { throw Failure.invalid }
            let expected = call.getString("expectedRevision")
            try files.createDirectory(at: folder, withIntermediateDirectories: true)
            let destination = folder.appendingPathComponent(library)
            try checkAvailability(destination)
            var error: NSError?
            var result: Result<Void, Error>?
            NSFileCoordinator().coordinate(writingItemAt: destination, options: .forReplacing, error: &error) { url in
                result = Result {
                    guard try self.location() == folder else { throw Failure.unavailable }
                    let present = try self.checkAvailability(url)
                    // Recheck the exact bytes under the write lock, even after a successful read.
                    if let expected {
                        let current = present
                            ? try self.revision(self.contents(url, remainingBytes: self.limit)) : "missing"
                        guard current == expected else { throw Failure.conflict }
                    }
                    try data.write(to: url, options: .atomic)
                }
            }
            guard error == nil, let result else { throw Failure.unavailable }
            try result.get()
            return ["revision": revision(data)]
        }
    }
}
