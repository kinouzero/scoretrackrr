import SwiftUI

private enum HomeAction: String, CaseIterable {
  case resume, favorite, practice

  @MainActor var item: UIApplicationShortcutItem {
    let title: String
    let icon: String
    switch self {
    case .resume:
      title = L("Resume match")
      icon = "play.fill"
    case .favorite:
      title = L("Play a favorite")
      icon = "star.fill"
    case .practice:
      title = L("Darts practice")
      icon = "target"
    }
    return UIApplicationShortcutItem(type: rawValue, localizedTitle: title, localizedSubtitle: nil,
      icon: UIApplicationShortcutIcon(systemImageName: icon), userInfo: nil)
  }
}

@MainActor
private final class ShortcutScene: NSObject, UIWindowSceneDelegate {
  func windowScene(
    _ windowScene: UIWindowScene, performActionFor shortcutItem: UIApplicationShortcutItem,
    completionHandler: @escaping (Bool) -> Void
  ) {
    guard let action = HomeAction(rawValue: shortcutItem.type) else {
      completionHandler(false)
      return
    }
    HomeShortcuts.inbox.pending = action
    completionHandler(true)
  }
}

@MainActor
private final class HomeShortcuts: NSObject, UIApplicationDelegate {
  // A launch shortcut can arrive before the first window has loaded its library.
  static let inbox = Inbox()
  final class Inbox: ObservableObject {
    @Published var pending: HomeAction?
  }

  func application(
    _ application: UIApplication, configurationForConnecting session: UISceneSession,
    options: UIScene.ConnectionOptions
  ) -> UISceneConfiguration {
    let configuration = session.configuration
    // Keep the dedicated external scoreboard scene and its delegate untouched.
    if session.role == .windowApplication {
      configuration.delegateClass = ShortcutScene.self
      if let item = options.shortcutItem {
        Self.inbox.pending = HomeAction(rawValue: item.type)
      }
    }
    return configuration
  }
}

private struct LaunchSplash: View {
  let recovering: Bool
  @State private var showProgress = false

  var body: some View {
    let status = recovering ? L("Restoring your previous save…") : L("Opening your library…")
    ZStack {
      Color("LaunchBackground")
      RadialGradient(
        colors: [Color(red: 0.12, green: 0.27, blue: 0.56), .clear],
        center: .center, startRadius: 0, endRadius: 290)
      // Keep the logo and wordmark aligned with LaunchScreen.storyboard.
      Image("Splash").accessibilityHidden(true)
      Text("Scoretrackrr")
        .font(.system(size: 34, weight: .heavy)).foregroundStyle(.white)
        .lineLimit(1).minimumScaleFactor(0.65).padding(.horizontal, 16)
        .offset(y: 98)
      if recovering || showProgress {
        HStack(spacing: 8) {
          ProgressView().tint(.white).controlSize(.small)
          Text(status).font(.subheadline).foregroundStyle(.white.opacity(0.85))
            .multilineTextAlignment(.center)
        }
        .padding(.horizontal, 16)
        .offset(y: 145)
      }
    }
    .ignoresSafeArea()
    .preferredColorScheme(.dark)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel("Scoretrackrr")
    .accessibilityValue(status)
    .task {
      // Only delay the indicator. Loading runs independently of this task.
      do { try await Task.sleep(nanoseconds: 600_000_000) } catch { return }
      showProgress = true
    }
  }
}

@main
struct ScoretrackrrApp: App {
  @UIApplicationDelegateAdaptor(HomeShortcuts.self) private var shortcuts
  @StateObject private var store = ScoreStore()
  @StateObject private var board = GranBoard()
  @Environment(\.scenePhase) private var phase

