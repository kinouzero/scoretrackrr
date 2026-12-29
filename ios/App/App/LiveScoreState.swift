import Foundation

#if os(iOS)
  import ActivityKit

  @available(iOS 16.2, *)
  extension ScoreActivity: ActivityAttributes {}
#endif

// A public lock screen receives anonymous scores. The roster stays in the app.
struct ScoreActivity: Codable {
  static let resumeURL = URL(string: "scoretrackrr://resume")!

  struct ContentState: Codable, Hashable {
    let title: String
    let scores: [String]
    let turn: Int?
    let deadline: Date?
    let seconds: Int?

    func summary(limit: Int) -> String {
      let count = scores.count - limit
      return scores.prefix(limit).joined(separator: " · ") + (count > 0 ? "  +\(count)" : "")
    }
  }

  let matchID: String
}
