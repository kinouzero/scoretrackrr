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
  @Published var match: RemoteMatch?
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
    ZStack {
      LinearGradient(
        colors: [Color(red: 0.10, green: 0.19, blue: 0.37), Color.black],
        startPoint: .topLeading, endPoint: .bottomTrailing
      ).ignoresSafeArea()
      if let match = display.match {
        GeometryReader { area in
          let count = max(1, match.players.count)
          let columns = count > 9 ? 4 : count > 4 ? 3 : min(2, count)
          let rows = (count + columns - 1) / columns
          let unit = min(
            area.size.height * 0.71 / CGFloat(rows),
            area.size.width * 0.96 / CGFloat(columns))
          VStack(spacing: unit * 0.05) {
            HStack {
              Text(match.title).lineLimit(1).minimumScaleFactor(0.5)
              Spacer()
              if let checkout = match.checkout, !checkout.isEmpty {
                Text(checkout.joined(separator: " → ")).foregroundStyle(.mint)
              }
              if let deadline = match.deadline {
                Text(timerInterval: min(deadline, Date())...deadline, countsDown: true)
                  .monospacedDigit().frame(maxWidth: area.size.width * 0.24)
              } else if let seconds = match.seconds {
                Text(Duration.seconds(seconds).formatted(.time(pattern: .minuteSecond)))
              }
            }.font(.system(size: area.size.height * 0.07, weight: .semibold))
            LazyVGrid(
              columns: Array(repeating: GridItem(.flexible()), count: columns),
              spacing: unit * 0.04
            ) {
              ForEach(match.players) { player in
                VStack(spacing: unit * 0.02) {
                  HStack {
                    if player.active { Image(systemName: "arrowtriangle.right.fill") }
                    Text(
                      [player.name, player.active ? player.member : nil].compactMap { $0 }.joined(
                        separator: " · "))
                  }.font(.system(size: unit * 0.15, weight: .medium))
                  Text(player.score).font(
                    .system(size: unit * 0.5, weight: .heavy, design: .rounded))
                }
                .lineLimit(1).minimumScaleFactor(0.3)
                .foregroundStyle(player.active ? Color.mint : Color.white)
                .padding(.horizontal, unit * 0.04).frame(maxWidth: .infinity)
                .frame(height: unit * 0.94)
                .background(
                  .white.opacity(player.active ? 0.16 : 0.06),
                  in: RoundedRectangle(cornerRadius: 22))
              }
            }
          }.frame(maxWidth: .infinity, maxHeight: .infinity)
        }.padding(24)
      } else {
        Label("Scoretrackrr", systemImage: "trophy").font(.largeTitle.bold())
      }
    }.foregroundStyle(.white)
  }
}