  var body: some Scene {
    WindowGroup {
      let palette = AccentPalette.resolve(store.accent)
      Group {
        if store.loaded {
          MainScreen()
        } else if store.opening != nil || store.problem == nil {
          LaunchSplash(recovering: store.opening == .recovery)
            .onAppear { store.launch() }
        } else {
          GeometryReader { frame in
            ScrollView {
              VStack(spacing: 20) {
                Image(systemName: "externaldrive.badge.exclamationmark").font(.largeTitle)
                  .accessibilityHidden(true)
                Text(store.problem ?? "").multilineTextAlignment(.center)
                Button {
                  store.launch()
                } label: {
                  Label(L("Try again"), systemImage: "arrow.clockwise")
                }.buttonStyle(ActionStyle(primary: true))
                if store.canRestore {
                  Button {
                    store.launch(recovering: true)
                  } label: {
                    Label(
                      L("Restore the previous local save"), systemImage: "clock.arrow.circlepath")
                  }.buttonStyle(ActionStyle(outline: true))
                }
              }.frame(maxWidth: 480).padding().frame(
                maxWidth: .infinity, minHeight: frame.size.height)
            }
          }
        }
      }
      .environment(\.accentPalette, palette)
      .tint(palette.tint)
      .environmentObject(store)
      .environmentObject(board)
      .background {
        if #available(iOS 27, *) {
          ExternalScoreRegistration().allowsHitTesting(false).accessibilityHidden(true)
        }
      }
      .onAppear { store.scoreOutput.board = board }
      .task(id: store.language) {
        UIApplication.shared.shortcutItems = HomeAction.allCases.map(\.item)
      }
      .onOpenURL { store.openLiveScore($0) }
      .environment(\.locale, Locale(identifier: appLanguage))
      .preferredColorScheme(store.theme == "dark" ? .dark : store.theme == "light" ? .light : nil)
      .overlay(alignment: .top) {
        if store.loaded { ProblemBanner().environmentObject(store) }
      }
      .onReceive(NotificationCenter.default.publisher(for: .NSUbiquityIdentityDidChange)) { _ in
        store.accountChanged()
      }
      .onChange(of: phase) { phase in
        store.foreground = phase == .active
        if phase != .active { UIApplication.shared.isIdleTimerDisabled = false }
      }
      .task(id: store.loaded && phase == .active) {
        guard store.loaded, phase == .active else { return }
        await store.refreshCloud()
        while !Task.isCancelled {
          try? await Task.sleep(nanoseconds: 20_000_000_000)
          if !Task.isCancelled { await store.autoSync() }
        }
      }
    }
  }
}

extension Area {
  fileprivate var title: String {
    switch self {
    case .games: return L("Games")
    case .players: return L("Players")
    case .matches: return L("Matches")
    case .stats: return L("Stats")
    case .settings: return L("Settings")
    }
  }

  var symbol: String {
    switch self {
    case .games: return "die.face.5"
    case .players: return "person.2"
    case .matches: return "trophy"
    case .stats: return "chart.bar"
    case .settings: return "slider.horizontal.3"
    }
  }
}

// Keep catalog and history filters while switching tabs or opening a scorecard.
private struct BrowserFilters {
  var game = ""
  var favorites = false
  var match = ""
  var status = ""

  mutating func clearHistoryFilters() {
    match = ""
    status = ""
  }
}

private struct GameSelection: Identifiable {
  let game: Game
  var preset: NamedSetup?
  var id: String { game.id }
}

private struct MainScreen: View {
  @EnvironmentObject private var store: ScoreStore
  @Environment(\.accentPalette) private var palette

  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Namespace private var navigation
  @State private var filters = BrowserFilters()
  @ObservedObject private var shortcuts = HomeShortcuts.inbox
  @State private var selection: GameSelection?

  private func select(_ listing: GameListing, preset: NamedSetup? = nil) {
    if let game = listing.matchGame {
      selection = GameSelection(game: game, preset: preset)
    } else {
      store.practiceOpen = true
    }
  }

  private func openShortcut(_ action: HomeAction) {
    guard !store.editing, store.transfer == nil else { return }
    shortcuts.pending = nil
    guard !store.practiceOpen else { return }
    let library = store.library
    if action == .resume {
      if let record = library.active ?? library.matches.first(where: { $0.playable }) {
        if store.openMatch == record.id { store.recapRevision = library.match?.draftRevision }
        else { store.show(record) }
      } else {
        filters.clearHistoryFilters()
        store.openMatch = nil
        store.area = .matches
      }
      return
    }
    filters.game = ""
    filters.favorites = false
    store.openMatch = nil
    store.area = .games
    if action == .practice {
      if let practice = library.dartsPractice { select(practice) }
    } else {
      let favorites = (library.games.map(\.listing) + [library.dartsPractice].compactMap { $0 })
        .filter(\.favorite)
      if favorites.count == 1, let favorite = favorites.first {
        select(favorite, preset: NamedSetup.read(favorite.id).first)
      } else {
        filters.favorites = !favorites.isEmpty
      }
    }
  }
  @State private var menuVisible = false

