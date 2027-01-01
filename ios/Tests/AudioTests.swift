import AVFoundation
import Foundation

extension EngineTests {
  static func verifyReactions(script: URL) throws {
    let source = URL(fileURLWithPath: "static/announcers/replies.json")
    let catalog = try JSONDecoder().decode(
      AnnouncementReactions.Catalog.self, from: Data(contentsOf: source))
    var reactions = AnnouncementReactions(url: source)
    let personalities = AnnouncementStyle.allCases.filter(\.hasReactions)
    try require(
      personalities == [.calm, .upbeat, .playful] && Set(catalog.keys) == ["en", "fr"]
        && catalog.values.allSatisfy { Set($0.keys) == Set(personalities.map(\.rawValue)) },
      "Unexpected announcement personalities")
    for style in personalities {
      for language in ["fr", "en"] {
        for event in AnnouncementEvent.allCases {
          let lines = catalog[language]?[style.rawValue]?[event.rawValue] ?? []
          try require(Set(lines).count == 3 && !lines.contains(""), "Missing localized reactions")
          let preview = reactions.preview(style: style, language: language, enabled: true)
          try require(lines.contains(where: preview.hasSuffix), "Wrong event in preview")
          let message = reactions.message(
            ["Ada 121"], event: event, style: style, language: language, enabled: true)
          try require(
            message.contains("Ada 121") && lines.contains(where: message.hasSuffix)
              && !lines.contains { message.hasSuffix($0) && preview.hasSuffix($0) },
            "A reaction repeated or replaced the score")
        }
      }
    }
    for style in AnnouncementStyle.allCases {
      let plain = reactions.message(
        ["Ada 121"], event: .maximum, style: style, language: "en", enabled: !style.hasReactions)
      try require(plain == "Ada 121", "Disabled reactions changed a score")
    }
    for voice in AnnouncementVoice.allCases {
      let sample = reactions.preview(style: .calm, language: "en", enabled: true, voice: voice)
      try require(
        sample.hasPrefix("180 points"), "Switching voices should restart the same preview")
    }
    var missing = AnnouncementReactions(url: nil)
    try require(
      missing.message(["Alice"], event: .victory, style: .playful, language: "fr", enabled: true)
        == "Alice", "Missing audio assets blocked the score")
    let scenario = try Scenario(script: script)
    let members = try scenario.addPlayers(["Ana", "Ben"])
    let match = try scenario.start("darts", members: members)
    let maxScore = try scenario.send("board", ["id": match.id, "frame": "3.4@3.4@3.4@"])
    let next = try scenario.send("board", ["id": match.id, "frame": "BTN@"])
    guard let visit = maxScore.view?.match, let handoff = next.view?.match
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
    let visitLines = Announcer.lines(for: visit, after: match, operation: "board")
    let nextLines = Announcer.lines(for: handoff, after: visit, operation: "board")
    try require(
      visitLines.count == 1 && visitLines.first?.contains("Ana, ") == true
        && visitLines.first?.contains("points left") == true && nextLines.first == "Ben, you’re up",
      "Announce remaining points on the visit and the next player only on handoff")
    try require(
      AnnouncementEvent.newScore(visit, after: match, operation: "board") == .maximum
        && AnnouncementEvent.newScore(handoff, after: visit, operation: "board") == nil
        && AnnouncementEvent.newScore(visit, after: match, operation: "undo") == nil
        && AnnouncementEvent.newScore(visit, after: match, operation: "resume") == nil,
      "A board visit needs exactly one reaction")
  }

