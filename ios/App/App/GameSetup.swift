import SwiftUI

extension View {
  func setupRow() -> some View {
    listRowSeparator(.hidden).listRowBackground(Color.clear)
      .listRowInsets(EdgeInsets(top: 5, leading: 16, bottom: 5, trailing: 16))
  }
}

// SwiftUI's default disclosure style handles taps across the whole List row,
// including taps intended for the nested favorite and the other controls.
private struct SetupDisclosure: DisclosureGroupStyle {
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  func makeBody(configuration: Configuration) -> some View {
    VStack(alignment: .leading, spacing: 0) {
      Button {
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.18)) {
          configuration.isExpanded.toggle()
        }
      } label: {
        HStack {
          configuration.label
          Spacer()
          Image(systemName: configuration.isExpanded ? "chevron.down" : "chevron.forward")
            .font(.caption.bold()).accessibilityHidden(true)
        }
        .frame(minHeight: 44).contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .accessibilityValue(Text(L(configuration.isExpanded ? "Expanded" : "Collapsed")))
      if configuration.isExpanded { configuration.content }
    }
  }
}

extension Game {
  func setupSummary(_ config: FormValues, teams: Bool, deckName: String?) -> String {
    let series = winningLegs(config) > 1
    var items = [teams ? L("Teams") : L("Individual")]
    if let deckName { items.append(deckName) }
    for field in options {
      if field.id == "cork" || (field.id == "startingRule" && !series)
        || (field.id == "sets" && !allowsSets(config))
        || (usesSurprises(config) && ["passCards", "variableRows"].contains(field.id)) { continue }
      let value = config[field.id] ?? field.value
      if field.type == "toggle" {
        if value == "true" {
          items.append(field.label)
        } else if field.value == "true" {
          items.append(field.label + " · " + L("Off"))
        }
      } else if let choice = field.choices?.first(where: { $0.id == value }) {
        items.append(choice.name)
      } else if !value.isEmpty {
        items.append(field.label + " · " + value)
      }
    }
    if items.count == 1 { items.append(L("Standard rules")) }
    return items.joined(separator: "  ·  ")
  }
}

struct GameSetup: View {
  @EnvironmentObject private var store: ScoreStore
  @Environment(\.dismiss) private var dismiss
  let game: Game
  let event: Competition?
  let tableName: String?
  let cancelFixture: (() -> Void)?
  @State private var seeded = false
  @State private var lineup = SetupLineup()
  @State private var teams: Bool
  @State private var values: FormValues
  @State private var add = false
  @State private var settingsExpanded = false
  @State private var presets: [NamedSetup]
  @State private var naming = false
  @State private var presetName: String
  private let preset: NamedSetup?
  @State private var customStraights: Bool
  @State private var customScores: FormValues = [:]
  @State private var partyDeck = ""

  init(
    game: Game, event: Competition? = nil, initial: [String] = [], grouped: Bool? = nil,
    tableName: String? = nil, preset: NamedSetup? = nil, cancelFixture: (() -> Void)? = nil
  ) {
    self.game = game
    self.event = event
    self.tableName = tableName
    self.cancelFixture = cancelFixture
    if event?.next != nil || !initial.isEmpty {
      var lineup = SetupLineup()
      lineup.members = event?.next?.ids ?? initial
      _lineup = State(initialValue: lineup)
    }
    self.preset = preset
    _presetName = State(initialValue: preset?.name ?? "")
    var presets = NamedSetup.read(game.id)
    let defaults = UserDefaults.standard
    if presets.isEmpty, let old = defaults.dictionary(forKey: "setup." + game.id) as? FormValues {
      let order = defaults.stringArray(forKey: "setupOrder." + game.id) ?? []
      presets = [NamedSetup(name: L("Favorite setup"), options: old, order: order)]
    }
    _presets = State(initialValue: presets)
    let replay = event?.next?.presets?.first { $0.gameId == game.id }
    let config = replay?.values ?? preset?.options ?? presets.first?.options
    _partyDeck = State(initialValue: config?["partyDeck"] ?? "")
    _teams = State(
      initialValue: event?.teams ?? grouped
        ?? (game.teams == "only" || (game.teams == "optional" && config?["teams"] == "true"))
    )
    let old = game.restoredOptions(config ?? [:])
    _values = State(initialValue: old)
    _customStraights = State(initialValue: !["30/40", "25/30"].contains(Self.straights(old, game)))
  }