  private var liveID: String? {
    guard let match = store.library.match, store.openMatch == match.id,
      match.status == "in_progress" else { return nil }
    return match.id
  }

  private var current: Area { store.openMatch == nil ? store.area : .matches }

  private func tab(_ item: Area, compact: Bool, iconOnly: Bool = false) -> some View {
    let active = item == current
    let live = item == .matches && store.library.active != nil
    return Button {
      if item == .matches, let match = store.library.active {
        if store.openMatch != match.id { store.show(match) }
      } else {
        store.openMatch = nil
        store.area = item
      }
    } label: {
      let icon = Image(systemName: item.symbol)
        .font(.system(size: compact ? 20 : 17, weight: active ? .semibold : .medium))
        .symbolVariant(active ? .fill : .none)
        .overlay(alignment: .topTrailing) {
          if live {
            Circle().fill(Color.positive).frame(width: 8, height: 8)
              .overlay(Circle().stroke(Color.paper, lineWidth: 1)).offset(x: 4, y: -2)
          }
        }
      Group {
        if iconOnly {
          icon.frame(width: 44, height: 44)
        } else if compact {
          VStack(spacing: 3) {
            icon.frame(height: 22)
            Text(item.title).font(.caption.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7)
          }.frame(maxWidth: .infinity, minHeight: 49)
        } else {
          HStack(spacing: 6) {
            icon
            Text(item.title).font(.subheadline.weight(.semibold)).lineLimit(1)
          }.padding(.horizontal, 13).frame(minHeight: 44)
        }
      }
      .foregroundStyle(active ? palette.tint : Color.muted)
      .background {
        if active {
          Capsule().fill(palette.tint.opacity(0.16))
            .matchedGeometryEffect(id: "selection", in: navigation)
        }
      }
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityLabel(item.title)
    .accessibilityShowsLargeContentViewer { Label(item.title, systemImage: item.symbol) }
    .accessibilityAddTraits(active ? .isSelected : [])
    .accessibilityValue(live ? L("In progress") : "")
  }

  private func tabs(vertical: Bool = false, compact: Bool, iconOnly: Bool = false) -> some View {
    let layout =
      vertical ? AnyLayout(VStackLayout(spacing: 4)) : AnyLayout(HStackLayout(spacing: 0))
    return layout {
      ForEach(Area.allCases, id: \.self) { tab($0, compact: compact, iconOnly: iconOnly) }
    }
    .padding(5)
    .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    .animation(reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.86), value: current)
    .controlSurface(in: RoundedRectangle(cornerRadius: vertical ? 28 : 38, style: .continuous))
  }

  private func header(_ wide: Bool) -> some View {
    HStack(spacing: 8) {
      Image("BrandIcon").resizable().frame(width: 38, height: 38).accessibilityHidden(true)
      Text("Scoretrackrr").font(.system(.title2, design: .rounded, weight: .heavy))
        .tracking(-0.8).lineLimit(1).minimumScaleFactor(0.75)
      Spacer()
      if wide { tabs(compact: false) }
    }.frame(maxWidth: 1120).padding(.horizontal, 16).padding(.vertical, wide ? 8 : 6)
      .frame(maxWidth: .infinity)
  }

  @ViewBuilder private var content: some View {
    if store.practiceOpen, let practice = store.library.dartsPractice {
      DartsLab(game: practice)
    } else if let match = store.library.match, store.openMatch == match.id {
      MatchScreen(match: match, navigationVisible: $menuVisible).id(match.id)
    } else {
      switch store.area {
      case .games: GameBrowser(filters: $filters, select: select)
      case .players: PeopleScreen()
      case .matches: MatchList(filters: $filters)
      case .stats: Statistics(filters: $store.statsFilters)
      case .settings: SettingsScreen()
      }
    }
  }

