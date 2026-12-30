import Foundation

// Keep the scoring engine's portable format independent of iOS settings.
struct CloudSnapshot: Codable, Sendable {
  let library: String
  let iosPreferencesV1: CloudPreferences?

  init(library: String, preferences: CloudPreferences) {
    self.library = library
    iosPreferencesV1 = preferences
  }

  init(reading text: String) throws {
    // Older native and 0.2 backups go through the engine's original validation unchanged.
    let data = Data(text.utf8)
    if let snapshot = try? JSONDecoder().decode(Self.self, from: data),
      let preferences = snapshot.iosPreferencesV1
    {
      guard preferences.isValid else { throw EngineFailure.invalid }
      self = snapshot
    } else {
      library = text
      iosPreferencesV1 = nil
    }
  }

  func encoded() throws -> String {
    let encoder = JSONEncoder()
    // The checkpoint hashes the exact file bytes, including dictionaries and photo data.
    encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
    return String(decoding: try encoder.encode(self), as: UTF8.self)
  }
}

struct CloudPreferences: Codable, Equatable, Sendable {
  private struct Setup: Codable, Equatable, Sendable {
    let options: [String: String]
    let order: [String]

    init(game: Game, options: [String: String], order: [String], library: Library) {
      let teams = game.teams == "only" || (game.teams == "optional" && options["teams"] == "true")
      // Reuse the game's option validation. A private Time's Up! deck never leaves its device.
      var restored = game.restoredOptions(options)
      restored["teams"] = String(teams)
      self.options = restored
      let available = Set(teams ? library.teams.map(\.id) : library.players.map(\.id))
      var seen = Set<String>()
      self.order = Array(
        order.filter { available.contains($0) && seen.insert($0).inserted }
          .prefix(game.participantLimit(restored)))
    }
  }

  // Only these preferences travel. The first choice is the default, including on a fresh install.
  private static let choices = [
    "language": ["system", "en", "fr"],
    "theme": ["system", "light", "dark"],
    "accent": [
      "blue", "cyan", "emerald", "lime", "gold", "indigo", "violet", "pink", "red", "coral",
    ],
    "gameTheme": ["standard", "felt", "night", "lagoon", "ember", "graphite"],
    "dartSoundStyle": DartSoundStyle.allCases.map(\.rawValue),
    "announcementStyle": AnnouncementStyle.allCases.map(\.rawValue),
    Announcer.preference("fr"): AnnouncementVoice.allCases.map(\.rawValue),
    Announcer.preference("en"): AnnouncementVoice.allCases.map(\.rawValue),
  ]
  private static let switches = [
    "sounds": true, "haptics": true, "announcementReplies": true,
    "leftHanded": false, "spokenScores": false, "liveScores": false,
    "externalScores": false, "partyTilt": false,
  ]

  private let selections: [String: String]
  private let flags: [String: Bool]
  private var setups: [String: Setup] = [:]
  private var goals: [String: Int] = [:]

  init(_ defaults: UserDefaults, library: Library) {
    selections = Dictionary(
      uniqueKeysWithValues: Self.choices.map { key, choices in
        let value = defaults.string(forKey: key)
        return (key, choices.first { $0 == value } ?? choices[0])
      })
    flags = Dictionary(
      uniqueKeysWithValues: Self.switches.map { key, fallback in
        (key, defaults.object(forKey: key) as? Bool ?? fallback)
      })
    for game in library.games {
      guard let options = defaults.dictionary(forKey: "setup." + game.id) as? [String: String]
      else { continue }
      let order = defaults.stringArray(forKey: "setupOrder." + game.id) ?? []
      setups[game.id] = Setup(game: game, options: options, order: order, library: library)
    }
    for player in library.players {
      let goal = defaults.integer(forKey: "matchGoal." + player.id)
      if (1...100).contains(goal) { goals[player.id] = goal }
    }
  }

  fileprivate var isValid: Bool {
    selections.count == Self.choices.count
      && selections.allSatisfy { Self.choices[$0.key]?.contains($0.value) == true }
      && flags.keys == Self.switches.keys
      && goals.values.allSatisfy { (1...100).contains($0) }
      && setups.values.allSatisfy { $0.order.count <= 256 }
  }

  func apply(to defaults: UserDefaults, library: Library) {
    for (key, value) in selections where defaults.string(forKey: key) != value {
      defaults.set(value, forKey: key)
    }
    for (key, value) in flags where defaults.object(forKey: key) as? Bool != value {
      defaults.set(value, forKey: key)
    }
    // Never use an identifier supplied by an untrusted file as a defaults key.
    for game in library.games {
      let key = "setup." + game.id
      let orderKey = "setupOrder." + game.id
      if let saved = setups[game.id] {
        let setup = Setup(game: game, options: saved.options, order: saved.order, library: library)
        let current = defaults.dictionary(forKey: key) as? [String: String]
        var options = setup.options
        if game.id == "times-up" { options["partyDeck"] = current?["partyDeck"] }
        if current != options { defaults.set(options, forKey: key) }
        if defaults.stringArray(forKey: orderKey) != setup.order {
          defaults.set(setup.order, forKey: orderKey)
        }
      } else if defaults.object(forKey: key) != nil || defaults.object(forKey: orderKey) != nil {
        defaults.removeObject(forKey: key)
        defaults.removeObject(forKey: orderKey)
      }
    }
    for player in library.players {
      let key = "matchGoal." + player.id
      if defaults.object(forKey: key) as? Int != goals[player.id] {
        defaults.set(goals[player.id], forKey: key)
      }
    }
  }
}
