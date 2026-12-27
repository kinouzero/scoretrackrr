import Capacitor
import Foundation

// Each installation only writes its own snapshot. iCloud can deliver other devices' changes
// later without overwriting an offline edit or requiring a network connection to keep score.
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
    private enum Failure: Error { case unavailable, pending, invalid }

    private var settings: URL {
        files.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("ScoretrackrrCloud.plist")
    }

    private struct Binding: Codable {
        let account: Data
        let file: UUID
        var enabled: Bool
    }

    private func binding() throws -> Binding? {
        guard files.fileExists(atPath: settings.path) else { return nil }
        return try PropertyListDecoder().decode(Binding.self, from: Data(contentsOf: settings))
    }

    private func accountMatches(_ binding: Binding) throws -> Bool {
        guard let token = files.ubiquityIdentityToken else { throw Failure.unavailable }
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
        perform(call) { ["enabled": try self.binding()?.enabled == true] }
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
                let id = try value.flatMap { try accountMatches($0) ? $0.file : nil }
                value = Binding(account: identity, file: id ?? UUID(), enabled: true)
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

    private func location() throws -> (URL, URL) {
        guard let value = try binding(), value.enabled, try accountMatches(value),
              let root = files.url(forUbiquityContainerIdentifier: container) else {
            throw Failure.unavailable
        }
        let directory = root.appendingPathComponent("Snapshots", isDirectory: true)
        try files.createDirectory(at: directory, withIntermediateDirectories: true)
        return (directory, directory.appendingPathComponent(value.file.uuidString + ".json"))
    }

    private func snapshot(_ url: URL) throws -> Data {
        let state = try url.resourceValues(forKeys: [.ubiquitousItemDownloadingStatusKey,
                                                     .ubiquitousItemHasUnresolvedConflictsKey])
        if let status = state.ubiquitousItemDownloadingStatus, status != .current {
            try files.startDownloadingUbiquitousItem(at: url)
            throw Failure.pending
        }
        guard state.ubiquitousItemHasUnresolvedConflicts != true else { throw Failure.invalid }
        var error: NSError?
        var data: Data?
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &error) { item in
            guard let size = try? item.resourceValues(forKeys: [.fileSizeKey]).fileSize,
                  size <= self.limit else { return }
            data = try? Data(contentsOf: item)
        }
        guard error == nil, let data, data.count <= limit else { throw Failure.invalid }
        return data
    }

    @objc func read(_ call: CAPPluginCall) {
        perform(call) { [self] in
            let (folder, own) = try location()
            var snapshots: [String] = []
            var bytes = 0
            let entries = try files.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            for entry in entries {
                var url = entry
                if entry.pathExtension == "icloud" && entry.lastPathComponent.hasPrefix(".") {
                    let name = String(entry.deletingPathExtension().lastPathComponent.dropFirst())
                    url = folder.appendingPathComponent(name)
                }
                guard url.pathExtension == "json",
                      UUID(uuidString: url.deletingPathExtension().lastPathComponent) != nil else { continue }
                if entry != url {
                    try files.startDownloadingUbiquitousItem(at: url)
                    throw Failure.pending
                }
                let data = try snapshot(url)
                bytes += data.count
                guard bytes <= 3 * limit, let text = String(data: data, encoding: .utf8) else {
                    throw Failure.invalid
                }
                snapshots.append(text)
            }
            guard try location().1 == own else { throw Failure.unavailable }
            return ["snapshots": snapshots]
        }
    }

    @objc func write(_ call: CAPPluginCall) {
        perform(call) { [self] in
            let (_, own) = try location()
            guard let data = call.getString("snapshot")?.data(using: .utf8),
                  data.count <= limit else { throw Failure.invalid }
            if files.fileExists(atPath: own.path), try snapshot(own) == data { return [:] }
            var error: NSError?
            var written = false
            NSFileCoordinator().coordinate(writingItemAt: own, options: .forReplacing, error: &error) { url in
                written = (try? data.write(to: url, options: .atomic)) != nil
            }
            guard error == nil, written else { throw Failure.unavailable }
            return [:]
        }
    }
}