  var body: some View {
    GeometryReader { geo in
      let showNavigation = !store.practiceOpen && (liveID == nil || menuVisible)
      let short = geo.size.height <= 448
      let narrow = geo.size.width < 576
      let wide = geo.size.width >= 1120 && !short
      VStack(spacing: 0) {
        if showNavigation && (wide || (!short && store.openMatch == nil && (!narrow || current == .games))) {
          header(wide)
        }
        HStack(alignment: .top, spacing: 0) {
          if showNavigation && !narrow && !wide {
            ScrollView(showsIndicators: false) {
              tabs(vertical: true, compact: true, iconOnly: short).padding(
                .vertical, short ? 4 : 12)
            }.frame(width: short ? 58 : 88).padding(.leading, 8)
          }
          content.frame(maxWidth: .infinity, maxHeight: .infinity).id(store.area)
        }
        // Keep scrollable controls and their accessibility frames above the tab bar.
        if showNavigation && narrow {
          tabs(compact: true).fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 10).padding(.vertical, 6)
        }
      }
      .foregroundStyle(Color.ink).background(PageBackground())
      .onChange(of: liveID) { _ in menuVisible = false }
      .task(id: shortcuts.pending) {
        if let action = shortcuts.pending { openShortcut(action) }
      }
      .onChange(of: store.editing || store.transfer != nil) { blocked in
        if !blocked, let action = shortcuts.pending { openShortcut(action) }
      }
      .sheet(item: $selection) { selected in
        GameSetup(game: selected.game, preset: selected.preset).editor(store)
      }
    }
  }
}

private struct GameBrowser: View {
  @EnvironmentObject private var store: ScoreStore
  @Binding var filters: BrowserFilters
  let select: (GameListing, NamedSetup?) -> Void
  @State private var selectedGroup: FriendGroup?
  @State private var selectedEvent: Competition?
  @State private var profile: Player?
  @State private var searchLimit = 4
  @State private var showRecent = false
  @AppStorage("gameTheme") private var theme = GameTheme.standard
  @Environment(\.dynamicTypeSize) private var type
  @FocusState private var searching: Bool