  private static func straights(_ values: FormValues, _ game: Game) -> String {
    ["smallStraight", "largeStraight"].map { id in
      values[id] ?? game.options.first(where: { $0.id == id })?.value ?? ""
    }.joined(separator: "/")
  }

  private var seated: Set<String> {
    guard tableName != nil else { return [] }
    return Set((store.library.playTables ?? []).flatMap(\.members))
  }

  private var options: [Choice] {
    if let next = event?.next, next.pairs != nil {
      return zip(next.ids, next.names).map { Choice(id: $0.0, name: $0.1) }
    }
    let busy = seated
    if teams {
      let namesByID = Dictionary(
        uniqueKeysWithValues: store.library.players.map { ($0.id, $0.name) })
      return store.library.teams.filter { busy.isDisjoint(with: $0.members) }.map { team in
        let names = team.members.compactMap { namesByID[$0] }.joined(separator: ", ")
        return Choice(
          id: team.id, name: [team.name, names].filter { !$0.isEmpty }.joined(separator: " · "))
      }
    }
    return store.library.players.filter { !busy.contains($0.id) }.map {
      Choice(id: $0.id, name: $0.name)
    }
  }

  private var configurable: Bool {
    !game.options.isEmpty || (event == nil && game.teams == "optional")
  }
  private var configurationKey: String { "setup." + game.id }
  private var orderKey: String { "setupOrder." + game.id }

  private var series: Bool { game.winningLegs(values) > 1 }
  private var members: [String] { lineup.members }
  private var maximum: Int { game.participantLimit(values) }
  private var graybeard: Bool { game.id == "skull-king" && members.count == 2 }
  private var lineupValues: FormValues {
    var answers = values
    if let deck = selectedDeck { answers["partyDeck"] = deck.id }
    if graybeard { answers["loot"] = "false" }
    return answers
  }

  private var activeValues: Binding<FormValues> {
    Binding(get: { values }, set: { values = game.activeOptions($0) })
  }
  private var selectionIssue: String? {
    if tableName != nil && !Set(options.map(\.id)).isSuperset(of: members) {
      return L(
        "Players at another table are already seated. Freeing a table pauses its match and keeps the scores."
      )
    }
    if members.count > maximum {
      return series
        ? L("For multiple legs or sets, choose exactly two players or two teams.")
        : String(format: L("Select no more than %d players."), maximum)
    }
    guard teams, event?.next?.pairs == nil else { return nil }
    let selected = Set(members)
    let groups = store.library.teams.filter { selected.contains($0.id) }
    let all = groups.flatMap(\.members)
    if Set(all).count != all.count {
      return L("Each player can belong to only one team in this match.")
    }
    if all.count > 256 { return L("Select teams with at most 256 players in total.") }
    if game.id == "belote", groups.contains(where: { $0.members.count != 2 }) {
      return L("Select two teams of two.")
    }
    if game.id == "times-up", all.count > 12 || groups.contains(where: { $0.members.count < 2 }) {
      return L("Choose teams of at least two, with up to 12 players in total.")
    }
    return nil
  }

  private var selectedDeck: PartyDeck? {
    game.id == "times-up" ? store.library.partyDecks?.first { $0.id == partyDeck } : nil
  }

  private var settingsSummary: String {
    game.setupSummary(lineupValues, teams: teams, deckName: selectedDeck?.name)
  }

  private var optionIssue: String? {
    if let deck = selectedDeck, deck.exceedsDrawLimit(values["cardCount"]) {
      return String(format: L("Choose up to %d cards. The app draws them at random."), deck.count)
    }
    guard let field = game.options.first(where: { !$0.accepts(values[$0.id] ?? $0.value) })
    else { return nil }
    if let min = field.min, let max = field.max {
      return String(format: L("Enter a number from %d to %d for “%@”."), min, max, field.label)
    }
    return L("Check the entry before saving.")
  }

