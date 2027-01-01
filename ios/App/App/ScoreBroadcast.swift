import ActivityKit
import SwiftUI

@available(iOS 16.2, *)
@MainActor
final class LiveScoreController {
  private var lastMatch: String?
  private var lastScore: ScoreActivity.ContentState?
  private var operation: Task<Void, Never>?

  // Serialize starts, updates and stops. A slow dismissal must not end a newer game.
  func publish(_ match: RemoteMatch?, foreground: Bool, report: @escaping (String) -> Void) {
    let state = match?.liveScore
    let previous = operation
    operation = Task {
      await previous?.value
      guard !Task.isCancelled else { return }
      let activities = Activity<ScoreActivity>.activities
      for existing in activities where existing.attributes.matchID != match?.id {
        await existing.end(nil, dismissalPolicy: .immediate)
      }
      guard let match, let state else {
        lastMatch = nil
        lastScore = nil
        return
      }
      let content = ActivityContent(state: state, staleDate: Date().addingTimeInterval(7200))
      if let activity = activities.first(where: { $0.attributes.matchID == match.id }) {
        if lastScore != state { await activity.update(content) }
      } else {
        // Respect manual dismissal until a new match starts or the user explicitly re-enables it.
        guard lastMatch != match.id, foreground else { return }
        guard ActivityAuthorizationInfo().areActivitiesEnabled else {
          report(L("Enable Live Activities in iOS Settings."))
          return
        }
        do {
          _ = try Activity<ScoreActivity>.request(
            attributes: ScoreActivity(matchID: match.id), content: content, pushType: nil)
        } catch {
          report(L("Unable to start a Live Activity."))
          return
        }
      }
      lastScore = state
      lastMatch = match.id
    }
    previous?.cancel()
  }
}

@MainActor
final class ExternalScore: ObservableObject {
  static let shared = ExternalScore()
  @Published var match: AudienceScore?
}

// Earlier systems connect the external scene from the manifest. iOS 27 also
// requires a registration tied to a visible controller in the primary window.
@available(iOS 27, *)
struct ExternalScoreRegistration: UIViewControllerRepresentable {
  final class Host: UIViewController {
    var registration: UISceneAccessoryRegistration?

    override func viewDidLoad() {
      super.viewDidLoad()
      let config = UISceneConfiguration()
      config.delegateClass = ExternalScoreScene.self
      registration = registerSceneAccessory(.externalNonInteractive(sceneConfiguration: config))
    }
  }

  func makeUIViewController(context: Context) -> Host { Host() }
  func updateUIViewController(_ host: Host, context: Context) {}
}

@MainActor
final class ExternalScoreScene: UIResponder, UIWindowSceneDelegate {
  var window: UIWindow?

  func scene(
    _ scene: UIScene, willConnectTo session: UISceneSession,
    options connectionOptions: UIScene.ConnectionOptions
  ) {
    guard let display = scene as? UIWindowScene else { return }
    let window = UIWindow(windowScene: display)
    window.rootViewController = UIHostingController(rootView: StadiumScore())
    self.window = window
    window.isHidden = false
  }

  func sceneDidDisconnect(_ scene: UIScene) {
    window?.isHidden = true
    window = nil
  }
}

private struct StadiumScore: View {
  @ObservedObject var display = ExternalScore.shared

  var body: some View {
    StadiumCanvas(match: display.match)
  }
}

private enum StadiumColor {
  static let pale = Color(red: 0.73, green: 0.83, blue: 1)
  static let mint = Color(red: 0.41, green: 1, blue: 0.8)
  static let gold = Color(red: 1, green: 0.81, blue: 0.38)
}

private struct StadiumCanvas: View {
  let match: AudienceScore?