  var body: some View {
    let term = filters.game.libraryQuery
    let players =
      term.isEmpty ? [] : store.library.players.filter { $0.name.matchesLibraryQuery(term) }
    let matches = term.isEmpty ? [] : store.library.matches.filter { $0.matchesSearch(term) }
    let groups = term.isEmpty ? [] : (store.library.friendGroups ?? []).filter { $0.name.matchesLibraryQuery(term) }
    let events = term.isEmpty ? [] : (store.library.competitions ?? []).filter { $0.name.matchesLibraryQuery(term) }
    let presets: [PresetResult] = term.isEmpty ? [] : store.library.games.flatMap { game in
      NamedSetup.read(game.id).filter { $0.name.matchesLibraryQuery(term) }
        .map { PresetResult(game: game, setup: $0) }
    }
    let resultCount = max(players.count, matches.count, groups.count, events.count, presets.count)
    let catalog = GameCatalog(
      store.library, search: filters.game, favorites: filters.favorites,
      lastPracticeAt: store.lastPracticeAt)
    ScrollView {
      VStack(alignment: .leading, spacing: 12) {
        if term.isEmpty, let active = catalog.active { resume(active) }
        HStack(spacing: 8) {
          SearchBox(text: $filters.game, hint: L("Games, players, matches"))
            .focused($searching).onSubmit { searching = false }
          star(filters.favorites, label: L("Favorites")) { filters.favorites.toggle() }
            .fieldBox(inset: 0)
          if term.isEmpty && !store.library.matches.isEmpty {
            historyButton(hasRecent: !catalog.recent.isEmpty)
          }
        }
        if term.isEmpty {
          if showRecent && !catalog.recent.isEmpty { latest(catalog.recent) }
          PlayTools()
        }
        if !catalog.games.isEmpty {
          HStack(spacing: 8) {
            Text(filters.favorites ? L("Favorites") : L("Games"))
              .font(.system(.title3, design: .rounded, weight: .bold))
            Text(String(catalog.games.count)).font(.caption.bold().monospacedDigit())
              .foregroundStyle(Color.ocean).padding(.horizontal, 9).padding(.vertical, 3)
              .background(Color.selected, in: Capsule())
          }
          .accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)
          .padding(.top, 4)
        }
        if catalog.games.isEmpty && resultCount == 0 {
          EmptyCard(icon: Area.games.symbol, title: term.isEmpty ? L("No games found") : L("No results"))
          resetFiltersButton {
            filters.game = ""
            filters.favorites = false
          }
        }
        LazyVGrid(
          columns: [
            GridItem(.adaptive(minimum: type.isAccessibilitySize ? 360 : 272), spacing: 12)
          ],
          spacing: 8
        ) {
          ForEach(catalog.games) { game in
            VStack(spacing: 5) {
              HStack(spacing: 4) {
                Button {
                  searching = false
                  select(game, nil)
                } label: {
                  HStack(spacing: 12) {
                    GameIcon(id: game.id, size: 44)
                      .frame(width: 52, height: 52)
                      .background(Color.gameTint(game.id).opacity(0.09),
                        in: RoundedRectangle(cornerRadius: 15, style: .continuous))
                    VStack(alignment: .leading, spacing: 3) {
                      Text(game.name).font(.headline)
                      Text(game.kind).font(.footnote).foregroundStyle(Color.muted)
                    }.fixedSize(horizontal: false, vertical: true).multilineTextAlignment(.leading)
                  }.padding(.leading, 1).frame(
                    maxWidth: .infinity, minHeight: 50, alignment: .leading
                  )
                  .contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityLabel(String(format: L("Play %@"), game.name))
                  .accessibilityHint(game.kind)
                star(game.favorite, label: L("Favorite") + " · " + game.name) {
                  store.run("favorite", ["id": game.id])
                }
              }
              if let match = game.matchGame, let request = match.quickStart(in: store.library) {
                quickStart(match, request: request)
              }
            }.card(10)
          }
        }
        searchResults(presets, groups, events)
        if !players.isEmpty {
          Text(L("Players")).font(.headline)
          ForEach(players.prefix(searchLimit)) { player in
            Button {
              searching = false
              profile = player
            } label: {
              HStack {
                Avatar(
                  name: player.name, photo: player.photo, size: 34, avatar: player.avatar,
                  color: player.color)
                Text(player.name).font(.headline)
                Spacer()
                Image(systemName: "chevron.forward")
              }.card(10)
            }.buttonStyle(.plain).accessibilityLabel(L("Edit player") + " · " + player.name)
          }
        }
        if !matches.isEmpty {
          Text(L("Matches")).font(.headline)
          ForEach(matches.prefix(searchLimit)) { record in
            Button {
              searching = false
              store.show(record)
            } label: {
              HStack {
                GameIcon(id: record.gameId, size: 34)
                VStack(alignment: .leading) {
                  Text(record.name + " · " + record.date(short: true)).bold()
                  Text(record.participants).font(.footnote).foregroundStyle(Color.muted).lineLimit(
                    2)
                }
                Spacer()
                Image(systemName: record.playable ? "play.fill" : "eye")
                  .accessibilityLabel(record.playable ? L("Resume") : L("View"))
              }.card(10)
            }.buttonStyle(.plain)
          }
        }
        if resultCount > searchLimit {
          Button {
            searchLimit += 10
          } label: {
            Label(L("Show more"), systemImage: "chevron.down")
          }.buttonStyle(ActionStyle(outline: true))
        }
      }.page()
    }
    .id(catalog.lastPlayedID)
    .scrollDismissesKeyboard(.interactively)
    .onChange(of: filters.game) { _ in searchLimit = 4 }
    .sheet(item: $profile) { player in PlayerEditor(player: player).editor(store) }
    .sheet(item: $selectedGroup) { group in PlayPicker(members: group.members).editor(store) }
    .sheet(item: $selectedEvent) { event in CompetitionBrowser(selected: event.id).editor(store) }
  }

  private struct PresetResult: Identifiable {
    let game: Game
    let setup: NamedSetup
    var id: String { game.id + "." + setup.name }
  }

  @ViewBuilder private func searchResults(
    _ presets: [PresetResult], _ groups: [FriendGroup], _ events: [Competition]
  ) -> some View {
    if !presets.isEmpty {
      Text(L("Saved setups")).font(.headline)
      ForEach(presets.prefix(searchLimit)) { result in
        Button {
          searching = false
          select(result.game.listing, result.setup)
        } label: { Label(result.setup.name + " · " + result.game.name, systemImage: "star") }
          .buttonStyle(ActionStyle(outline: true))
      }
    }
    if !groups.isEmpty {
      Text(L("Friend groups")).font(.headline)
      ForEach(groups.prefix(searchLimit)) { group in
        Button {
          searching = false
          selectedGroup = group
        } label: { Label(group.name, systemImage: "person.3") }
          .buttonStyle(ActionStyle(outline: true))
      }
    }
    if !events.isEmpty {
      Text(L("Game nights & tournaments")).font(.headline)
      ForEach(events.prefix(searchLimit)) { event in
        Button {
          searching = false
          selectedEvent = event
        } label: { Label(event.name, systemImage: "trophy") }
          .buttonStyle(ActionStyle(outline: true))
      }
    }
  }