  var body: some View {
    NavigationStack {
      List {
        VStack(alignment: .leading, spacing: 14) {
          HStack(spacing: 10) {
            GameIcon(id: game.id, size: 40)
            TitleWithDetail(title: game.name) {
              let limit = game.min == maximum ? String(maximum) : "\(game.min)–\(maximum)"
              Text(limit + " " + (teams ? L("teams") : L("players")))
                .font(.caption.bold()).foregroundStyle(.secondary)
            }
          }
          if let tableName { Label(tableName, systemImage: "square.grid.2x2").font(.headline) }
          if !presets.isEmpty && event == nil { presetPicker }
          if configurable {
            DisclosureGroup(isExpanded: $settingsExpanded) {
              VStack(alignment: .leading, spacing: 12) { settings }.padding(.top, 4)
            } label: {
              VStack(alignment: .leading, spacing: 4) {
                Label(L("Match settings"), systemImage: "slider.horizontal.3")
                  .font(.subheadline.bold()).foregroundStyle(Color.ink)
                if !settingsExpanded {
                  Text(settingsSummary).lineLimit(2).font(.footnote)
                    .foregroundStyle(Color.muted).multilineTextAlignment(.leading)
                }
              }
              .accessibilityElement(children: .ignore).accessibilityLabel(L("Match settings"))
              .accessibilityValue(settingsSummary)
            }.disclosureGroupStyle(SetupDisclosure()).tint(.ocean)
          }
          HStack {
            Text(teams ? L("Teams") : L("Players")).font(.headline)
            Spacer()
            if event == nil && members.count < maximum {
              Button {
                add = true
              } label: {
                Label(teams ? L("Add team") : L("Add player"), systemImage: "plus.circle")
                  .frame(minHeight: 44)
              }.font(.subheadline.bold()).buttonStyle(.borderless)
            }
          }
          if lineup.adjusted && !didSave {
            Label(
              L("Some saved participants could not be added. Check the playing order."),
              systemImage: "info.circle"
            )
            .font(.footnote).foregroundStyle(.secondary)
          }
        }.setupRow()
        if let next = event?.next {
          Text(next.names.joined(separator: " · ")).setupRow()
        } else {
          OrderedRoster(options: options, ordered: $lineup.members, maximum: maximum, teams: teams)
        }
        if game.maxLegsPerSet != nil && members.count >= 2 {
          OptionPicker(title: L("Cork winner"), choices: corkChoices, value: $lineup.corkWinner)
            .setupRow()
        }
      }
      .listStyle(.plain).scrollDismissesKeyboard(.interactively)
      .environment(\.editMode, .constant(.active))
      .navigationTitle(L("New match")).navigationBarTitleDisplayMode(.inline)
      .safeAreaInset(edge: .bottom, spacing: 0) { setupActions }
      .onAppear {
        guard !seeded else { return }
        seeded = true
        if let preset {
          apply(preset)
        } else if event == nil, game.teams != "only", let owner = store.primaryPlayerID,
          !seated.contains(owner)
        {
          lineup.seed(owner, teams: teams)
        }
      }
      .sheet(isPresented: $naming) {
        NavigationStack {
          Form {
            Section {
              TextField(L("Setup name"), text: $presetName)
            } footer: {
              Text(L("Choose a name of up to 40 characters. Save up to 20 setups per game."))
            }
          }
          .navigationTitle(L("Save setup")).navigationBarTitleDisplayMode(.inline)
          .toolbar {
            ToolbarItem(placement: .cancellationAction) {
              Button(L("Cancel")) { naming = false }
            }
            ToolbarItem(placement: .confirmationAction) {
              Button(replacing ? L("Replace setup") : L("Save")) {
                save()
                naming = false
              }.disabled(!canSave)
            }
          }
        }.presentationDetents([.medium, .large])
      }
      .sheet(isPresented: $add, onDismiss: { store.problem = nil }) {
        Group {
          if teams {
            TeamEditor { lineup.add($0, limit: maximum) }
          } else {
            PlayerEditor { lineup.add($0, limit: maximum) }
          }
        }.overlay(alignment: .top) { ProblemBanner() }
      }
    }
  }

