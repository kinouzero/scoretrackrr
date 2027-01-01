import AVFoundation
import Foundation

private func waveHeader(rate: Int, size: Int) -> Data {
  var data = Data("RIFF".utf8)
  func int(_ n: Int, bytes: Int = 4) {
    for i in 0..<bytes { data.append(UInt8(truncatingIfNeeded: n >> (i * 8))) }
  }
  int(36 + size)
  data.append(Data("WAVEfmt ".utf8))
  int(16)
  int(1, bytes: 2)
  int(1, bytes: 2)
  int(rate)
  int(rate * 2)
  int(2, bytes: 2)
  int(16, bytes: 2)
  data.append(Data("data".utf8))
  int(size)
  data.reserveCapacity(44 + size)
  return data
}

enum SitcomCue: String, CaseIterable {
  case single, double, triple, bull, doubleBull, high, maximum, miss, bust, turn, legWin, win

  var title: String {
    switch self {
    case .single: return L("Single")
    case .double: return L("Double")
    case .triple: return L("Triple")
    case .bull: return L("Bull")
    case .doubleBull: return L("Double bull")
    case .high: return L("High score")
    case .maximum: return L("Maximum score")
    case .miss: return L("Miss")
    case .bust: return L("Bust")
    case .turn: return L("Turn change")
    case .legWin: return L("Leg won")
    case .win: return L("Match won")
    }
  }

  func fileName(take: Int) -> String {
    take == 1 ? rawValue + ".wav" : "\(rawValue)-\(take).wav"
  }
}

struct QuoteRotation {
  private var remaining = [SitcomCue: [Int]]()
  private var previous = [SitcomCue: Int]()

  mutating func draw(_ cue: SitcomCue) -> Int {
    var clips = remaining[cue] ?? []
    if clips.isEmpty {
      clips = [1, 2, 3].shuffled()
      if clips.last == previous[cue] { clips.swapAt(0, clips.count - 1) }
    }
    let take = clips.removeLast()
    remaining[cue] = clips
    previous[cue] = take
    return take
  }
}

enum DartSoundStyle: String, CaseIterable {
  case classic, arcade, percussion, crystal, sitcom

  var title: String {
    switch self {
    case .classic: return L("Classic")
    case .arcade: return L("Arcade")
    case .percussion: return L("Percussion")
    case .crystal: return L("Crystal")
    case .sitcom: return L("Crowd")
    }
  }

  func cues(_ sound: String?, audienceSound: String?, turnChanged: Bool = false)
    -> (effect: String?, turn: Bool)
  {
    guard self == .sitcom else { return (sound, false) }
    let impact = audienceSound.flatMap(SitcomCue.init(rawValue:))?.rawValue ?? sound
    // A manual score can end the visit and trigger an impact in the same response.
    return (turnChanged && impact == "next" ? nil : impact, turnChanged)
  }