  private func quickStart(_ game: Game, request: [String: Any]) -> some View {
    let names = game.quickNames(request, in: store.library)
    let settings = (request["values"] as? FormValues).map { values in
      let deck = store.library.partyDecks?.first { $0.id == values["partyDeck"] }
      return game.setupSummary(values, teams: request["teams"] as? Bool == true, deckName: deck?.name)
    } ?? game.quickSettings ?? ""
    return Button {
      searching = false
      store.run("create", request)
    } label: {
      HStack(spacing: 9) {
        Image(systemName: "bolt.fill").foregroundStyle(Color.ocean)
        VStack(alignment: .leading, spacing: 2) {
          Text(names).font(.subheadline.bold()).lineLimit(type.isAccessibilitySize ? nil : 2)
          Text(settings).font(.footnote).foregroundStyle(Color.muted)
            .lineLimit(type.isAccessibilitySize ? nil : 2)
        }.multilineTextAlignment(.leading)
      }
      .padding(.horizontal, 10).padding(.vertical, 6)
      .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
      .background(Color.ocean.opacity(0.09), in: RoundedRectangle(cornerRadius: 12))
      .contentShape(Rectangle())
    }.buttonStyle(.plain)
      .accessibilityLabel(L("Quick start") + " · " + game.name)
      .accessibilityValue(names + " · " + settings)
  }

  private func resume(_ record: MatchRecord) -> some View {
    Button {
      store.show(record)
    } label: {
      HStack(spacing: 12) {
        GameIcon(id: record.gameId, size: 46)
        VStack(alignment: .leading, spacing: 4) {
          Text(record.name).font(.headline)
          Text(record.summary).font(.subheadline).lineLimit(2)
        }.multilineTextAlignment(.leading)
        Spacer(minLength: 0)
        Image(systemName: "play.circle.fill").font(.largeTitle).accessibilityLabel(L("Resume"))
      }
      .foregroundStyle(.white).padding(14).frame(maxWidth: .infinity)
      .background(
        theme.gradient, in: RoundedRectangle(cornerRadius: 21)
      )
      .contentShape(Rectangle())
    }.buttonStyle(.plain)
  }

  private func openHistory() {
    filters.clearHistoryFilters()
    store.area = .matches
  }

  private func historyButton(hasRecent: Bool) -> some View {
    Button {
      searching = false
      if hasRecent { showRecent.toggle() } else { openHistory() }
    } label: {
      Image(systemName: "clock.arrow.circlepath").font(.title3)
        .foregroundStyle(showRecent && hasRecent ? Color.ocean : Color.ink)
        .frame(width: 46, height: 46).contentShape(Rectangle())
    }.buttonStyle(.plain).fieldBox(inset: 0)
      .accessibilityLabel(hasRecent ? L("Recent matches") : L("Full history"))
      .accessibilityValue(hasRecent ? (showRecent ? L("On") : L("Off")) : "")
  }

  private func latest(_ matches: [MatchRecord]) -> some View {
    VStack(spacing: 0) {
      HStack {
        Text(L("Recent matches")).font(.headline).accessibilityAddTraits(.isHeader)
        Spacer()
        Button(action: openHistory) {
          HStack(spacing: 5) {
            Text(L("Full history"))
            Image(systemName: "arrow.right")
          }.font(.subheadline.bold()).frame(minHeight: 44)
        }
      }.padding(.horizontal, 5)
      ForEach(matches) { record in
        Divider()
        MatchTile(record: record)
      }
    }.card(9)
  }

  private func star(_ selected: Bool, label: String, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      Image(systemName: selected ? "star.fill" : "star").font(.title3)
        .foregroundStyle(selected ? Color.amber : Color.muted)
        .frame(width: 46, height: 46).contentShape(Rectangle())
    }.buttonStyle(.plain).accessibilityLabel(label).accessibilityValue(
      selected ? L("On") : L("Off"))
  }
}

extension MatchRecord {
  fileprivate func matchesSearch(_ query: String) -> Bool {
    name.matchesLibraryQuery(query) || playerNames.matchesLibraryQuery(query)
      || participants.matchesLibraryQuery(query) || options.matchesLibraryQuery(query)
      || summary.matchesLibraryQuery(query)
  }