  private var setupActions: some View {
    let issue = selectionIssue ?? optionIssue
    return VStack(spacing: 8) {
      if let warning = issue {
        Label(warning, systemImage: "exclamationmark.triangle")
          .font(.footnote.weight(.medium)).foregroundStyle(Color.negative)
          .padding(.horizontal, 10).padding(.vertical, 6)
          .background(Color.paper, in: RoundedRectangle(cornerRadius: 12))
      } else if members.count < game.min {
        let prompt = teams ? L("Teams · %d (min. %d)") : L("Players · %d (min. %d)")
        Text(String(format: prompt, members.count, game.min))
          .font(.footnote.weight(.medium)).monospacedDigit().foregroundStyle(Color.muted)
      }
      HStack(spacing: 10) {
        Button {
          if let cancelFixture { cancelFixture() } else { dismiss() }
        } label: {
          Label(L("Cancel"), systemImage: "xmark").labelStyle(.iconOnly)
        }.buttonStyle(ScoreButton()).frame(width: 46)
        if event == nil {
          Button {
            naming = true
          } label: {
            Label(
              didSave ? L("Saved") : L("Save setup"), systemImage: didSave ? "checkmark" : "star"
            )
            .labelStyle(.iconOnly)
          }.buttonStyle(ScoreButton()).frame(width: 46).disabled(issue != nil)
        }
        Button {
          start()
        } label: {
          Label(L("Create match"), systemImage: "play.fill")
        }.buttonStyle(ScoreButton(primary: true))
          .disabled(issue != nil || !(game.min...maximum).contains(members.count))
      }.groupedControls()
    }.padding(.horizontal, 16).padding(.vertical, 10)
      .background(Color(uiColor: .systemBackground))
      .overlay(alignment: .top) { Divider() }
  }

  private var corkChoices: [Choice] {
    let names = Dictionary(uniqueKeysWithValues: options.map { ($0.id, $0.name) })
    return [Choice(id: "", name: L("Playing order"))]
      + members.compactMap { id in names[id].map { Choice(id: id, name: $0) } }
  }

  private var cleanName: String { presetName.trimmingCharacters(in: .whitespacesAndNewlines) }
  private var replacing: Bool {
    presets.contains { $0.name.lowercased() == cleanName.lowercased() }
  }
  private var canSave: Bool {
    (1...40).contains(cleanName.count) && (replacing || presets.count < NamedSetup.limit)
  }

  private var presetPicker: some View {
    Menu {
      ForEach(presets) { preset in
        Button { apply(preset) } label: { Label(preset.name, systemImage: "play") }
      }
      Divider()
      Menu {
        ForEach(presets) { preset in
          Button(role: .destructive) {
            persist(presets.filter { $0.id != preset.id })
            if presetName == preset.name { presetName = "" }
          } label: { Label(preset.name, systemImage: "trash") }
        }
      } label: { Label(L("Delete"), systemImage: "trash") }
    } label: {
      Label(L("Saved setups") + " · \(presets.count)", systemImage: "star")
        .font(.subheadline.bold()).frame(maxWidth: .infinity, minHeight: 44)
    }.buttonStyle(.borderless)
  }

  @ViewBuilder private var settings: some View {
    if game.id == "times-up" {
      PartySetup(selected: selectedDeck) { deck in
        partyDeck = deck?.id ?? ""
        if let deck { values["cardCount"] = String(deck.count) }
      }
    }
    ForEach(game.options.filter { $0.id != "cork" }) { field in
      if field.id == "smallStraight" {
        straightOptions
      }
      if graybeard && field.id == "loot" {
        Text(L("With two players, Graybeard’s ghost joins the game. Loot cards are disabled."))
          .font(.footnote).foregroundStyle(.secondary)
      } else if field.id == "sets", let limit = game.maxLegsPerSet, !game.allowsSets(values) {
        Text(String(format: L("To play sets, choose between 2 and %d winning legs."), limit))
          .font(.footnote).foregroundStyle(.secondary)
      } else if game.usesSurprises(values) && field.id == "passCards" {
        Text(
          String(
            format: L(
              "Up to %d players. Card passing and variable rows are unavailable with this expansion."
            ), maximum)
        )
        .font(.footnote).foregroundStyle(.secondary)
      } else if field.id == "variableRows" && game.usesSurprises(values) {
        EmptyView()
      } else if field.id == "startingRule" && !series {
        EmptyView()
      } else if customStraights || !["smallStraight", "largeStraight"].contains(field.id) {
        MatchField(field: field, values: activeValues)
      }
    }
    if game.teams == "optional" && event == nil {
      Toggle(
        L("Play in teams"),
        isOn: Binding(get: { teams }, set: changeMode)
      ).font(.subheadline.bold()).tint(.ocean).matchBox(Color.ocean.opacity(0.055))
    }
  }

