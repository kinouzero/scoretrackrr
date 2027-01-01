import AVFoundation
import Foundation

extension EngineTests {
  static func verifyReactions(script: URL) throws {
    let scenario = try Scenario(script: script)
    let members = try scenario.addPlayers(["Ana", "Ben"])
    let match = try scenario.start("darts", members: members)
    let maxScore = try scenario.send("board", ["id": match.id, "frame": "3.4@3.4@3.4@"])
    let next = try scenario.send("board", ["id": match.id, "frame": "BTN@"])
    guard maxScore.view?.match != nil, let handoff = next.view?.match
    else { throw Check("Missing board visit") }
    try require(
      maxScore.audienceSound == "maximum" && maxScore.turnChanged != true
        && next.audienceSound == nil && next.sound == "next" && next.turnChanged == true,
      "The cheer belongs to the visit and the handoff to the board button")
    let manual = try scenario.send(
      "score",
      [
        "id": match.id, "entryRevision": handoff.entryRevision, "action": "dart",
        "values": ["sector": "25", "multiplier": "2"],
      ])
    try require(
      manual.audienceSound == "doubleBull" && manual.turnChanged != true,
      "A manual double bull should play its impact without a handoff")
  }

  static func verifyAudio() throws {
    try verifySoundPacks()
    try require(
      DartSoundStyle(rawValue: "sitcom") == .sitcom,
      "The existing sound preference must keep selecting quotes")
    try require(
      DartsSound.turnDelay(elapsed: 0, duration: 2.75) == 2.75
        && DartsSound.turnDelay(elapsed: 1, duration: 2.5) == 1.5
        && DartsSound.turnDelay(elapsed: 3, duration: 2.5) == 0,
      "The handoff must wait for the remaining sound without adding a delay after it ends")
    try verifyQuoteRotation()
    let cues = [
      "single", "double", "triple", "bull", "doubleBull", "miss", "bust", "legWin", "win", "next",
    ]
    var rendered = Set<Data>()
    let directory = URL(fileURLWithPath: "static/audio/sitcom", isDirectory: true)
    for style in DartSoundStyle.allCases {
      let sitcom = style == .sitcom
      let sounds = sitcom ? SitcomCue.allCases.map(\.rawValue) : cues
      for cue in sounds {
        for take in 1...(sitcom ? 3 : 1) {
          let data = style.wave(for: cue, take: take, directory: directory)
          if sitcom {
            let name = take == 1 ? cue + ".wav" : "\(cue)-\(take).wav"
            let asset = directory.appendingPathComponent(name)
            let source = try AVAudioFile(forReading: asset)
            try require(
              source.fileFormat.sampleRate == 24_000 && source.fileFormat.channelCount == 1
                && source.fileFormat.commonFormat == .pcmFormatInt16
                && data == (try Data(contentsOf: asset)),
              "Incorrect quote sample for \(name)")
          }
          let size = data[40..<44].reversed().reduce(0) { ($0 << 8) | Int($1) }
          try require(
            size == data.count - 44 && data.dropFirst(44).contains { $0 != 0 },
            "Malformed or silent cue for \(style), \(cue)")
          try require(
            rendered.insert(data).inserted, "Indistinguishable darts cues for \(style), \(cue)")
        }
      }
      try require(
        style.wave(for: "alarm") == DartSoundStyle.classic.wave(for: "alarm"),
        "A darts sound preference changed the countdown alarm")
      try require(
        style.cues("triple", audienceSound: "maximum") == (sitcom ? "maximum" : "triple", false)
          && style.cues(nil, audienceSound: "high") == (sitcom ? "high" : nil, false)
          && style.cues("bull", audienceSound: "unknown") == ("bull", false)
          && style.cues(nil, audienceSound: nil) == (nil, false),
        "An audience effect overrode a different style or played without an event")
      try require(
        style.cues("next", audienceSound: nil, turnChanged: true) == (sitcom ? nil : "next", sitcom)
          && style.cues(nil, audienceSound: "miss", turnChanged: true) == (
            sitcom ? "miss" : nil, sitcom
          )
          && style.cues(nil, audienceSound: nil, turnChanged: true) == (nil, sitcom)
          && style.cues("next", audienceSound: nil) == ("next", false),
        "Only a quote handoff should replace the next tone and preserve the last dart")
    }
    try require(
      DartSoundStyle.sitcom.wave(for: "next") == DartSoundStyle.classic.wave(for: "next")
        && DartSoundStyle.sitcom.wave(for: "turn", directory: nil)
          == DartSoundStyle.classic.wave(for: "next")
        && DartSoundStyle.sitcom.wave(for: "double", directory: nil)
          == DartSoundStyle.classic.wave(for: "double"),
      "Quotes lost a handoff or a missing sample had no fallback")

    try require(
      DartSoundStyle.forPack("fun", fallback: .classic) == .sitcom
        && DartSoundStyle.forPack("arcade", fallback: .crystal) == .arcade
        && DartSoundStyle.forPack("classic", fallback: .arcade) == .classic
        && DartSoundStyle.forPack(UUID().uuidString, fallback: .percussion) == .percussion,
      "Official packs must resolve to effects and incomplete imports to the default style")
  }

  private static func verifyQuoteRotation() throws {
    var rotation = QuoteRotation()
    var last = [SitcomCue: Int]()
    for _ in 0..<6 {
      var played = [SitcomCue: Set<Int>]()
      for _ in 0..<3 {
        for cue in SitcomCue.allCases {
          let take = rotation.draw(cue)
          try require(take != last[cue], "Consecutive quote repeated for \(cue)")
          last[cue] = take
          played[cue, default: []].insert(take)
        }
      }
      for cue in SitcomCue.allCases {
        try require(played[cue] == [1, 2, 3], "Incomplete quote rotation for \(cue)")
      }
    }
  }
}
