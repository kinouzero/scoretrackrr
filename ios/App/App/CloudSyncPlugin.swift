import Capacitor
import Foundation

// Only an explicit upload replaces the shared library. Older app versions write
// UUID-named files and cannot overwrite a manually selected copy.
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
    private enum Failure: Error { case unavailable, pending, invalid }

    private var settings: URL {
        files.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("ScoretrackrrCloud.plist")
    }

    private struct Binding: Codable {
        let account: Data
        var enabled: Bool
    }

    private func binding() throws -> Binding? {
        guard files.fileExists(atPath: settings.path) else { return nil }
        return try PropertyListDecoder().decode(Binding.self, from: Data(contentsOf: settings))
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
            } catch {
                call.reject("Cannot access Scoretrackrr in iCloud Drive", "UNAVAILABLE")
            }
        }
    }

    @objc func status(_ call: CAPPluginCall) {
        perform(call) { [self] in
            guard let value = try binding(), value.enabled else { return ["enabled": false] }
            return ["enabled": try accountMatches(value)]
        }
    }

    @objc func configure(_ call: CAPPluginCall) {
        perform(call) { [self] in
            var value = try binding()
            if call.getBool("enabled") == true {
                guard let token = files.ubiquityIdentityToken else { throw Failure.unavailable }
                let identity = try NSKeyedArchiver.archivedData(withRootObject: token, requiringSecureCoding: true)
                guard files.url(forUbiquityContainerIdentifier: container) != nil else {
                    throw Failure.unavailable
                }
                value = Binding(account: identity, enabled: true)
            } else {
                value?.enabled = false
            }
            if let value {
                try files.createDirectory(at: settings.deletingLastPathComponent(), withIntermediateDirectories: true)
                try PropertyListEncoder().encode(value).write(to: settings, options: .atomic)
                var local = settings
                var attributes = URLResourceValues()
                attributes.isExcludedFromBackup = true
                try local.setResourceValues(attributes)
            }
            return ["enabled": value?.enabled == true]
        }
    }

    private func location() throws -> URL {
        guard let value = try binding(), value.enabled, try accountMatches(value),
              let root = files.url(forUbiquityContainerIdentifier: container) else {
            throw Failure.unavailable
        }
        return root.appendingPathComponent("Snapshots", isDirectory: true)
    }

    private func checkAvailability(_ url: URL) throws {
        let placeholder = url.deletingLastPathComponent().appendingPathComponent("." + url.lastPathComponent + ".icloud")
        if files.fileExists(atPath: placeholder.path) {
            try files.startDownloadingUbiquitousItem(at: url)
            throw Failure.pending
        }
        guard files.fileExists(atPath: url.path) else { return }
        let state = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey,
                                                     .ubiquitousItemDownloadingStatusKey,
                                                     .ubiquitousItemHasUnresolvedConflictsKey])
        guard state.ubiquitousItemHasUnresolvedConflicts != true else { throw Failure.invalid }
        if let status = state.ubiquitousItemDownloadingStatus, status != .current {
            try files.startDownloadingUbiquitousItem(at: url)
            throw Failure.pending
        }
        guard state.isRegularFile == true, state.isSymbolicLink != true else { throw Failure.invalid }
    }

    private func snapshot(_ url: URL, remainingBytes: inout Int) throws -> [String: String] {
        try checkAvailability(url)
        var error: NSError?
        var result: Result<[String: String], Error>?
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &error) { item in
            result = Result {
                try self.checkAvailability(item)
                let metadata = try item.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
                guard let size = metadata.fileSize, size > 0, size <= min(self.limit, remainingBytes),
                      let date = metadata.contentModificationDate else { throw Failure.invalid }
                let data = try Data(contentsOf: item)
                guard data.count == size, let text = String(data: data, encoding: .utf8) else {
                    throw Failure.invalid
                }
                remainingBytes -= size
                return ["snapshot": text, "modifiedAt": ISO8601DateFormatter().string(from: date)]
            }
        }
        guard error == nil, let result else { throw Failure.invalid }
        return try result.get()
    }

    @objc func read(_ call: CAPPluginCall) {
        perform(call) { [self] in
            let folder = try location()
            guard files.fileExists(atPath: folder.path) else { return ["snapshots": []] }
            let entries = try files.contentsOfDirectory(atPath: folder.path)
            let names = Set(entries.map { name in
                name.hasPrefix(".") && name.hasSuffix(".icloud")
                    ? String(name.dropFirst().dropLast(".icloud".count)) : name
            })
            // A pending shared copy must take precedence over old per-device files.
            let selected = names.contains(library) ? [library] : names.filter { name in
                name.hasSuffix(".json") && UUID(uuidString: String(name.dropLast(".json".count))) != nil
            }.sorted()
            var remainingBytes = 3 * limit
            let snapshots = try selected.map { name in
                try snapshot(folder.appendingPathComponent(name), remainingBytes: &remainingBytes)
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
            try files.createDirectory(at: folder, withIntermediateDirectories: true)
            let destination = folder.appendingPathComponent(library)
            try checkAvailability(destination)
            var error: NSError?
            var result: Result<Void, Error>?
            NSFileCoordinator().coordinate(writingItemAt: destination, options: .forReplacing, error: &error) { url in
                result = Result {
                    guard try self.location() == folder else { throw Failure.unavailable }
                    try self.checkAvailability(url)
                    try data.write(to: url, options: .atomic)
                }
            }
            guard error == nil, let result else { throw Failure.unavailable }
            try result.get()
            return [:]
        }
    }
}