  static func verifyAudio() throws {
    try require(
      DartSoundStyle(rawValue: "sitcom") == .sitcom,
      "The existing sound preference must keep selecting quotes")
    try require(
      DartsSound.turnDelay(elapsed: 0, duration: 2.75) == 2.75
        && DartsSound.turnDelay(elapsed: 1, duration: 2.5) == 1.5
        && DartsSound.turnDelay(elapsed: 3, duration: 2.5) == 0,
      "The handoff must wait for the remaining speech without adding a delay after it ends")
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
      ["fr-CA", "fr_CA", "fr-Latn-CA"].allSatisfy { !Announcer.matches($0, "fr") }
        && !Announcer.matches("en-ca", "en") && !Announcer.matches("en_CA", "en"),
      "Canadian voices must be excluded in both languages")
    try require(
      Announcer.matches("fr-FR", "fr") && Announcer.matches("fr-BE", "fr")
        && Announcer.matches("en_GB", "en") && Announcer.matches("en-US", "en")
        && !Announcer.matches("fr-FR", "en"), "Unexpected announcement language filter")
    try verifyAnnouncementVoices()
    try require(
      Announcer.preference("fr") != Announcer.preference("en"),
      "Changing the language overwrote a score voice")
    let neutral = AVSpeechUtterance(string: "180")
    let rates = AnnouncementStyle.allCases.map { style -> AVSpeechUtterance in
      let speech = AVSpeechUtterance(string: "180")
      style.apply(to: speech)
      return speech
    }
    try require(
      rates.allSatisfy {
        $0.pitchMultiplier == neutral.pitchMultiplier && abs($0.rate - neutral.rate) <= 0.04
      } && rates.contains { $0.rate < neutral.rate } && rates.contains { $0.rate > neutral.rate },
      "Personalities should vary the pace without distorting the speaker's voice")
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

  private static func verifyAnnouncementVoices() throws {
    let candidates: [AnnouncementVoices.Candidate] = [
      .init(id: "one", language: "fr-FR", gender: .female, quality: .default),
      .init(id: "two", language: "fr-FR", gender: .female, quality: .enhanced),
      .init(id: "three", language: "fr-BE", gender: .female, quality: .enhanced),
      .init(id: "four", language: "fr-FR", gender: .male, quality: .default),
      .init(id: "five", language: "fr-CA", gender: .male, quality: .premium),
      .init(id: "six", language: "en-US", gender: .male, quality: .premium),
    ]
    let voices = AnnouncementVoices(language: "fr", candidates: candidates.reversed())
    try require(
      voices.preferred(.female) == "two" && voices.preferred(.male) == "four",
      "Choose the best compatible voice of each gender, preferring the local accent on ties")
    let limited = AnnouncementVoices(language: "fr", candidates: Array(candidates.suffix(3)))
    try require(
      limited.preferred(.female) == nil && limited.identifier(for: .female) == "four",
      "Report when the selected voice needs a fallback")
    let empty = AnnouncementVoices(language: "fr", candidates: Array(candidates.suffix(2)))
    try require(
      empty.identifier(for: .female) == nil && empty.identifier(for: .male) == nil,
      "An unavailable language must not select another language or Canadian voice")

    let suite = UUID().uuidString
    guard let prefs = UserDefaults(suiteName: suite) else { throw Check("No voice preferences") }
    defer { prefs.removePersistentDomain(forName: suite) }
    prefs.set("robot", forKey: "announcementStyle")
    prefs.set("com.example.fr-CA", forKey: Announcer.preference("fr"))
    try require(
      Announcer.style(prefs) == .natural
        && Announcer.selection("fr", preferences: prefs) == .female,
      "Obsolete character or device voice persisted")
    for language in ["fr", "en"] {
      let available = Announcer.voices(for: language)
      for voice in AnnouncementVoice.allCases {
        prefs.set(voice.rawValue, forKey: Announcer.preference(language))
        let expected = available.identifier(for: voice)
        for style in AnnouncementStyle.allCases {
          prefs.set(style.rawValue, forKey: "announcementStyle")
          let speech = Announcer.utterance(
            "180", language: language, voices: available, preferences: prefs)
          try require(
            speech?.voice?.identifier == expected
              && (speech?.voice.map { Announcer.matches($0.language, language) }
                ?? (expected == nil)),
            "Changing the personality must not change the selected voice or bypass language filtering"
          )
        }
      }
    }
    try require(
      Announcer.utterance("180", language: "fr", voices: empty, preferences: prefs) == nil,
      "A missing voice must not trigger unfiltered system speech")
  }
}