  fileprivate var playable: Bool { ["paused", "draft", "in_progress"].contains(status) }
  fileprivate func date(short: Bool) -> String {
    guard let date = timestamp else { return String(updatedAt.prefix(10)) }
    let format = Date.FormatStyle(
      date: seriesId == nil ? .omitted : .abbreviated, time: .shortened,
      locale: Locale(identifier: appLanguage))
    return short
      ? date.formatted(
        Date.FormatStyle(locale: Locale(identifier: appLanguage)).month(.abbreviated).day())
      : date.formatted(format)
  }
}

struct MatchTile: View {
  @EnvironmentObject private var store: ScoreStore
  let record: MatchRecord
  var body: some View {
    Button {
      store.show(record)
    } label: {
      HStack(spacing: 9) {
        GameIcon(id: record.gameId, size: 36)
        VStack(alignment: .leading, spacing: 4) {
          Text(record.name).font(.subheadline.bold()).lineLimit(2)
          Text(record.status == "finished" ? record.summary : record.participants)
            .font(.caption).foregroundStyle(Color.muted).lineLimit(2)
        }
        Spacer(minLength: 0)
        VStack(alignment: .trailing, spacing: 4) {
          StatusBadge(status: record.status)
          Text(record.date(short: true)).foregroundStyle(Color.muted).font(.caption2)
        }
        Image(systemName: record.playable ? "play" : "eye").font(.subheadline).foregroundStyle(
          Color.ocean
        )
        .accessibilityLabel(record.playable ? L("Resume") : L("View"))
      }.padding(.horizontal, 5).padding(.vertical, 10).contentShape(Rectangle())
    }.buttonStyle(.plain)
  }
}
func resetFiltersButton(_ reset: @escaping () -> Void) -> some View {
  Button(action: reset) {
    Label(L("Reset filters"), systemImage: "arrow.counterclockwise")
  }.buttonStyle(ActionStyle(outline: true))
}

private struct MatchList: View {
  private struct MatchAction {
    let id: String
    let cancel: Bool
    let revision: UUID
  }

  @EnvironmentObject private var store: ScoreStore
  @EnvironmentObject private var board: GranBoard
  @Binding var filters: BrowserFilters
  @Environment(\.dynamicTypeSize) private var type
  @State private var selection: MatchAction?
  @State private var expanded = Set<String>()

  private var filtered: [MatchRecord] {
    let query = filters.match.libraryQuery
    return store.library.matches.filter { match in
      (filters.status.isEmpty || match.status == filters.status)
        && match.matchesSearch(query)
    }
  }

