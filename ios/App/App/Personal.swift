import SwiftUI

struct MergePlayers: View {
  @EnvironmentObject private var store: ScoreStore
  @Environment(\.dismiss) private var dismiss
  let ids: [String]
  let saved: () -> Void
  @State private var keep = ""
  @State private var confirming = false
  @State private var report: MergePreview?

  var body: some View {
    let choices = ids.compactMap { id in
      store.library.players.first { $0.id == id }.map { Choice(id: id, name: $0.name) }
    }
    let source = choices.first { $0.id != keep }
    NavigationStack {
      ScrollView {
        VStack(alignment: .leading, spacing: 16) {
          ChoiceMenu(title: L("Profile to keep"), choices: choices, selected: $keep)
          if let report, let source {
            if let competition = report.competition {
              Label(
                String(format: L("Both profiles are in %@. They cannot be merged."), competition),
                systemImage: "exclamationmark.triangle")
            } else if report.conflict || report.busy {
              Label(
                report.conflict
                  ? L(
                    "These players took part in the same match or event. Merging them would change the results."
                  )
                  : L("Pause play and free the duplicate’s table before merging."),
                systemImage: "exclamationmark.triangle")
            } else {
              Text(
                String(
                  format: L(
                    "The selected profile keeps its name, photo and contact details. Its history will include these records from %@. The other profile will be removed. This cannot be undone."
                  ), source.name))
              LabeledContent(L("Matches"), value: String(report.matches))
              LabeledContent(L("Teams"), value: String(report.teams))
              Button {
                confirming = true
              } label: {
                Label(L("Merge"), systemImage: "arrow.triangle.merge")
              }.buttonStyle(ActionStyle(primary: true))
                .confirmationDialog(
                  L("Merge two players"), isPresented: $confirming, titleVisibility: .visible
                ) {
                  Button(L("Merge"), role: .destructive) {
                    if store.run("mergePlayers", ["id": keep, "owner": source.id]) != nil {
                      dismiss()
                      saved()
                    }
                  }
                  Button(L("Cancel"), role: .cancel) {}
                }
            }
          } else if !keep.isEmpty {
            Text(L("Unable to check these profiles."))
          }
        }.card().page()
      }
      .navigationTitle(L("Merge two players")).navigationBarTitleDisplayMode(.inline)
      .toolbar { ToolbarItem(placement: .cancellationAction) { Button(L("Cancel")) { dismiss() } } }
      .onAppear {
        keep =
          choices.first(where: { $0.id == store.primaryPlayerID })?.id ?? choices.first?.id ?? ""
      }
      .task(id: keep) {
        guard !keep.isEmpty, let source else { return }
        report = try? store.insights(["action": "previewMerge", "id": keep, "owner": source.id])
          .merge
      }
    }
  }
}

extension PersonalReport.Challenge {
  fileprivate var title: String {
    switch kind {
    case "variety": return L("Play two different games")
    case "team": return L("Finish a team match")
    case "win": return L("Win a match")
    case "twice": return L("Finish two matches")
    default: return L("Finish a match")
    }
  }
}

struct PersonalDashboard: View {
  @EnvironmentObject private var store: ScoreStore
  @Environment(\.scenePhase) private var phase
  let player: Choice
  @State private var data: PersonalReport.Dashboard?
  @State private var year = ""
  @State private var showYear = false
  @AppStorage private var savedGoal: Int

  init(player: Choice) {
    self.player = player
    _savedGoal = AppStorage(wrappedValue: 10, "matchGoal." + player.id)
  }

  private var goal: Int { (1...100).contains(savedGoal) ? savedGoal : 10 }

