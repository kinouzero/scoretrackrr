import Foundation

extension EngineTests {
  static func verifySoundPacks() throws {
    for event in SitcomCue.allCases {
      for style in [DartSoundStyle.classic, .arcade] {
        let variants = Set((1...3).map { style.wave(for: event.rawValue, take: $0) })
        try require(variants.count == 3, "Missing synthesized variant")
      }
    }
    for count in 1...3 {
      var rotation = QuoteRotation()
      let sequence = (1...30).map { _ in rotation.draw(.single, count: count) }
      try require(Set(sequence) == Set(1...count), "Wrong pack rotation")
      try require(
        count == 1 || !zip(sequence, sequence.dropFirst()).contains(where: ==), "Repeated file")
    }
    let fm = FileManager.default
    let temp = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try fm.createDirectory(at: temp, withIntermediateDirectories: false)
    defer { try? fm.removeItem(at: temp) }
    let library = SoundPacks(root: temp.appendingPathComponent("packs"))
    let source = URL(fileURLWithPath: "static/audio/sitcom/single.wav")
    let archive = temp.appendingPathComponent("test.zip")
    let manifest = #"{"version":1,"name":"Test","events":{"single":["one.wav"]}}"#
    try Data(manifest.utf8).write(to: temp.appendingPathComponent("manifest.json"))
    try fm.copyItem(at: source, to: temp.appendingPathComponent("one.wav"))
    let zipTool = Process()
    zipTool.currentDirectoryURL = temp
    zipTool.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
    zipTool.arguments = ["-q", "test.zip", "manifest.json", "one.wav"]
    try zipTool.run()
    zipTool.waitUntilExit()
    let pack = try library.importArchive(archive)
    try require(library.list().first?.events == pack.events && pack.name == "Test", "ZIP import")
    let edited = try library.replace("win", files: [source], in: pack, name: "Test")
    try require(edited.events.count == 2, "Custom audio dropped another event")
    for files in [[source, source], [source, archive], [], [source, source, source, source]] {
      let result = try? library.replace("win", files: files, in: edited, name: "Test")
      try require(
        result == nil && library.list().first?.events == edited.events, "Invalid edit committed")
    }
    var data = try Data(contentsOf: archive)
    let bad = try? PackArchive(data.dropLast())
    try require(bad == nil, "Accepted a truncated archive")
    let original = Data("one.wav".utf8)
    while let range = data.range(of: original) {
      data.replaceSubrange(range, with: Data("../.wav".utf8))
    }
    try require((try? PackArchive(data)) == nil, "Accepted a parent directory")
    try library.remove(pack.id)
    try require(library.list().isEmpty, "Deleted pack is still available")
  }
}