  func wave(
    for cue: String, take: Int = 1,
    directory: URL? = Bundle.main.resourceURL?.appendingPathComponent("sitcom")
  ) -> Data {
    if self == .sitcom, let directory, let clip = SitcomCue(rawValue: cue),
      let bytes = try? Data(
        contentsOf: directory.appendingPathComponent(clip.fileName(take: take))),
      !bytes.isEmpty
    {
      return bytes
    }
    let notes: [Double]
    let duration: Double
    var brass = false
    switch cue {
    case "double":
      notes = [760, 760]
      duration = 0.12
    case "triple", "high", "maximum":
      notes = [760, 760, 760]
      duration = 0.12
    case "bull":
      notes = [350, 720]
      duration = 0.14
    case "doubleBull":
      notes = [950, 620, 1250]
      duration = 0.13
    case "miss":
      notes = [280]
      duration = 0.24
    case "bust":
      notes = [330, 260, 196, 115]
      duration = 0.28
    case "legWin":
      notes = [523, 659, 784]
      duration = 0.17
      brass = true
    case "win":
      notes = [392, 523, 659, 784, 1047]
      duration = 0.20
      brass = true
    case "next", "turn":
      notes = [610, 430]
      duration = 0.09
    case "alarm":
      notes = [900, 900, 900]
      duration = 0.18
    default:
      notes = [760]
      duration = 0.14
    }
    let rate = 22050
    let count = Int(duration * Double(rate))
    let size = count * notes.count * 2
    var data = waveHeader(rate: rate, size: size)
    // The countdown alarm is shared with timed games and keeps its familiar tone.
    let timbre = cue == "alarm" ? DartSoundStyle.classic : self
    var noise: UInt32 = 1
    for hz in notes {
      var phase = 0.0
      let step = 2 * Double.pi * hz / Double(rate)
      for i in 0..<count {
        let elapsed = Double(i) / Double(count)
        let sample: Double
        switch timbre {
        case .classic, .sitcom:
          let pitch = brass || cue == "alarm" ? hz : hz * (1 - 0.67 * elapsed)
          phase += 2 * .pi * pitch / Double(rate)
          let tone = brass ? sin(phase) + 0.6 * sin(phase * 2) + 0.4 * sin(phase * 3) : sin(phase)
          sample = tone * min(1.0, elapsed * 25, (1 - elapsed) * 5)
        case .arcade:
          // Band-limited square wave with a short octave jump.
          phase += step * (elapsed < 0.3 ? 0.5 : 1)
          let tone = sin(phase) + sin(3 * phase) / 3 + sin(5 * phase) / 5
          sample = tone * min(1.0, elapsed * 40, (1 - elapsed) * 3)
        case .percussion:
          // A rapid pitch drop under a repeatable, short noise attack.
          phase += step * (0.32 + 0.75 * exp(-elapsed * 28))
          noise = noise &* 1_664_525 &+ 1_013_904_223
          let click = (Double(noise) / Double(UInt32.max) - 0.5) * exp(-elapsed * 35)
          let drum = sin(phase) + 0.4 * sin(2 * phase)
          sample = (drum * exp(-elapsed * 4) + click) * min(1.0, elapsed * 80, (1 - elapsed) * 12)
        case .crystal:
          phase += step
          let chime = sin(phase) + 0.5 * sin(phase * 2.71) + 0.24 * sin(phase * 4.12)
          sample = chime * exp(-elapsed * 1.7) * min(1.0, elapsed * 60, (1 - elapsed) * 6)
        }
        let value = Int16(11000 * sample)
        data.append(UInt8(truncatingIfNeeded: value))
        data.append(UInt8(truncatingIfNeeded: value >> 8))
      }
    }
    return data
  }
}

actor DartsSound {
  static let shared = DartsSound()
  private var player: AVAudioPlayer?
  private var quotes = QuoteRotation()
  private var pendingTurn: Task<Void, Never>?

  nonisolated func play(_ sound: String?, audienceSound: String? = nil, turnChanged: Bool = false) {
    guard sound != nil || audienceSound != nil || turnChanged else { return }
    // Reading samples, synthesis and session activation must not block score entry.
    Task { await playCue(sound, audienceSound: audienceSound, turnChanged: turnChanged) }
  }

  func stop() {
    pendingTurn?.cancel()
    pendingTurn = nil
    player?.stop()
    player = nil
  }

  // Both the speech synthesizer and effects follow the system's current media route.
  func preparePlayback() -> Bool {
    #if os(iOS)
      let session = AVAudioSession.sharedInstance()
      guard session.category != .record else { return false }
      do {
        if session.category != .ambient { try session.setCategory(.ambient, mode: .default) }
        try session.setActive(true)
      } catch {
        return false
      }
    #endif
    return true
  }

  private func playNow(_ cue: String, style: DartSoundStyle) {
    player?.stop()
    let event = style == .sitcom ? SitcomCue(rawValue: cue) : nil
    let take = event.map { quotes.draw($0) } ?? 1
    player = try? AVAudioPlayer(data: style.wave(for: cue, take: take))
    if player == nil && style == .sitcom {
      player = try? AVAudioPlayer(data: DartSoundStyle.classic.wave(for: cue))
    }
    if cue == "turn" { player?.volume = 0.6 }
    player?.play()
  }

  static func turnDelay(elapsed: TimeInterval, duration: TimeInterval) -> TimeInterval {
    max(0, duration - elapsed)
  }

  private func playCue(_ sound: String?, audienceSound: String?, turnChanged: Bool) {
    let prefs = UserDefaults.standard
    guard prefs.object(forKey: "sounds") as? Bool != false else { return stop() }
    let style = DartSoundStyle(rawValue: prefs.string(forKey: "dartSoundStyle") ?? "") ?? .classic
    let cues = style.cues(sound, audienceSound: audienceSound, turnChanged: turnChanged)
    guard cues.effect != nil || cues.turn else { return }
    pendingTurn?.cancel()
    pendingTurn = nil
    guard preparePlayback() else { return }
    if let cue = cues.effect { playNow(cue, style: style) }
    guard cues.turn else { return }
    guard let player, player.isPlaying else { return playNow("turn", style: style) }
    let delay = Self.turnDelay(elapsed: player.currentTime, duration: player.duration)
    // Draw only when the handoff plays. A new dart can cancel it while the last quote finishes.
    pendingTurn = Task {
      try? await Task.sleep(for: .seconds(delay))
      guard !Task.isCancelled, prefs.object(forKey: "sounds") as? Bool != false,
        prefs.string(forKey: "dartSoundStyle") == style.rawValue, preparePlayback()
      else { return }
      playNow("turn", style: style)
    }
  }
}

