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
      var preferences = snapshot.iosPreferencesV1
    {
      preferences.removeRetiredVoiceSettings()
      guard preferences.isValid else { throw EngineFailure.invalid }
      library = snapshot.library
      iosPreferencesV1 = preferences
    } else {
      library = text
      iosPreferencesV1 = nil
    }
  }

  func matchesEarlierRevision(_ revision: String, replacingWith data: String?) throws -> Bool {
    // The first checkpoints covered only the library. Do not lose untracked local settings
    // when the other device upgraded first and its new snapshot includes preferences.
    if digest(Data(library.utf8)) == revision {
      guard let data, let local = iosPreferencesV1,
        let incoming = try CloudSnapshot(reading: data).iosPreferencesV1
      else { return true }
      return !incoming.wouldReplaceCustomSettings(local)
    }
    guard let preferences = iosPreferencesV1?.earlierV1 else { return false }
    let previous = CloudSnapshot(library: library, preferences: preferences)
    return digest(Data(try previous.encoded().utf8)) == revision
  }

  func encoded() throws -> String {
    let encoder = JSONEncoder()
    // The checkpoint hashes the exact file bytes, including dictionaries and photo data.
    encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
    return String(decoding: try encoder.encode(self), as: UTF8.self)
  }
}

struct CloudPreferences: Codable, Equatable, Sendable {
  // Many named presets can reference the same roster. Index it once per snapshot.
  private struct Roster {
    let players: Set<String>
    let teams: Set<String>

    init(_ library: Library) {
      players = Set(library.players.map(\.id))
      teams = Set(library.teams.map(\.id))
    }
  }

  private struct Setup: Codable, Equatable, Sendable {
    let options: [String: String]
    let order: [String]

    init(game: Game, options: [String: String], order: [String], roster: Roster) {
      let teams = game.teams == "only" || (game.teams == "optional" && options["teams"] == "true")
      // Reuse the game's option validation. A private Time's Up! deck never leaves its device.
      var restored = game.restoredOptions(options)
      restored["teams"] = String(teams)
      self.options = restored
      let available = teams ? roster.teams : roster.players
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
  ]
  private static func validChoice(_ key: String, _ value: String) -> Bool {
    choices[key]?.contains(value) == true || (key == "accent" && RGBColor(hex: value) != nil)
  }

  private static let switches = [
    "sounds": true, "haptics": true,
    "leftHanded": false, "liveScores": false,
    "externalScores": false, "partyTilt": false, "outdoorMode": false,
  ]

  private var selections: [String: String]
  private var flags: [String: Bool]
  private var setups: [String: Setup] = [:]
  private var goals: [String: Int] = [:]

  // Absent in older snapshots. A missing collection must not erase local favorites.
  private var namedSetups: [String: [NamedSetup]]?
  private var ownedGames: [String]?

  fileprivate func wouldReplaceCustomSettings(_ local: Self) -> Bool {
    for (key, value) in local.selections where value != Self.choices[key]?.first {
      if selections[key] != value { return true }
    }
    for (key, value) in local.flags where value != Self.switches[key] {
      if let incoming = flags[key], incoming != value { return true }
    }
    if let ownedGames, !Set(local.ownedGames ?? []).isSubset(of: ownedGames) { return true }
    if let namedSetups, let presets = local.namedSetups,
      presets.contains(where: { namedSetups[$0.key] != $0.value })
    { return true }
    return local.setups.contains { setups[$0.key] != $0.value }
      || local.goals.contains { goals[$0.key] != $0.value }
  }

  // Recreate the previous V1 encoding only when it can represent every local choice.
  fileprivate var earlierV1: Self? {
    guard flags["outdoorMode"] != true, namedSetups?.isEmpty != false, ownedGames?.isEmpty != false
    else { return nil }
    var previous = self
    previous.flags.removeValue(forKey: "outdoorMode")
    previous.namedSetups = nil
    previous.ownedGames = nil
    return previous
  }