  private var straightOptions: some View {
    OptionPicker(
      title: L("Straight scores"),
      choices: [
        Choice(id: "30/40", name: "30 / 40"), Choice(id: "25/30", name: "25 / 30"),
        Choice(id: "custom", name: L("Custom")),
      ],
      value: Binding(
        get: { customStraights ? "custom" : Self.straights(values, game) },
        set: { choice in
          if choice == "custom" {
            if !customStraights { values.merge(customScores) { _, restored in restored } }
            customStraights = true
          } else {
            if customStraights {
              for field in game.options
              where field.id == "smallStraight" || field.id == "largeStraight" {
                customScores[field.id] = values[field.id] ?? field.value
              }
            }
            customStraights = false
            let scores = choice.split(separator: "/")
            values["smallStraight"] = String(scores[0])
            values["largeStraight"] = String(scores[1])
          }
        }))
  }

  private func changeMode(_ asTeams: Bool) {
    guard teams != asTeams else { return }
    teams = asTeams
    lineup.switchMode()
  }

  private func apply(_ preset: NamedSetup) {
    presetName = preset.name
    let config = preset.options
    partyDeck = config["partyDeck"] ?? ""
    let teamMode = game.teams == "only" || (game.teams == "optional" && config["teams"] == "true")
    let restored = game.restoredOptions(config)
    changeMode(teamMode)
    values = restored
    customScores = [:]
    customStraights = !["30/40", "25/30"].contains(Self.straights(restored, game))
    let available = options.map(\.id)
    lineup.apply(preset.order, available: Set(available), limit: game.participantLimit(restored))
  }

  private func persist(_ choices: [NamedSetup]) {
    presets = choices
    NamedSetup.write(choices, for: game.id)
    UserDefaults.standard.set(choices.first?.options, forKey: configurationKey)
    UserDefaults.standard.set(choices.first?.order, forKey: orderKey)
  }

  private var currentSetup: NamedSetup {
    var config = lineupValues
    config["teams"] = String(teams)
    return NamedSetup(name: cleanName, options: config, order: members)
  }

  private var didSave: Bool { !cleanName.isEmpty && presets.contains(currentSetup) }

  private func save() {
    persist([currentSetup] + presets.filter { $0.name.lowercased() != cleanName.lowercased() })
  }

  private func start() {
    var answers = lineupValues
    if let index = members.firstIndex(of: lineup.corkWinner) { answers["cork"] = String(index + 1) }
    var request: [String: Any] = [
      "gameId": game.id, "teams": teams, "members": members, "values": answers,
    ]
    request["tableName"] = tableName
    if let event {
      request["competitionId"] = event.id
      request["expected"] = event.played.count
    }
    if store.run("create", request) != nil { dismiss() }
  }
}

struct OrderedRoster: View {
  @EnvironmentObject private var store: ScoreStore
  @Environment(\.dynamicTypeSize) private var type
  let options: [Choice]
  @Binding var ordered: [String]
  let maximum: Int
  var teams = false
  var useGroups = true
  @State private var query = ""
  @State private var page = 0
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  @FocusState private var searching: Bool

