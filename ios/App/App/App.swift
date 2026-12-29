import SwiftUI

@main
struct ScoretrackrrApp: App {
  @StateObject private var store = ScoreStore()
  @StateObject private var board = GranBoard()
  @Environment(\.scenePhase) private var phase

  var body: some Scene {
    WindowGroup {
      Group {
        if store.loaded {
          MainScreen()
        } else if store.opening != nil || store.problem == nil {
          VStack(spacing: 20) {
            Image("BrandIcon").resizable().frame(width: 64, height: 64).accessibilityHidden(true)
            ProgressView(
              store.opening == .recovery
                ? L("Restoring your previous save…") : L("Opening your library…")
            )
          }.padding().onAppear { store.launch() }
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
      .tint(Color.ocean)
      .environmentObject(store)
      .environmentObject(board)
      .background {
        if #available(iOS 27, *) {
          ExternalScoreRegistration().allowsHitTesting(false).accessibilityHidden(true)
        }
      }
      .onAppear { store.scoreOutput.board = board }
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

private struct MainScreen: View {
  @EnvironmentObject private var store: ScoreStore

  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Namespace private var navigation
  @State private var filters = BrowserFilters()
  @State private var statsFilters = StatsFilters()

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
      .foregroundStyle(active ? Color.ocean : Color.ink)
      .background {
        if active {
          Capsule().fill(Color.ocean.opacity(0.14))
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
      Image("BrandIcon").resizable().frame(width: 32, height: 32).accessibilityHidden(true)
      Text("Scoretrackrr").font(.headline.bold()).tracking(-0.65)
      Spacer()
      if wide { tabs(compact: false) }
    }.frame(maxWidth: 1120).padding(.horizontal, 16).padding(.vertical, wide ? 8 : 6)
      .frame(maxWidth: .infinity)
  }

  @ViewBuilder private var content: some View {
    if let match = store.library.match, store.openMatch == match.id {
      MatchScreen(match: match).id(match.id)
    } else {
      switch store.area {
      case .games: GameBrowser(filters: $filters)
      case .players: PeopleScreen()
      case .matches: MatchList(filters: $filters)
      case .stats: Statistics(filters: $statsFilters)
      case .settings: SettingsScreen()
      }
    }
  }

  var body: some View {
    GeometryReader { geo in
      let short = geo.size.height <= 448
      let narrow = geo.size.width < 576
      let wide = geo.size.width >= 1120 && !short
      VStack(spacing: 0) {
        if wide || (store.openMatch == nil && !short) { header(wide) }
        HStack(alignment: .top, spacing: 0) {
          if !narrow && !wide {
            ScrollView(showsIndicators: false) {
              tabs(vertical: true, compact: true, iconOnly: short).padding(
                .vertical, short ? 4 : 12)
            }.frame(width: short ? 58 : 88).padding(.leading, 8)
          }
          content.frame(maxWidth: .infinity, maxHeight: .infinity).id(store.area)
        }
        // Keep scrollable controls and their accessibility frames above the tab bar.
        if narrow {
          tabs(compact: true).fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 10).padding(.vertical, 6)
        }
      }
      .foregroundStyle(Color.ink).background(Color.canvas.ignoresSafeArea())
    }
  }
}

private struct GameBrowser: View {
  @EnvironmentObject private var store: ScoreStore
  @Binding var filters: BrowserFilters
  @State private var setup: Game?
  @State private var showRecent = false
  @Environment(\.dynamicTypeSize) private var type
  @FocusState private var searching: Bool

  var body: some View {
    let catalog = GameCatalog(store.library, search: filters.game, favorites: filters.favorites)
    ScrollView {
      VStack(alignment: .leading, spacing: 12) {
        if let active = catalog.active { resume(active) }
        CompetitionButton()
        TablesButton()
        PlayTools()
        HStack(spacing: 8) {
          SearchBox(text: $filters.game, hint: L("Search games"))
            .focused($searching).onSubmit { searching = false }
          star(filters.favorites, label: L("Favorites")) { filters.favorites.toggle() }
            .fieldBox(inset: 0)
          if !store.library.matches.isEmpty {
            historyButton(hasRecent: !catalog.recent.isEmpty)
          }
        }
        if showRecent && !catalog.recent.isEmpty {
          latest(catalog.recent)
        }
        if catalog.games.isEmpty {
          EmptyCard(icon: Area.games.symbol, title: L("No games found"))
          resetFiltersButton {
            filters.game = ""
            filters.favorites = false
          }
        }
        LazyVGrid(
          columns: [
            GridItem(.adaptive(minimum: type.isAccessibilitySize ? 360 : 272), spacing: 12)
          ],
          spacing: 10
        ) {
          ForEach(catalog.games) { game in
            HStack(spacing: 4) {
              Button {
                searching = false
                setup = game
              } label: {
                HStack(spacing: 12) {
                  GameIcon(id: game.id, size: 44)
                  Text(game.name).font(.headline).fixedSize(horizontal: false, vertical: true)
                    .multilineTextAlignment(.leading)
                }.padding(.leading, 5).frame(
                  maxWidth: .infinity, minHeight: 50, alignment: .leading
                )
                .contentShape(Rectangle())
              }.buttonStyle(.plain).accessibilityLabel(String(format: L("Play %@"), game.name))
              if let request = game.quickStart(in: store.library) {
                Button {
                  searching = false
                  store.run("create", request)
                } label: {
                  Image(systemName: "bolt.fill").frame(width: 44, height: 44)
                }.buttonStyle(.plain).foregroundStyle(Color.ocean)
                  .accessibilityLabel(L("Quick start") + " · " + game.name)
              }
              star(game.favorite, label: L("Favorite") + " · " + game.name) {
                store.run("favorite", ["id": game.id])
              }
            }.card(9)
          }
        }
      }.page()
    }
    .scrollDismissesKeyboard(.interactively)
    .sheet(item: $setup) { game in GameSetup(game: game).editor(store) }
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
        LinearGradient(
          colors: [Color(hex: "142967"), Color(hex: "2342b8")],
          startPoint: .leading, endPoint: .trailing), in: RoundedRectangle(cornerRadius: 21)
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
  fileprivate var playable: Bool { ["paused", "draft", "in_progress"].contains(status) }
  fileprivate func date(short: Bool) -> String {
    guard
      let date = try? Date(
        updatedAt, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true))
    else { return String(updatedAt.prefix(10)) }
    let format = Date.FormatStyle(
      date: .abbreviated, time: short ? .omitted : .shortened,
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
          Text(record.participants).font(.caption).foregroundStyle(Color.muted).lineLimit(1)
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
private func resetFiltersButton(_ reset: @escaping () -> Void) -> some View {
  Button(action: reset) {
    Label(L("Reset filters"), systemImage: "arrow.counterclockwise")
  }.buttonStyle(ActionStyle(outline: true))
}

private struct MatchList: View {
  @EnvironmentObject private var store: ScoreStore
  @EnvironmentObject private var board: GranBoard
  @Binding var filters: BrowserFilters
  @State private var selection: MatchRecord?
  @State private var pending = ""

  private var filtered: [MatchRecord] {
    let query = filters.match.libraryQuery
    return store.library.matches.filter { match in
      (filters.status.isEmpty || match.status == filters.status)
        && (match.name.matchesLibraryQuery(query) || match.playerNames.matchesLibraryQuery(query)
          || match.participants.matchesLibraryQuery(query)
          || match.options.matchesLibraryQuery(query)
          || match.summary.matchesLibraryQuery(query))
    }
  }

  var body: some View {
    GeometryReader { geo in
      let filtered = self.filtered
      let layout =
        geo.size.width >= 680
        ? AnyLayout(HStackLayout(alignment: .bottom, spacing: 16))
        : AnyLayout(VStackLayout(alignment: .leading, spacing: 14))
      ScrollView {
        LazyVStack(alignment: .leading, spacing: 16) {
          layout {
            PageHeading(icon: Area.matches.symbol, title: L("Matches"))
            Button {
              store.area = .games
            } label: {
              Label(L("New match"), systemImage: "plus")
            }
            .buttonStyle(ActionStyle(primary: true, expand: geo.size.width < 680))
          }
          CompetitionButton()
          TablesButton()
          layout {
            VStack(alignment: .leading, spacing: 7) {
              Text(L("Search matches")).font(.footnote.bold())
              SearchBox(text: $filters.match, hint: L("Game, player or team"))
            }
            ChoiceMenu(
              title: L("Match status"),
              choices: [Choice(id: "", name: L("All statuses"))]
                + ["in_progress", "paused", "finished", "cancelled", "draft"].map {
                  Choice(id: $0, name: StatusBadge.title($0))
                }, selected: $filters.status)
          }
          if filtered.isEmpty {
            EmptyCard(icon: Area.matches.symbol, title: L("No matches found"))
            if !filters.status.isEmpty || !filters.match.isEmpty {
              resetFiltersButton { filters.clearHistoryFilters() }
            }
          }
          ForEach(filtered) { item in
            let row =
              geo.size.width > 880
              ? AnyLayout(HStackLayout(spacing: 16))
              : AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
            row {
              HStack(alignment: .top, spacing: 10) {
                GameIcon(id: item.gameId, size: 40)
                VStack(alignment: .leading, spacing: 9) {
                  HStack {
                    Text(item.name).font(.headline)
                    Spacer(minLength: 0)
                    StatusBadge(status: item.status)
                  }
                  Text(item.participants).font(.subheadline).foregroundStyle(Color.muted)
                  TagList(tags: item.tags)
                  Label(item.date(short: false), systemImage: "clock").font(.caption)
                    .foregroundStyle(Color.muted)
                }
              }.frame(maxWidth: .infinity, alignment: .leading)
              actions(item, expand: geo.size.width <= 880)
            }.card()
          }
        }.page()
      }.scrollDismissesKeyboard(.interactively)
    }
    .alert(
      pending == "cancel" ? L("Cancel match?") : L("Delete permanently?"),
      isPresented: Binding(get: { selection != nil }, set: { if !$0 { selection = nil } }),
      presenting: selection
    ) { item in
      Button(L("Confirm"), role: .destructive) {
        if store.run(pending, ["id": item.id]) != nil, board.matchID == item.id { board.stop() }
      }
      Button(L("Back"), role: .cancel) {}
    }
  }

  private func actions(_ item: MatchRecord, expand: Bool) -> some View {
    HStack(spacing: 8) {
      Button {
        store.show(item)
      } label: {
        Label(item.playable ? L("Resume") : L("View"), systemImage: item.playable ? "play" : "eye")
      }.buttonStyle(ActionStyle(expand: expand))
      if item.playable {
        Button {
          pending = "cancel"
          selection = item
        } label: {
          Image(systemName: "xmark.circle")
        }
        .accessibilityLabel(L("Cancel match"))
      } else if item.status == "finished", item.rematchIssue == nil {
        Button {
          store.run("rematch", ["id": item.id])
        } label: {
          Image(systemName: "arrow.counterclockwise")
        }
        .accessibilityLabel(L("Rematch"))
      }
      Button {
        pending = "deleteMatch"
        selection = item
      } label: {
        Image(systemName: "trash").foregroundStyle(Color.negative)
      }
      .accessibilityLabel(L("Delete"))
    }.buttonStyle(ActionStyle(expand: false, outline: true))
  }
}
