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

  mutating func draw(_ cue: SitcomCue, count: Int = 3) -> Int {
    precondition((1...3).contains(count))
    var clips = remaining[cue] ?? []
    if clips.isEmpty {
      clips = Array(1...count).shuffled()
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

  static func forPack(_ key: String, fallback: Self) -> Self {
    key == "fun" ? .sitcom : Self(rawValue: key) ?? fallback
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
    case "triple":
      notes = [760, 760, 760]
      duration = 0.12
    case "high":
      notes = [620, 920, 1340]
      duration = 0.11
    case "maximum":
      notes = [700, 1050, 1400, 1750]
      duration = 0.11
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
    let shift = cue == "alarm" ? 1.0 : [1.0, 1.12, 0.88][take - 1]
    for base in notes {
      let hz = base * shift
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
  private var lastSelection = ""
  private var lastEvents: [String: [String]]?
  private var pendingTurn: Task<Void, Never>?

  nonisolated func play(
    _ sound: String?, audienceSound: String? = nil, turnChanged: Bool = false, game: String = ""
  ) {
    guard sound != nil || audienceSound != nil || turnChanged else { return }
    // Reading samples, synthesis and session activation must not block score entry.
    Task {
      await playCue(sound, audienceSound: audienceSound, turnChanged: turnChanged, game: game)
    }
  }

  func stop() {
    pendingTurn?.cancel()
    pendingTurn = nil
    player?.stop()
    player = nil
  }

  private func preparePlayback() -> Bool {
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

  private func playNow(
    _ cue: String, style: DartSoundStyle, key: String, pack: SoundPack?, volume: Float
  ) {
    player?.stop()
    player = nil
    let files = pack?.events[cue] ?? []
    let selection = key.isEmpty ? style.rawValue : key
    if lastSelection != selection || lastEvents != pack?.events {
      quotes = QuoteRotation()
      lastSelection = selection
      lastEvents = pack?.events
    }
    let take =
      SitcomCue(rawValue: cue).map { quotes.draw($0, count: files.isEmpty ? 3 : files.count) } ?? 1
    if let pack, !files.isEmpty {
      let url = SoundPacks.local.folder(pack.id).appendingPathComponent(files[take - 1])
      player = try? AVAudioPlayer(contentsOf: url)
    }
    if player == nil { player = try? AVAudioPlayer(data: style.wave(for: cue, take: take)) }
    player?.volume = volume * (cue == "turn" ? 0.6 : 1)
    if player?.play() != true && !files.isEmpty {
      player = try? AVAudioPlayer(data: style.wave(for: cue, take: take))
      player?.volume = volume
      player?.play()
    }
  }

  static func turnDelay(elapsed: TimeInterval, duration: TimeInterval) -> TimeInterval {
    max(0, duration - elapsed)
  }

  private func playCue(_ sound: String?, audienceSound: String?, turnChanged: Bool, game: String) {
    let prefs = UserDefaults.standard
    let volume = Float(prefs.object(forKey: "packVolume") as? Double ?? 1)
    guard !prefs.bool(forKey: "silentMode"), prefs.object(forKey: "sounds") as? Bool != false,
      volume > 0
    else { return stop() }
    let key = game.isEmpty ? "" : prefs.string(forKey: "audioPack." + game) ?? ""
    let pack = SoundPacks.local.pack(key)
    let fallback = DartSoundStyle(rawValue: prefs.string(forKey: "dartSoundStyle") ?? "") ?? .classic
    let style = DartSoundStyle.forPack(key, fallback: fallback)
    let routing: DartSoundStyle = key.isEmpty ? style : .sitcom
    let cues = routing.cues(sound, audienceSound: audienceSound, turnChanged: turnChanged)
    guard cues.effect != nil || cues.turn else { return }
    pendingTurn?.cancel()
    pendingTurn = nil
    guard preparePlayback() else { return }
    func play(_ cue: String) { playNow(cue, style: style, key: key, pack: pack, volume: volume) }
    if let cue = cues.effect { play(cue) }
    guard cues.turn else { return }
    guard let player, player.isPlaying else { return play("turn") }
    let delay = Self.turnDelay(elapsed: player.currentTime, duration: player.duration)
    pendingTurn = Task {
      try? await Task.sleep(for: .seconds(delay))
      guard !Task.isCancelled, prefs.object(forKey: "sounds") as? Bool != false,
        !prefs.bool(forKey: "silentMode"), preparePlayback()
      else { return }
      play("turn")
    }
  }
}