  @ViewBuilder private var candidates: some View {
    let selected = Set(ordered)
    let filter = query.libraryQuery
    let available = options.filter {
      !selected.contains($0.id) && $0.name.matchesLibraryQuery(filter)
    }
    let pageSize = 8
    let pages = (available.count + pageSize - 1) / pageSize
    let index = min(page, max(0, pages - 1))
    if !options.isEmpty {
      SearchBox(text: $query, hint: teams ? L("Team or player name") : L("Search players"))
        .focused($searching).onSubmit { searching = false }
        .onChange(of: query) { _ in page = 0 }
    }
    if available.isEmpty && (ordered.isEmpty || !filter.isEmpty) {
      Text(teams ? L("No teams found") : L("No players found")).font(.footnote).foregroundStyle(
        .secondary)
    }
    let columns = teams || type.isAccessibilitySize ? GridItem.Size.flexible() : .adaptive(minimum: 135)
    LazyVGrid(columns: [GridItem(columns, spacing: 8)], spacing: 8) {
      ForEach(available.dropFirst(index * pageSize).prefix(pageSize)) { candidate in
        Button {
          guard ordered.count < maximum, !ordered.contains(candidate.id) else { return }
          searching = false
          store.selectionFeedback()
          withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) {
            ordered.append(candidate.id)
            query = ""
          }
        } label: {
          HStack(spacing: 7) {
            Image(systemName: "plus.circle").foregroundStyle(Color.ocean).accessibilityHidden(
              true)
            icon(candidate)
            Text(candidate.name).font(.footnote.bold()).lineLimit(teams ? 4 : 2)
              .multilineTextAlignment(.leading)
          }.frame(minHeight: 32).matchBox(edge: .secondary.opacity(0.28), padding: 8)
        }.buttonStyle(.plain)
      }
    }
    if pages > 1 { Pages(index: index, count: pages) { page = $0 } }
  }

  var body: some View {
    if !ordered.isEmpty {
      VStack(alignment: .leading, spacing: 10) {
        let layout =
          type.isAccessibilitySize
          ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout())
        layout {
          Text(L("Playing order") + " (\(ordered.count)/\(maximum))").font(.subheadline.bold())
          if !type.isAccessibilitySize { Spacer() }
          if ordered.count > 1 {
            Button {
              store.selectionFeedback()
              var next = ordered.shuffled()
              if next == ordered && next.count > 1 { next.swapAt(0, 1) }
              withAnimation(reduceMotion ? nil : .spring(response: 0.48, dampingFraction: 0.68)) {
                ordered = next
              }
            } label: {
              Label(L("Shuffle"), systemImage: "shuffle")
            }.buttonStyle(ScoreButton(compact: true))
              .frame(maxWidth: type.isAccessibilitySize ? .infinity : 120)
          }
        }
        if ordered.count > 1 {
          Text(L("Drag the handles to change the playing order.")).font(.footnote).foregroundStyle(
            .secondary)
        }
      }.setupRow()
    }
    Section {
      ForEach(ordered, id: \.self) { id in
        if let option = options.first(where: { $0.id == id }) {
          HStack(spacing: 10) {
            Text("\((ordered.firstIndex(of: id) ?? 0) + 1)")
              .font(.subheadline.bold().monospacedDigit()).foregroundStyle(Color.ocean)
            icon(option)
            Text(option.name).font(.subheadline.bold()).frame(
              maxWidth: .infinity, alignment: .leading)
            Button {
              store.selectionFeedback()
              ordered.removeAll { $0 == id }
            } label: {
              Image(systemName: "xmark").frame(width: 44, height: 44)
            }.buttonStyle(.borderless).accessibilityLabel(L("Remove") + " · " + option.name)
          }.matchBox(Color.ocean.opacity(0.09), padding: 6).setupRow()
        }
      }.onMove { ordered.move(fromOffsets: $0, toOffset: $1) }
    }.onChange(of: teams) { _ in
      query = ""
      page = 0
    }
    let showGroups = useGroups && !teams && store.library.friendGroups?.isEmpty == false
    if showGroups || ordered.count < maximum {
      VStack(alignment: .leading, spacing: 10) {
        if showGroups {
          FriendPicker(options: options, maximum: maximum, ordered: $ordered)
        }
        if ordered.count < maximum { candidates }
      }.setupRow()
    }
  }

  private func icon(_ choice: Choice) -> some View {
    let player = store.library.players.first { $0.id == choice.id }
    let team = store.library.teams.first { $0.id == choice.id }
    return Avatar(
      name: player?.name ?? team?.name ?? choice.name, photo: player?.photo, size: 26,
      avatar: player?.avatar, color: player?.color ?? team?.color)
  }
}