  var body: some View {
    ZStack {
      LinearGradient(
        colors: [
          Color(red: 0.07, green: 0.15, blue: 0.29), Color(red: 0.02, green: 0.04, blue: 0.1),
        ],
        startPoint: .topLeading, endPoint: .bottomTrailing
      ).ignoresSafeArea()
      if let match, !match.players.isEmpty {
        GeometryReader { area in
          let unit = min(area.size.height, area.size.width)
          let portrait = area.size.width < area.size.height
          VStack(spacing: unit * 0.024) {
            HStack(spacing: unit * 0.025) {
              Text(match.title).font(.system(size: unit * 0.052, weight: .bold))
              Spacer(minLength: 0)
              if !match.round.isEmpty {
                Text(match.round).font(.system(size: unit * 0.042, weight: .semibold))
                  .foregroundStyle(StadiumColor.pale)
              }
              clock(match, size: unit * 0.064)
            }
            if !match.headline.isEmpty || !match.context.isEmpty {
              let layout =
                portrait
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: unit * 0.012))
                : AnyLayout(HStackLayout(spacing: unit * 0.035))
              layout {
                if !match.headline.isEmpty {
                  Text(match.headline)
                    .font(.system(size: unit * 0.061, weight: .bold))
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                if !match.context.isEmpty {
                  Text(match.context)
                    .font(.system(size: unit * 0.046, weight: .semibold))
                    .foregroundStyle(StadiumColor.pale)
                }
              }.frame(maxWidth: .infinity, alignment: .leading)
            }
            GeometryReader { grid in
              cards(match.players, size: grid.size, gap: unit * 0.02)
            }
            if !match.highlight.isEmpty {
              Text(match.highlight)
                .font(.system(size: unit * 0.05, weight: .bold, design: .rounded))
                .monospacedDigit()
                .frame(maxWidth: .infinity)
                .padding(unit * 0.016)
                .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: unit * 0.02))
            }
          }.padding(unit * 0.04)
        }
      } else {
        Label("Scoretrackrr", systemImage: "trophy").font(.largeTitle.bold())
      }
    }.foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.35)
  }

  @ViewBuilder private func clock(_ match: AudienceScore, size: CGFloat) -> some View {
    if match.deadline != nil || match.seconds != nil {
      let now = Date()
      let end = match.deadline.map { Date(timeIntervalSince1970: Double($0) / 1000) }
      Group {
        if let end, end > now {
          Text(timerInterval: now...end, countsDown: true)
        } else {
          let remaining = end == nil ? match.seconds ?? 0 : 0
          Text(Duration.seconds(remaining).formatted(.time(pattern: .minuteSecond)))
        }
      }
      .font(.system(size: size, weight: .heavy, design: .rounded))
      .foregroundStyle(StadiumColor.mint)
      .monospacedDigit().multilineTextAlignment(.trailing)
      .frame(width: size * 3)
    }
  }

  private func cards(_ players: [AudienceScore.Side], size: CGSize, gap: CGFloat) -> some View {
    let count = players.count
    let columns: Int
    if size.width < size.height {
      columns = count <= 3 ? 1 : count <= 8 ? 2 : 3
    } else {
      switch count {
      case 1...3: columns = count
      case 4: columns = 2
      case 5, 6, 9: columns = 3
      default: columns = 4
      }
    }
    let rows = (count + columns - 1) / columns
    let width = max(1, (size.width - gap * CGFloat(columns - 1)) / CGFloat(columns))
    let height = max(1, (size.height - gap * CGFloat(rows - 1)) / CGFloat(rows))
    return VStack(spacing: gap) {
      ForEach(0..<rows, id: \.self) { row in
        HStack(spacing: gap) {
          ForEach(players.dropFirst(row * columns).prefix(columns)) { player in
            StadiumCard(player: player, unit: min(width, height))
              .frame(width: width, height: height)
          }
        }
      }
    }
  }
}

private struct StadiumCard: View {
  let player: AudienceScore.Side
  let unit: CGFloat

  private var accent: Color {
    switch player.role {
    case .winner: return StadiumColor.gold
    case .active: return StadiumColor.mint
    case .waiting: return StadiumColor.pale
    case .idle: return .white
    }
  }

  var body: some View {
    let plate = RoundedRectangle(cornerRadius: unit * 0.06, style: .continuous)
    VStack(spacing: unit * 0.016) {
      HStack(spacing: unit * 0.02) {
        switch player.role {
        case .winner: Image(systemName: "trophy.fill")
        case .active: Image(systemName: "play.fill")
        case .waiting: Image(systemName: "pause.fill")
        case .idle: EmptyView()
        }
        Text(player.name)
      }
      .font(.system(size: unit * 0.104, weight: .semibold))
      .foregroundStyle(accent)
      TeamLineup(names: player.memberNames, font: .system(size: unit * 0.066, weight: .medium))
        .foregroundStyle(StadiumColor.pale).multilineTextAlignment(.center).lineLimit(2)
      Text(player.score)
        .font(.system(size: unit * 0.54, weight: .heavy, design: .rounded))
        .foregroundStyle(accent)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
      if let marks = player.marks, marks.count == CricketDisplay.targets.count {
        sectors(marks)
      }
      if !player.primary.isEmpty {
        Text(player.primary).font(.system(size: unit * 0.083, weight: .semibold))
      }
      if !player.secondary.isEmpty {
        Text(player.secondary).font(.system(size: unit * 0.069, weight: .medium))
          .foregroundStyle(StadiumColor.pale)
      }
      if let progress = player.progress {
        Capsule().fill(.white.opacity(0.14))
          .overlay(alignment: .leading) {
            GeometryReader { area in
              Capsule().fill(accent).frame(width: area.size.width * min(1, max(0, progress)))
            }
          }.frame(height: unit * 0.016)
      }
    }
    .monospacedDigit()
    .padding(unit * 0.05)
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .background(accent.opacity(player.role == .idle ? 0.06 : 0.11), in: plate)
    .overlay(
      plate.strokeBorder(
        accent.opacity(player.role == .idle ? 0.12 : 0.8), lineWidth: max(1, unit * 0.006)))
  }

  private func sectors(_ marks: [Int]) -> some View {
    HStack(spacing: unit * 0.01) {
      ForEach(marks.indices, id: \.self) { i in
        let hits = marks[i]
        VStack(spacing: 0) {
          Text(CricketDisplay.targets[i])
            .font(.system(size: unit * 0.057, weight: .medium))
          Text(CricketDisplay.symbol(for: hits))
            .font(.system(size: unit * 0.076, weight: .bold))
            .accessibilityLabel(String(hits))
        }
        .foregroundStyle(hits >= 3 ? StadiumColor.mint : .white)
        .frame(maxWidth: .infinity)
        .padding(.vertical, unit * 0.01)
        .background(.black.opacity(0.22), in: RoundedRectangle(cornerRadius: unit * 0.018))
      }
    }
  }
}