enum AnnouncementVoice: String, CaseIterable {
  case female, male

  var title: String { self == .female ? L("Female") : L("Male") }
}

enum AnnouncementStyle: String, CaseIterable {
  case natural, calm, upbeat, playful

  var hasReactions: Bool { self != .natural }

  var title: String {
    switch self {
    case .natural: return L("Natural")
    case .calm: return L("Calm")
    case .upbeat: return L("Enthusiastic")
    case .playful: return L("Playful")
    }
  }

  func apply(to speech: AVSpeechUtterance) {
    // Keep the installed voice's own pitch and intonation.
    let pace: Float
    switch self {
    case .natural: return
    case .calm: pace = 0.94
    case .upbeat: pace = 1.06
    case .playful: pace = 1.02
    }
    speech.rate = AVSpeechUtteranceDefaultSpeechRate * pace
  }
}

enum AnnouncementEvent: String, CaseIterable {
  case maximum, bust, victory

  static func newScore(_ match: Match, after previous: Match?, operation: String) -> Self? {
    guard let previous, previous.id == match.id,
      ["score", "board", "remote"].contains(operation),
      previous.draftRevision != match.draftRevision,
      match.history.total > previous.history.total,
      let reaction = match.reaction
    else { return nil }
    return Self(rawValue: reaction)
  }

  var lead: String? {
    switch self {
    case .maximum: return L("180 points")
    case .bust: return L("Bust")
    case .victory: return nil
    }
  }
}

struct AnnouncementReactions {
  typealias Catalog = [String: [String: [String: [String]]]]
  private let lines: Catalog
  private var last = [String: String]()
  private var previewKey = ""
  private var previewIndex = 0

  init(url: URL? = Bundle.main.url(forResource: "replies", withExtension: "json")) {
    if let url, let data = try? Data(contentsOf: url),
      let catalog = try? JSONDecoder().decode(Catalog.self, from: data)
    {
      lines = catalog
    } else {
      // A missing reaction catalog must never silence the score.
      lines = [:]
    }
  }

  mutating func draw(_ event: AnnouncementEvent, style: AnnouncementStyle, language: String)
    -> String?
  {
    guard style.hasReactions,
      let candidates = lines[language]?[style.rawValue]?[event.rawValue]
    else { return nil }
    let key = "\(language).\(style.rawValue).\(event.rawValue)"
    let options = candidates.filter { !$0.isEmpty && $0 != last[key] }
    let next = options.randomElement() ?? candidates.first(where: { !$0.isEmpty })
    last[key] = next
    return next
  }

  mutating func message(
    _ lines: [String], event: AnnouncementEvent?, style: AnnouncementStyle, language: String,
    enabled: Bool
  ) -> String {
    let score = lines.joined(separator: ". ")
    guard enabled, let event, let quip = draw(event, style: style, language: language) else {
      return score
    }
    let lead = event.lead.map { $0 + "!" } ?? ""
    return [lead, score.isEmpty ? "" : score + ".", quip].filter { !$0.isEmpty }.joined(
      separator: " ")
  }

  mutating func preview(
    style: AnnouncementStyle, language: String, enabled: Bool, voice: AnnouncementVoice = .female
  ) -> String {
    let key = "\(language).\(voice.rawValue).\(style.rawValue)"
    if key != previewKey { previewIndex = 0 }
    previewKey = key
    guard enabled, style.hasReactions else {
      previewIndex = 0
      return L("180 points. Camille to throw.")
    }
    let event = AnnouncementEvent.allCases[previewIndex]
    previewIndex = (previewIndex + 1) % AnnouncementEvent.allCases.count
    guard let quip = draw(event, style: style, language: language) else {
      return L("180 points. Camille to throw.")
    }
    switch event {
    case .maximum: return L("180 points") + "! " + quip
    case .bust: return L("Bust") + "! " + quip
    case .victory: return L("Camille wins!") + " " + quip
    }
  }
}

// The voice catalog is loaded off the main thread. Keep only the identifiers for playback.
struct AnnouncementVoices {
  struct Candidate {
    let id: String
    let language: String
    let gender: AVSpeechSynthesisVoiceGender
    let quality: AVSpeechSynthesisVoiceQuality
  }

  private let female: String?
  private let male: String?
  private let fallback: String?