  private static func clean(
    _ presets: [NamedSetup], game: Game, roster: Roster, keeping local: [NamedSetup] = []
  ) -> [NamedSetup] {
    presets.map { preset in
      let setup = Setup(game: game, options: preset.options, order: preset.order, roster: roster)
      var options = setup.options
      if game.id == "times-up" {
        options["partyDeck"] = local.first { $0.name == preset.name }?.options["partyDeck"]
      }
      return NamedSetup(name: preset.name, options: options, order: setup.order)
    }
  }

  init(_ defaults: UserDefaults, library: Library) {
    selections = Dictionary(
      uniqueKeysWithValues: Self.choices.map { key, choices in
        let value = defaults.string(forKey: key) ?? choices[0]
        return (key, Self.validChoice(key, value) ? value : choices[0])
      })
    flags = Dictionary(
      uniqueKeysWithValues: Self.switches.map { key, fallback in
        (key, defaults.object(forKey: key) as? Bool ?? fallback)
      })
    let owned = Set(defaults.stringArray(forKey: "ownedGames") ?? [])
    ownedGames = library.games.map(\.id).filter(owned.contains).sorted()
    namedSetups = [:]
    lazy var roster = Roster(library)
    for game in library.games {
      let named = NamedSetup.read(game.id, defaults: defaults)
      if !named.isEmpty {
        namedSetups?[game.id] = Self.clean(named, game: game, roster: roster)
      }
      guard let options = defaults.dictionary(forKey: "setup." + game.id) as? [String: String]
      else { continue }
      let order = defaults.stringArray(forKey: "setupOrder." + game.id) ?? []
      setups[game.id] = Setup(game: game, options: options, order: order, roster: roster)
    }
    for player in library.players {
      let goal = defaults.integer(forKey: "matchGoal." + player.id)
      if (1...100).contains(goal) { goals[player.id] = goal }
    }
  }

  // Earlier V1 backups included speech output. Ignore those fields before strict key validation.
  fileprivate mutating func removeRetiredVoiceSettings() {
    for key in ["announcer.fr", "announcer.en", "announcementStyle"] { selections.removeValue(forKey: key) }
    for key in ["spokenScores", "announcementReplies"] { flags.removeValue(forKey: key) }
  }

  fileprivate var isValid: Bool {
    selections.count == Self.choices.count
      && selections.allSatisfy { Self.validChoice($0.key, $0.value) }
      && (flags.keys == Self.switches.keys || Set(flags.keys) == Set(Self.switches.keys).subtracting(["outdoorMode"]))
      && (namedSetups ?? [:]).values.allSatisfy { presets in
        presets.count <= NamedSetup.limit
          && Set(presets.map { $0.name.lowercased() }).count == presets.count
          && presets.allSatisfy {
            (1...40).contains($0.name.count)
              && !$0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
              && $0.order.count <= 256
          }
      }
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
    if let ownedGames {
      let owned = Set(ownedGames)
      let known = library.games.map(\.id).filter(owned.contains).sorted()
      if (defaults.stringArray(forKey: "ownedGames") ?? []) != known {
        defaults.set(known, forKey: "ownedGames")
      }
    }
    lazy var roster = Roster(library)
    // Never use an identifier supplied by an untrusted file as a defaults key.
    for game in library.games {
      var primary: NamedSetup?
      if let namedSetups {
        let local = NamedSetup.read(game.id, defaults: defaults)
        let saved = namedSetups[game.id].map {
          Self.clean($0, game: game, roster: roster, keeping: local)
        } ?? []
        primary = saved.first
        if saved != local { NamedSetup.write(saved, for: game.id, defaults: defaults) }
      }
      let key = "setup." + game.id
      let orderKey = "setupOrder." + game.id
      if let saved = setups[game.id] {
        let setup = Setup(game: game, options: saved.options, order: saved.order, roster: roster)
        let current = defaults.dictionary(forKey: key) as? [String: String]
        var options = setup.options
        if game.id == "times-up" {
          // Quick start mirrors the first favorite. Only older unnamed setups reuse the existing deck.
          options["partyDeck"] = (primary?.options ?? current)?["partyDeck"]
        }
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