  var body: some View {
    GeometryReader { geo in
      let filtered = self.filtered
      let wide = PageLayout.wide(geo.size.width, type)
      let paired = wide || (geo.size.width >= 390 && type <= .large)
      let layout =
        paired
        ? AnyLayout(HStackLayout(alignment: .bottom, spacing: 12))
        : AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
      ScrollView {
        LazyVStack(alignment: .leading, spacing: 16) {
          PageActionHeading(
            icon: Area.matches.symbol, title: L("Matches"), actionTitle: L("New match"), wide: wide
          ) { store.area = .games }
          PlayTools(includeGames: false)
          layout {
            VStack(alignment: .leading, spacing: 7) {
              Text(L("Search matches")).font(.footnote.bold())
              SearchBox(
                text: $filters.match, hint: L("Game, player or team"), showsIcon: !paired || wide)
            }
            ChoiceMenu(
              title: L("Match status"),
              choices: [Choice(id: "", name: L("All statuses"))]
                + ["in_progress", "paused", "finished", "cancelled", "draft"].map {
                  Choice(id: $0, name: StatusBadge.title($0))
                }, selected: $filters.status
            )
            .frame(maxWidth: paired ? geo.size.width * 0.39 : .infinity)
          }
          if !filtered.isEmpty && (!filters.status.isEmpty || !filters.match.isEmpty) {
            HStack {
              Text(L("Matches") + " · " + String(filtered.count))
                .font(.footnote).foregroundStyle(Color.muted)
              Spacer()
              Button { filters.clearHistoryFilters() } label: {
                Label(L("Reset filters"), systemImage: "arrow.counterclockwise")
                  .frame(minHeight: 44)
              }.font(.subheadline.bold())
            }
          }
          if filtered.isEmpty {
            EmptyCard(icon: Area.matches.symbol, title: L("No matches found"))
            if !filters.status.isEmpty || !filters.match.isEmpty {
              resetFiltersButton { filters.clearHistoryFilters() }
            }
          }
          ForEach(MatchDay.sections(filtered)) { section in
            if section.id != .distantPast {
              Text(section.id.formatted(Date.FormatStyle(locale: Locale(identifier: appLanguage))
                .weekday(.wide).day().month(.wide).year()))
                .font(.subheadline.bold()).foregroundStyle(Color.muted).accessibilityAddTraits(.isHeader)
            }
            ForEach(section.groups, id: \.first?.id) { group in
              if let current = group.first {
                let key = current.seriesId ?? current.id
                let visible = expanded.contains(key)
                if group.count > 1 {
                  Button {
                    if visible { expanded.remove(key) } else { expanded.insert(key) }
                  } label: {
                    HStack {
                      Label(L("Match series") + " · \(group.count)", systemImage: "repeat")
                      Spacer()
                      Image(systemName: visible ? "chevron.up" : "chevron.down")
                    }.frame(minHeight: 44).contentShape(Rectangle())
                  }.font(.subheadline.bold()).buttonStyle(.plain).foregroundStyle(Color.ocean)
                }
                ForEach(group.prefix(visible ? group.count : 1)) { item in
                  historyCard(item, alongside: geo.size.width > 880 && wide)
                }
              }
            }
          }
        }.page()
      }.scrollDismissesKeyboard(.interactively)
    }
    .onChange(of: store.editRevision) { _ in
      if let selection, !store.validateSelection(selection.revision) { self.selection = nil }
    }
    .alert(
      selection?.cancel == true ? L("Cancel match?") : L("Delete permanently?"),
      isPresented: Binding(get: { selection != nil }, set: { if !$0 { selection = nil } }),
      presenting: selection
    ) { action in
      Button(L("Confirm"), role: .destructive) {
        selection = nil
        let operation = action.cancel ? "cancel" : "deleteMatch"
        if store.run(operation, ["id": action.id], at: action.revision) != nil,
          board.matchID == action.id
        { board.stop() }
      }
      Button(L("Back"), role: .cancel) {}
    }
  }

  private func historyCard(_ item: MatchRecord, alongside: Bool) -> some View {
    let layout = alongside
      ? AnyLayout(HStackLayout(spacing: 16))
      : AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
    return layout {
      HStack(alignment: .top, spacing: 10) {
        GameIcon(id: item.gameId, size: 40)
        VStack(alignment: .leading, spacing: 7) {
          TitleWithDetail(title: item.name, font: .headline) { StatusBadge(status: item.status) }
          if let winners = item.winnerNames {
            Label(winners.isEmpty ? L("Tie") : winners.joined(separator: " · "), systemImage: "trophy.fill")
              .foregroundStyle(Color.ocean).font(.subheadline.bold())
          }
          Text(item.status == "finished" ? item.summary : item.participants).font(.subheadline)
          TagList(tags: item.tags)
          Label(item.date(short: false), systemImage: "clock").font(.caption).foregroundStyle(Color.muted)
        }
      }.frame(maxWidth: .infinity, alignment: .leading)
      actions(item, expand: !alongside)
    }.card()
  }

  private func actions(_ item: MatchRecord, expand: Bool) -> some View {
    let revision = store.editRevision
    return HStack(spacing: 8) {
      Button {
        store.show(item)
      } label: {
        Label(item.playable ? L("Resume") : L("View"), systemImage: item.playable ? "play" : "eye")
      }.buttonStyle(ActionStyle(expand: expand))
      Menu {
        if item.playable {
          Button(role: .destructive) {
            selection = MatchAction(id: item.id, cancel: true, revision: revision)
          } label: { Label(L("Cancel match"), systemImage: "xmark.circle") }
        } else if item.status == "finished", item.rematchIssue == nil {
          Button { store.run("rematch", ["id": item.id], at: revision) }
          label: { Label(L("Rematch"), systemImage: "arrow.counterclockwise") }
        }
        Button(role: .destructive) {
          selection = MatchAction(id: item.id, cancel: false, revision: revision)
        } label: { Label(L("Delete"), systemImage: "trash") }
      } label: {
        Image(systemName: "ellipsis").frame(width: 46, height: 46).fieldBox(inset: 0)
      }.accessibilityLabel(L("Match actions"))
    }
  }
}