  init(language: String, candidates: [Candidate]) {
    let region = language == "fr" ? "fr-FR" : "en-US"
    let ranked = candidates.filter { Announcer.matches($0.language, language) }.sorted { a, b in
      if a.quality != b.quality { return a.quality.rawValue > b.quality.rawValue }
      if (a.language == region) != (b.language == region) { return a.language == region }
      return a.id < b.id
    }
    female = ranked.first { $0.gender == .female }?.id
    male = ranked.first { $0.gender == .male }?.id
    fallback = ranked.first { $0.gender != .unspecified }?.id ?? ranked.first?.id
  }

  var isEmpty: Bool { fallback == nil }

  func preferred(_ voice: AnnouncementVoice) -> String? {
    voice == .female ? female : male
  }

  func identifier(for voice: AnnouncementVoice) -> String? {
    preferred(voice) ?? fallback
  }
}

enum Announcer {
  static func style(_ preferences: UserDefaults = .standard) -> AnnouncementStyle {
    AnnouncementStyle(rawValue: preferences.string(forKey: "announcementStyle") ?? "") ?? .natural
  }

  static func preference(_ language: String) -> String { "announcer.\(language)" }

  static func selection(_ language: String, preferences: UserDefaults = .standard)
    -> AnnouncementVoice
  {
    AnnouncementVoice(rawValue: preferences.string(forKey: preference(language)) ?? "") ?? .female
  }

  static func voices(for language: String) -> AnnouncementVoices {
    let candidates = AVSpeechSynthesisVoice.speechVoices().compactMap {
      voice -> AnnouncementVoices.Candidate? in
      if #available(iOS 17, macOS 14, *), !voice.voiceTraits.isEmpty { return nil }
      return .init(
        id: voice.identifier, language: voice.language, gender: voice.gender, quality: voice.quality
      )
    }
    return AnnouncementVoices(language: language, candidates: candidates)
  }

  static func matches(_ tag: String, _ language: String) -> Bool {
    let locale = Locale(identifier: tag)
    return locale.language.languageCode?.identifier == language && locale.region?.identifier != "CA"
  }

  static func lines(for match: Match, after previous: Match?, operation: String) -> [String] {
    let same = previous?.id == match.id
    var parts: [String] = operation == "undo" ? [L("Score undone")] : []
    let changed = match.players.filter { player in
      same && previous?.players.first(where: { $0.id == player.id })?.score != player.score
    }
    for player in changed {
      if match.gameId != "darts" {
        parts.append(player.name + ", " + player.score)
      } else if player.score == "1" {
        parts.append(String(format: L("%@, one point left"), player.name))
      } else {
        parts.append(String(format: L("%@, %@ points left"), player.name, player.score))
      }
    }
    if match.status == "finished" {
      let winners = match.players.filter(\.winner).map(\.name)
      switch winners.count {
      case 0: parts.append(L("Tie"))
      case 1: parts.append(String(format: L("%@ wins"), winners[0]))
      default: parts.append(String(format: L("Winners, %@"), winners.joined(separator: ", ")))
      }
    } else if match.pendingOwner == nil, let active = match.players.first(where: \.active) {
      let thrower = active.member ?? active.name
      let former = previous?.players.first(where: \.active)
      if !same || former?.id != active.id
        || former?.member != active.member
        || previous?.pendingOwner != nil
      {
        parts.append(String(format: L("%@, you’re up"), thrower))
      }
      if match.gameId == "darts", let route = match.checkouts.first {
        let words = route.map { code -> String in
          if code == "DB" || code == "D25" { return L("Double bull") }
          if code == "SB" || code == "B" || code == "25" { return L("Bull") }
          guard let first = code.first, ["S", "D", "T"].contains(first),
            Int(code.dropFirst()) != nil
          else { return code }
          guard first != "S" else { return String(code.dropFirst()) }
          let prefix = first == "D" ? L("Double") : L("Triple")
          return prefix + " " + code.dropFirst()
        }
        parts.append(String(format: L("For the win, %@"), words.joined(separator: ", ")))
      }
    }
    return parts
  }

  static func utterance(
    _ text: String, language: String, voices: AnnouncementVoices,
    preferences: UserDefaults = .standard
  ) -> AVSpeechUtterance? {
    let selected = selection(language, preferences: preferences)
    guard let id = voices.identifier(for: selected),
      let voice = AVSpeechSynthesisVoice(identifier: id),
      matches(voice.language, language)
    else { return nil }
    let speech = AVSpeechUtterance(string: text)
    speech.voice = voice
    style(preferences).apply(to: speech)
    return speech
  }
}
