import AVFoundation
import Foundation

struct SoundPack: Codable, Identifiable {
  let id: UUID
  let name: String
  var events: [String: [String]]
}

struct SoundPacks {
  typealias Failure = PackArchive.Failure
  struct Manifest: Decodable {
    let version: Int
    let name: String
    let events: [String: [String]]
  }

  static let local = SoundPacks(
    root: URL.applicationSupportDirectory.appendingPathComponent("SoundPacks"))
  let root: URL
  private let fm = FileManager.default

  func folder(_ id: UUID) -> URL { root.appendingPathComponent(id.uuidString, isDirectory: true) }

  func pack(_ key: String) -> SoundPack? {
    guard let id = UUID(uuidString: key),
      let data = try? Data(contentsOf: folder(id).appendingPathComponent("pack.json")),
      let pack = try? JSONDecoder().decode(SoundPack.self, from: data), pack.id == id,
      pack.events.values.allSatisfy({ names in
        (1...3).contains(names.count)
          && names.allSatisfy {
            UUID(uuidString: String($0.prefix(36))) != nil && $0.count == 40
              && [".wav", ".mp3", ".ogg"].contains(String($0.suffix(4)))
          }
      })
    else { return nil }
    return pack
  }

  func list() -> [SoundPack] {
    ((try? fm.contentsOfDirectory(atPath: root.path)) ?? []).compactMap(pack)
      .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
  }

  func remove(_ id: UUID) throws {
    try fm.removeItem(at: folder(id))
    let prefs = UserDefaults.standard
    for (key, value) in prefs.dictionaryRepresentation()
    where key.hasPrefix("audioPack.") && value as? String == id.uuidString {
      prefs.removeObject(forKey: key)
    }
  }

  static func bytes(_ url: URL, max: Int) throws -> Data {
    let access = url.startAccessingSecurityScopedResource()
    defer { if access { url.stopAccessingSecurityScopedResource() } }
    let file = try FileHandle(forReadingFrom: url)
    defer { try? file.close() }
    guard let data = try file.read(upToCount: max + 1), !data.isEmpty, data.count <= max else {
      throw Failure.invalid
    }
    return data
  }

  func importArchive(_ url: URL) throws -> SoundPack {
    let archive = try PackArchive(Self.bytes(url, max: PackArchive.limit))
    let manifest = try JSONDecoder().decode(
      Manifest.self,
      from: archive.read("manifest.json", limit: 32768))
    guard manifest.version == 1 else { throw Failure.invalid }
    return try install(name: manifest.name, events: manifest.events) { try archive.read($0) }
  }

  func replace(_ cue: String, files: [URL], in pack: SoundPack?, name: String) throws -> SoundPack {
    let names = files.indices.map { "\($0).\(files[$0].pathExtension)" }
    let sources = Dictionary(uniqueKeysWithValues: zip(names, files))
    return try install(name: name, events: [cue: names], existing: pack) { key in
      guard let url = sources[key] else { throw Failure.invalid }
      return try Self.bytes(url, max: PackArchive.clipLimit)
    }
  }

  private func hasAudioHeader(_ data: Data, _ ext: String) -> Bool {
    guard data.count >= 12 else { return false }
    switch ext {
    case "wav": return data.starts(with: "RIFF".utf8) && data[8..<12].elementsEqual("WAVE".utf8)
    case "ogg": return data.starts(with: "OggS".utf8)
    case "mp3": return data.starts(with: "ID3".utf8) || (data[0] == 255 && data[1] & 224 == 224)
    default: return false
    }
  }

  private func convert(_ file: AVAudioFile, buffer: AVAudioPCMBuffer, to url: URL) throws {
    let output = try AVAudioFile(
      forWriting: url,
      settings: [
        AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: buffer.format.sampleRate,
        AVNumberOfChannelsKey: buffer.format.channelCount, AVLinearPCMBitDepthKey: 16,
        AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false,
      ])
    var frames = 0
    repeat {
      try file.read(into: buffer)
      if buffer.frameLength == 0 { break }
      frames += Int(buffer.frameLength)
      guard Double(frames) <= buffer.format.sampleRate * 10 else { throw Failure.invalid }
      try output.write(from: buffer)
    } while buffer.frameLength == buffer.frameCapacity
    guard frames > 0 else { throw Failure.invalid }
  }

  // Commit the index only after every file has been validated. A failed edit leaves the old pack playable.
  private func install(
    name: String, events: [String: [String]], existing: SoundPack? = nil,
    read: (String) throws -> Data
  ) throws -> SoundPack {
    let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !title.isEmpty, title.utf16.count <= 80,
      title.rangeOfCharacter(from: .controlCharacters) == nil,
      !events.isEmpty, events.keys.allSatisfy({ SitcomCue(rawValue: $0) != nil })
    else { throw Failure.invalid }
    var newName = title
    if existing == nil {
      let names = Set(list().map(\.name))
      var suffix = 2
      while names.contains(newName) {
        newName = "\(title) (\(suffix))"
        suffix += 1
      }
    }
    var pack = existing ?? SoundPack(id: UUID(), name: newName, events: [:])
    let dir = folder(pack.id)
    var base = root
    try fm.createDirectory(at: base, withIntermediateDirectories: true)
    var resources = URLResourceValues()
    resources.isExcludedFromBackup = true
    try base.setResourceValues(resources)
    if existing == nil { try fm.createDirectory(at: dir, withIntermediateDirectories: false) }
    var created = [URL]()
    do {
      var total = 0
      for (cue, names) in events {
        guard (1...3).contains(names.count), Set(names).count == names.count else {
          throw Failure.invalid
        }
        var unique = Set<Data>()
        pack.events[cue] = try names.map { name in
          let ext = (name as NSString).pathExtension.lowercased()
          guard ["mp3", "wav", "ogg"].contains(ext) else { throw Failure.invalid }
          let bytes = try read(name)
          total += bytes.count
          guard total <= PackArchive.limit, hasAudioHeader(bytes, ext),
            unique.insert(bytes).inserted
          else {
            throw Failure.invalid
          }
          let url = dir.appendingPathComponent(UUID().uuidString + "." + ext)
          try bytes.write(to: url, options: .atomic)
          created.append(url)
          let audio = try AVAudioFile(forReading: url)
          let format = audio.processingFormat
          guard (1...2).contains(format.channelCount), format.sampleRate <= 96000,
            audio.length > 0, Double(audio.length) <= format.sampleRate * 10,
            let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4096)
          else { throw Failure.invalid }
          if ext == "ogg" {
            // AVAudioFile can decode Ogg on systems where AVAudioPlayer cannot start it.
            let wav = dir.appendingPathComponent(UUID().uuidString + ".wav")
            created.append(wav)
            try convert(audio, buffer: buffer, to: wav)
            try fm.removeItem(at: url)
            return wav.lastPathComponent
          }
          try audio.read(into: buffer)
          guard buffer.frameLength > 0 else { throw Failure.invalid }
          return url.lastPathComponent
        }
      }
      try JSONEncoder().encode(pack).write(
        to: dir.appendingPathComponent("pack.json"), options: .atomic)
    } catch {
      for url in created { try? fm.removeItem(at: url) }
      if existing == nil { try? fm.removeItem(at: dir) }
      throw error
    }
    for cue in events.keys {
      for file in existing?.events[cue] ?? [] {
        try? fm.removeItem(at: dir.appendingPathComponent(file))
      }
    }
    return pack
  }
}