  private func reload() {
    data = try? store.insights(["action": "personal", "id": player.id]).personal?.dashboard
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      if let data {
        let task = data.daily
        SectionHeading(title: L("Daily challenge"), icon: "flag.fill")
        HStack {
          Text(task.title)
          Spacer()
          Text("\(task.progress) / \(task.target)").bold().monospacedDigit()
          if task.progress == task.target {
            Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.ocean)
          }
        }
        LabeledContent(L("Consecutive days"), value: String(task.days)).font(.subheadline)
        DisclosureGroup {
          VStack(alignment: .leading, spacing: 12) {
            period(L("Last 30 days"), data.current)
            period(L("Previous 30 days"), data.prior)
            Stepper(value: $savedGoal, in: 1...100) {
              Text(L("Match goal over 30 days")).font(.subheadline)
              Text("\(data.current.played) / \(goal)").bold().monospacedDigit()
            }
            ProgressView(value: Double(min(data.current.played, goal)), total: Double(goal))
            LabeledContent(L("Longest winning streak"), value: String(data.overall.best))
          }.padding(.top, 10)
        } label: {
          SectionHeading(title: L("My progress"), icon: "chart.line.uptrend.xyaxis")
        }
        if !data.years.isEmpty {
          Button {
            showYear = true
          } label: {
            Label(L("Year in review"), systemImage: "calendar")
          }.buttonStyle(ActionStyle(outline: true))
        }
      } else {
        Text(L("Unable to load this report."))
      }
    }.card()
      .onReceive(store.$library) { _ in reload() }
      .onChange(of: phase) { if $0 == .active { reload() } }
      .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in reload() }
      .sheet(isPresented: $showYear) {
        if let reports = data?.years,
          let current = reports.first(where: { String($0.year) == year }) ?? reports.first
        {
          annual(current, reports)
        }
      }
  }

  private func period(_ label: String, _ summary: PersonalReport.Summary) -> some View {
    VStack(alignment: .leading) {
      Text(label).font(.subheadline.bold())
      LabeledContent(
        L("Wins") + " / " + L("Matches"),
        value: "\(summary.wins) / \(summary.played)  ·  "
          + (summary.played == 0 ? "—" : "\(summary.rate)%"))
      ProgressView(value: Double(summary.rate), total: 100).accessibilityLabel(L("Win rate"))
    }
  }

  private func annual(_ current: PersonalReport.Annual, _ reports: [PersonalReport.Annual])
    -> some View
  {
    let summary = current.summary
    let game = store.library.games.first { $0.id == summary.favorite }?.name ?? "—"
    let lines = [
      (L("Matches"), String(summary.played)), (L("Wins"), String(summary.wins)),
      (L("Games"), String(summary.games)),
      (L("Most played"), game + " × " + String(summary.favoriteCount)),
      (L("Longest winning streak"), String(summary.best)),
    ]
    let text =
      (["Scoretrackrr · " + player.name + " · " + String(current.year)]
      + lines.map { $0.0 + " · " + $0.1 }).joined(separator: "\n")
    return NavigationStack {
      ScrollView {
        VStack(alignment: .leading, spacing: 18) {
          if reports.count > 1 {
            ChoiceMenu(
              title: L("Year in review"),
              choices: reports.map { Choice(id: String($0.year), name: String($0.year)) },
              selected: $year)
          }
          Text(player.name + " · " + String(current.year)).font(.title2.bold())
          Text("\(summary.rate)%").font(.system(.largeTitle, design: .rounded).bold())
            .foregroundStyle(Color.ocean)
          Text(L("Win rate")).font(.subheadline)
          ForEach(lines.indices, id: \.self) { i in LabeledContent(lines[i].0, value: lines[i].1) }
          ShareLink(item: text) { Label(L("Share my year"), systemImage: "square.and.arrow.up") }
            .buttonStyle(ActionStyle(primary: true))
        }.card().page()
      }
      .navigationTitle(L("Year in review")).navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .confirmationAction) { Button(L("Done")) { showYear = false } }
      }
      .onAppear { year = String(current.year) }
    }
  }
}

struct PersonalResult: View {
  @EnvironmentObject private var store: ScoreStore
  let playerID: String
  let matchID: String
  @State private var result: PersonalReport.Debrief?

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      if let result {
        let prior = result.previous
        VStack(alignment: .leading, spacing: 10) {
          SectionHeading(title: L("My result"), icon: "person.crop.circle")
          if result.record || result.newStreak {
            VStack(alignment: .leading, spacing: 6) {
              if result.record { Label(L("New personal best!"), systemImage: "star.fill") }
              if result.newStreak {
                Label(L("New winning streak record!") + " × " + String(result.streak), systemImage: "flame.fill")
              }
            }.font(.headline).foregroundStyle(Color.ocean)
              .matchBox(Color.ocean.opacity(0.1))
          }
          if prior.played == 0 {
            Text(L("First result in this mode"))
          } else {
            let rate = Int(
              (Double(prior.wins + (result.win ? 1 : 0)) * 100 / Double(prior.played + 1)).rounded()
            )
            LabeledContent(L("Win rate before / after"), value: "\(prior.rate)% → \(rate)%")
          }
          if let points = result.points, let average = result.average {
            LabeledContent(L("Score / usual average"), value: "\(points) / \(average)")
          }
        }.card()
      }
    }
    .onReceive(store.$library) { _ in
      result = try? store.insights(["action": "personal", "id": playerID, "matchId": matchID])
        .personal?.debrief
    }
  }
}
