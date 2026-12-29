import ActivityKit
import SwiftUI
import WidgetKit

@available(iOSApplicationExtension 16.2, *)
private struct ActivityScore: View {
  let score: ScoreActivity.ContentState
  var compact = false

  var body: some View {
    ViewThatFits(in: .horizontal) {
      Text(score.summary(limit: compact ? 2 : 8))
      Text(score.summary(limit: 2))
    }
    .lineLimit(1).font(.system(compact ? .caption : .title2, design: .rounded, weight: .bold))
    .monospacedDigit().minimumScaleFactor(0.65)
  }
}

@available(iOSApplicationExtension 16.2, *)
private struct ActivityClock: View {
  let score: ScoreActivity.ContentState

  var body: some View {
    if let deadline = score.deadline {
      Text(timerInterval: min(deadline, Date())...deadline, countsDown: true)
        .monospacedDigit().frame(maxWidth: 62)
    } else if let seconds = score.seconds {
      Text(Duration.seconds(seconds).formatted(.time(pattern: .minuteSecond))).monospacedDigit()
    } else if let current = score.turn {
      Image(systemName: "person.fill")
      Text("#\(current + 1)")
    }
  }
}

@available(iOSApplicationExtension 16.2, *)
private struct LiveScoreWidget: Widget {
  var body: some WidgetConfiguration {
    ActivityConfiguration(for: ScoreActivity.self) { context in
      HStack {
        VStack(alignment: .leading, spacing: 6) {
          Label(context.state.title, systemImage: "trophy").font(.subheadline.bold())
          ActivityScore(score: context.state)
        }
        Spacer()
        if context.isStale {
          Image(systemName: "clock.badge.exclamationmark")
        } else {
          ActivityClock(score: context.state)
        }
      }
      .privacySensitive()
      .foregroundStyle(.white).padding(16)
      .activityBackgroundTint(Color(red: 0.06, green: 0.11, blue: 0.25))
      .widgetURL(ScoreActivity.resumeURL)
    } dynamicIsland: { context in
      DynamicIsland {
        DynamicIslandExpandedRegion(.leading) {
          Label(context.state.title, systemImage: "trophy").lineLimit(1).font(.headline)
        }
        DynamicIslandExpandedRegion(.trailing) {
          HStack(spacing: 2) { ActivityClock(score: context.state) }
        }
        DynamicIslandExpandedRegion(.bottom) {
          ActivityScore(score: context.state).privacySensitive()
        }
      } compactLeading: {
        Image(systemName: "trophy.fill").foregroundStyle(.mint)
      } compactTrailing: {
        if context.state.deadline != nil {
          ActivityClock(score: context.state)
        } else {
          ActivityScore(score: context.state, compact: true).privacySensitive()
        }
      } minimal: {
        Image(systemName: "trophy.fill").foregroundStyle(.mint)
      }
      .widgetURL(ScoreActivity.resumeURL)
    }
  }
}

@main
struct ScoretrackrrLiveActivity: WidgetBundle {
  var body: some Widget {
    if #available(iOSApplicationExtension 16.2, *) { LiveScoreWidget() }
  }
}
